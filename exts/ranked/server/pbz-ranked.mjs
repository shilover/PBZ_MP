// 武林盟主（排位）模式的服务器一侧（docs/HANDOVER.md §110）：账号（本机密钥）、两边上报对上才记分、Elo、排行榜（12-24 起不换赛季，积分一直累计）。
// 只有 pbz-lobby-server.mjs 带 --ranked <数据文件> 启动时才加载；数据存一个 JSON（攒 5 秒写一次，先写 .tmp 再改名）。
// 许可证 AGPL-3.0（见 server/LICENSE），不提供任何担保。
//
// 协议（PBZS| 控制包，字段用 | 分开；sig = HMAC-SHA256(sec, 除 sig 外的字段从命令名起用 | 连起来) 的十六进制，ts = Unix 秒）：
//   RREG|pid|sec|nick                     登记：pid 必须 = sha256(sec) 前 16 位（联机程序只在收到 RERR|unknown 时发）
//   RHELLO|pid|ts|nick|sig[|ver]          ← RME|pid|分数|名次|胜|负|称号|赛季  + RRULES|bo=3;dm=150;…  + RVER|<最低版本>（§188）
//                                         §188 ver = 客户端版本（签名后面，不签：旧服务端照样认）；低于配置的最低版本 / 没带 → RERR|old|<最低版本>，不发规则；RSTART 同样拒
//   RSTART|pid|ts|sid|mid|opp|sig         对局开始（sid = 服务器会话号，mid = 主机的对局号，opp = 对方 pid）← RACK|sid|mid|start
//   RALIVE|pid|sid|mid[|ts|sig]           对局中每 2 秒（只用来判断谁先断）；§179.2 新客户端带签名（sig 签 RALIVE|pid|sid|mid|ts），
//                                         这一局收到过带签名的之后，同一个 pid 不带签名的不再算（旧客户端照旧不签）
//   RRES|pid|ts|sid|mid|opp|win|why|sig   结果（win 1/0；why end / quit / drop）← RACK|sid|mid|res
//   RRES2|pid|ts|sid|mid|opp|win|why|score|sig  §179.2 同上，多带上报时自己看到的比分 score = <我>:<对方>（掉线时按比分判用）；
//                                         新客户端先发它，旧服务端不认（不回 RACK）就退回 RRES。同一局同一个人只认第一份（RRES / RRES2 都算）
//   结算后服务器主动推给两边（发到各自最后一次上报 / 心跳的地址）：
//     RRESULT|sid|mid|<胜 1 / 负 0 / 作废 ->|<分数变化，带正负号>|<现在的分数>|<名次>|<ok / cap 今天这对人满 3 场 / void 对不上作废>
//   §179.2 RME 末尾多一段 本赛季作废次数；RTOPS 每行末尾多一列 作废次数（旧客户端只看前面几段）
//   12-24 why = void = 这一场不计（新版对决房：只有房主收不到选手）。对手报赢时不认；结算推 code = link，不算作废次数
//   §179.3 客机复核：RRES / RRES2 的 why = dsp:<次数> = 客机看到主机的判定对不上（模组 RKC）。积分照常，只记进 data.disputes，
//          这一局推的 code 由 ok 换成 dispute（§179.1 起的客户端照常显示积分变化）。查看：node server/pbz-ranked.mjs --dump-disputes <ranked.json> [--all]
//   RTOP|page                             ← RTOPS|赛季|页|总页数\n名次\t昵称\t分数\t胜\t负\t称号\t常用武器 …（每页 10 个；常用武器 §110.11）
//   RWHO|pid                              ← RWHOIS|pid|昵称|分数|名次|称号
//   RFP|pid|ts|sid|mid|<指纹>|sig         §210 这一局我实际用上的规则的指纹（模组每场第 1 回合倒计时定下）← RACK|sid|mid|fp。
//                                         结算时比两边的（配置 rfp=）：对不上 → 不计分，推 code rules；rfp=require 时有一方没报（旧版）→ 不计分，推 code oldmod
//                                         （旧客户端显示"本局不计分 / 服务器说明：rules / oldmod"，分数不变）
//   RSTAT|pid|ts|sid|mid|<统计>|sig       §110.11 这局的武器 / 影之武装 / 招式统计（格式见 pbz-stats.mjs）← RACK|sid|mid|stat
//   RSTATS|<w / e / m>|page               ← RSTATSR|…（本赛季统计，只算记了分的局）
//   出错 ← RERR|<原因>（unknown 没登记 / badsig / stale / taken pid 被占）
//   §202 举报判定作弊后作废一场 / 人工撤销（pbz-verdict.mjs 调 voidForCheat / undoVerdict）：推给两边（发到这一场的地址，同时攒进 players[pid].notes，下次 RHELLO 补发）
//     RVERDICT|<判定号>|<sid>|<mid>|<v 作废 / u 撤销>|<t 被判的人 / r 举报人>|<分数变化，带正负号>|<现在的分数>|<名次>   旧客户端不认、忽略
//   审计在 data.verdicts（判定号、哪场、谁、退了多少、依据哪几条、配置版本、撤销记录），被判的人 players[pid].cheat 记次数；
//   history 每条多 h（主机 pid）、ps（两边 pid），作废了的那条多 x = 判定号
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { createStats } from './pbz-stats.mjs';
import { createLevels } from './pbz-levels.mjs';
import { createWords } from './pbz-words.mjs';

// §408 单一真源：这份 RULES 必须和客户端 mod/PBZ_MP/Scripts/base_dif.lua 的 NET.RK_RULES 完全一致（tests/test_ranked_defaults.py 会核对）。
// §179.4 回合时限 tl=180（§173）、禁用饰品 accban=（§176；§259 起和客户端 NET.ACCBAN_DEF 一样都含舞扇，顺序不同不要紧、客户端按图鉴顺序整理）写明，由服务器说了算。
//   accban 是饰品 ID 去掉 AC_、逗号隔开（"-" = 不禁）；§179.4 以前的客户端不认 accban=（按自己的默认名单，内容一样），不认 tl= 的（§173 以前）不限时
export const RULES = 'bo=3;dm=20;med=0;bal=1;ctr=1;ab=0;npos=1;ultx=200;std=1;ult0=0;sp0=3;resm=0;acc=2;accn=3;tl=180;gcd=1;dgc=0;sycd=1;stg=1;swk=0;dif=3;accban=BreakRegen,HealthResistance,MagicWeapon,SwitchEndure;wpnban=-;edgeban=KuYeSiZhuChuan,CuiXinPiPa,CaoOuSiXian,JianKeZhaoJiLing';   // 用户 2026-11-06 定：3 局 2 胜、禁血瓶、武器平衡开；11-07 精纯杀气获取 200%（§113.4 的 ultx）、伤害改回 100%、对手位置严格跟随开（§128.2 的 npos，要 v0.29.6 起的客户端才认）；11-08 标准数值开（§144 的 std，§169；旧客户端不认 = 按各自养成）；ult0 / sp0 / resm 写明（就是客户端默认值，§169.1）；11-09 饰品一律未强化（§170.1 的 acc，§169.2）；11-10 伤害 50%（§221）；11-12 伤害 35%、饰品一律强化满 acc=2、禁用加舞扇 AnimMovement（§259）；11-10 伤害倍率改 50%（线上先用 pbz-ranked.cfg 的 rules= 热改，§221）；11-10 生效饰品数量 accn=3 = 只生效前 3 件（§176，§169.4 / §169.5；§176 以前的客户端不认 = 不限）；11-16 闪避扣杀气 dgc=0、切武器保持杀气 swk=0（用户"这俩个关了吧"）；11-17 伤害 20%（用户定）；11-19 08:4x 饰品未强化 acc=1、只生效前 2 件 accn=2、禁用加神奇刀鞘 SwitchEndure / 古甲残片 HealthResistance（用户"盟主模式配置调整"）；11-19 10:5x 用户"现在可以改默认值了"：acc=2（强化满）、accn=3（只生效前 3 件），和线上 cfg 一致；§408 把 gcd / sycd / stg / dif / wpnban / edgeban 也写明（值和客户端 RK_DEF 兜底一样，只是不再靠缺省）
export const START = 1000;
export const K = 32;
export const DAILY_PAIR = 3;          // 同一对人每天（北京时间）只记前 3 场
export const CHAMP_MIN = 5;           // 至少打过 5 场计分局才能当盟主
export const PAGE = 10;
const TS_SKEW = 120;                  // 签名时间戳允许差多少秒
const SINGLE_WAIT = 180_000;          // 只有一方报了结果：等另一方 3 分钟
const ALIVE_GAP = 3_000;              // 双方都说对方掉线：心跳先停 3 秒以上的那方判输；分不出时（§179.2）看两边报的比分，一致且有人领先 → 领先的赢
const MATCH_TTL = 6 * 3600_000;       // 对局 / 会话记录留 6 小时
const SAVE_DELAY = 5_000;
export const TITLE = '武林盟主';

const clean = (s, n) => String(s ?? '').replace(/[|\t\r\n]/g, ' ').slice(0, n);
// 昵称里的【】去掉：称号只由服务器给，免得有人把自己改名成"【武林盟主】xx"
const cleanNick = (s) => clean(s, 24).replace(/[【】\[\]]/g, '').trim() || '?';
const hex = (b) => b.toString('hex');
export const pidOf = (sec) => hex(crypto.createHash('sha256').update(String(sec)).digest()).slice(0, 16);
export const sign = (sec, fields) => hex(crypto.createHmac('sha256', String(sec)).update(fields.join('|')).digest());

// 北京时间的日期 / 月份（服务器在哪个时区都一样）
const cst = (now) => new Date(now + 8 * 3600_000).toISOString();
export const dayOf = (now) => cst(now).slice(0, 10);
export const seasonOf = (now) => cst(now).slice(0, 7);

// 12-24 登楼的束缚：五项各自的 { 编号里的单位, 每档加成 % }，和 mods/tower/pbz_tower_rules.lua 的 R.BINDS 一致（伤害 / 加时 / 血量 / 饰品 / 不喝药）
export const TOWER_BIND = [[1, [0, 10, 25, 50]], [4, [0, 10, 25, 50]], [16, [0, 10, 25, 50]], [64, [0, 10, 25, 50]], [256, [0, 25]]];
export const BIND_MAX = 511;
export const bindPct = (code) => TOWER_BIND.reduce((n, [at, add]) => n + add[Math.floor(code / at) % add.length], 100);
const TOWER_TOP = (key) => (String(key).startsWith('towerrush') ? 30 : 51);

export function expected(ra, rb) { return 1 / (1 + 10 ** ((rb - ra) / 400)); }
// 赢家、输家的新分数（整数；总分守恒）
export function elo(rw, rl) {
    const d = Math.round(K * (1 - expected(rw, rl)));
    return [rw + d, rl - d, d];
}

// §188 版本比较："0.30.3" 这种，按数字逐段比；a < b → 负数
export function verCmp(a, b) {
    const x = String(a).split('.').map(Number), y = String(b).split('.').map(Number);
    for (let i = 0; i < Math.max(x.length, y.length); i++) { const d = (x[i] || 0) - (y[i] || 0); if (d) return d; }
    return 0;
}

export function createRanked({ wordsDir = '', file, log = () => {}, send, now: clock = Date.now, webDir = '', cfgFile = '' }) {
    let data = load();
    // §188 运营配置（不用重启，改完 2 秒内生效）：默认和数据文件同目录的 pbz-ranked.cfg，一行一个 key=value，# 开头是注释
    //   minver=0.30.3   低于这个版本的客户端不能打武林盟主（空 = 不限）
    //   rules=bo=3;…    覆盖代码里的 RULES（空 = 用代码里的）
    //   rfp=check       §210 规则指纹：check（默认）= 两边都报了、对不上才不计分；require = 有一方没报（旧版模组）也不计分；off = 不管
    cfgFile ||= path.join(path.dirname(file), 'pbz-ranked.cfg');
    let cfgCache = { minver: '', rules: '', rfp: 'check' }, cfgText, cfgCheck = 0;
    function cfg() {
        const now = clock();
        if (now - cfgCheck < 2000) return cfgCache;
        cfgCheck = now;
        // 按内容比、不按 mtime：同一时刻连写两次 mtime 可能不变（测试里常见），只看 mtime 会漏掉第二次改动
        let text = null;
        try { text = fs.readFileSync(cfgFile, 'utf8'); } catch { text = null; }
        if (text === cfgText) return cfgCache;
        cfgText = text;
        const c = { minver: '', rules: '', rfp: 'check' };
        if (text !== null) {
            for (const line of text.split(/\r?\n/)) {
                const m = /^\s*(\w+)\s*=\s*(.*?)\s*$/.exec(line);
                if (!m || line.trim().startsWith('#')) continue;
                if (m[1] === 'minver' && /^(\d+\.){0,3}\d+$/.test(m[2])) c.minver = m[2];
                else if (m[1] === 'rules') c.rules = m[2].replace(/[|\s]/g, '');
                else if (m[1] === 'rfp' && ['off', 'check', 'require'].includes(m[2])) c.rfp = m[2];
            }
        }
        cfgCache = c;
        log(`[ranked] 配置 ${cfgFile}：最低版本 ${c.minver || '不限'}，规则 ${c.rules ? '用配置里的' : '用代码里的'}，规则指纹 ${c.rfp}`);
        return c;
    }
    const isOld = (p) => { const mv = cfg().minver; return !!mv && !(p && p.ver && verCmp(p.ver, mv) >= 0); };
    let dirty = false, saveTimer = null, order = null;
    // 12-24 名字屏蔽词：存的是原名，发出去 / 写网页时才换（pbz-words.mjs）
    const words = createWords({ log, now: clock, ...(wordsDir ? { dir: wordsDir } : {}) });
    const shown = (s) => words.mask(s);
    // §110.11 统计 + 网页（webDir 空 = 不写网页）
    const stats = createStats({
        data, webDir, log, now: clock, show: shown,
        ranking: () => ranking().map((pid, i) => {
            const p = data.players[pid];
            return { rank: i + 1, nick: shown(p.nick), rating: p.rating, w: p.w, l: p.l, v: p.v || 0, title: titleOf(pid), weapon: stats.favWeapon(p) };
        }),
    });
    const levels = createLevels({ file: file + '.levels.json', log, send, now: clock, nickOf: (pid) => data.players[pid]?.nick || '?', show: shown,
                                  idOf: (pid) => hex(crypto.createHash('sha256').update('level|' + pid).digest()).slice(0, 10) });
    const seen = new Map();           // 用过的签名 → 时间（防重放）
    const sessions = new Map();       // 会话号 → { host, client, at }（JOIN 排位房间时记下）
    // 12-24 新版对决房（多人）：房间号 → { host 现任房主, at 最后一次动静, members: Map(pid → 最后一次动静) }。
    // 两位选手可能都不是房主，所以对局的 sid 用房间号，两人都在名单里就算。人走了 / 房间没了名单照留 MATCH_TTL：掉线那方的结果晚到也要收
    const rosters = new Map();
    const ROSTER_MAX = 64;            // 一间房最多记这么多人（反复进出换账号刷名单），满了丢最久没动静的
    function rosterAdd(room, pid, host) {
        room = clean(room, 16); pid = clean(pid, 16);
        if (!room || !data.players[pid]) return;
        const now = clock();
        let r = rosters.get(room);
        if (!r) rosters.set(room, r = { host: '', at: now, members: new Map() });
        r.at = now;
        if (host) r.host = pid;
        r.members.delete(pid);        // 重新放到最后 = 最近有动静
        r.members.set(pid, now);
        if (r.members.size > ROSTER_MAX) r.members.delete(r.members.keys().next().value);
    }
    const hostOf = (sid) => sessions.get(sid)?.host || rosters.get(sid)?.host || '';
    const matches = new Map();        // "sid|mid" → 对局

    function load() {
        try {
            const d = JSON.parse(fs.readFileSync(file, 'utf8'));
            if (d && d.players) return { pairs: {}, champions: [], history: [], disputes: [], verdicts: [], chal: {}, ...d };
        } catch (e) {
            if (e.code !== 'ENOENT') log(`[ranked] 读不了 ${file}：${e.message}，从空的开始`);
        }
        return { v: 1, season: seasonOf(clock()), players: {}, pairs: {}, champions: [], history: [], disputes: [], verdicts: [], chal: {} };
    }

    // 12-11 用户"里武林挑战模式加排行榜，局外、像武林盟主那样所有人可查看"：每人记最好的一局（不分赛季，换季不清）。
    // 排序：分数 → 杀 Boss → 杀精英 → 杀小怪（都是多的在前），一样时打得短的在前、先打出来的在前
    // 12-24 登楼的束缚：编号 = 各项档位 × at 相加（0 = 没带），折算分 =（层数 + 登顶奖励）×（100% + 各项加成）。和 pbz_tower_rules.lua 的 R.BINDS / R.BIND_TOP 一致，改要一起改。
    // 存的是层数和编号，分现算：改了加成重启一次，旧成绩自动重排
    const towerPts = (key, r) => (r.sc + (r.sc >= TOWER_TOP(key) ? (key.startsWith('towerrush') ? 6 : 10) : 0)) * bindPct(r.bd || 0);      // × 100 的整数
    const towerCmpOf = (key) => (a, b) => (towerPts(key, b) - towerPts(key, a)) || (a.sec - b.sec) || (a.t - b.t);
    const chessCmp = (a, b) => b.sc - a.sc || a.e - b.e || a.sec - b.sec || a.t - b.t;      // 自走棋：积分 → 名次 → 交战用时短的在前
    const cmpOf = (key) => (String(key).startsWith('tower') ? towerCmpOf(String(key)) : String(key).startsWith('chess') ? chessCmp : chalCmp);
    const chalCmp = (a, b) => (b.sc - a.sc) || (b.b - a.b) || (b.e - a.e) || (b.m - a.m) || (a.sec - b.sec) || (a.t - b.t);
    // 12-11 后来用户"排行榜也分为单人和双人两个"：单人 = data.chal，双人 = data.chal2（双人的分数 / 击杀是两人合计，两人各记一行）
    // 12-23 第 4 / 5 个榜 = 登楼单人 / 双人：sc = 层数、e = 倒下次数、m = 击杀；先比层数、再比用时
    // 再加第 6 / 7 个 = 登楼 Boss Rush 单人 / 双人（30 层），排法一样
    const CHAL_KEYS = { 2: 'chal2', 3: 'chal66', 4: 'tower', 5: 'tower2', 6: 'towerrush', 7: 'towerrush2', 9: 'chess', 10: 'chess2' };      // 12-29 自走棋：9 单人 / 10 联机（8 是客户端拿去放武林盟主的）
    const TOWER_NAME = { tower: '挑战单人', tower2: '挑战双人', towerrush: 'Boss Rush 单人', towerrush2: 'Boss Rush 双人' };
    const chalKey = (board) => CHAL_KEYS[String(board)] || 'chal';      // 12-21 第 3 个榜 = 六十六天（一人一行，分数 = 这局最高分）
    // 12-11 再后来用户"双人榜一队一行"：双人榜的键 = 两人身份排序后用 + 连（队友没排位身份时用 n:<昵称>），值里 pids / names 记两人；
    // 以前一人一行的旧记录（键 = 单个身份、没有 pids）照旧显示成一个名字
    const chalPids = (key, c) => (c && Array.isArray(c.pids) ? c.pids : [key]);
    const chalKnown = (key, c) => chalPids(key, c).some((p) => data.players[p]);
    const chalNameOf = (pid, c) => data.players[pid]?.nick || c?.names?.[pid] || (String(pid).startsWith('n:') ? String(pid).slice(2) : '?');
    const chalNames = (key, c) => chalPids(key, c).map((p) => chalNameOf(p, c)).join(' + ');
    // 登楼每种束缚组合各留一条最好的（sets[编号]），行本身 = 其中折算分最高的那条；以前的行没有 sets = 没带束缚
    function towerBest(ck, c) {
        c.sets ||= { [c.bd || 0]: { sc: c.sc, b: c.b, e: c.e, m: c.m, sec: c.sec, lv: c.lv, t: c.t, bd: c.bd || 0 } };
        const top = Object.values(c.sets).sort(cmpOf(ck))[0];
        Object.assign(c, top);
        return c;
    }
    for (const ck of Object.values(CHAL_KEYS)) if (ck.startsWith('tower')) for (const c of Object.values(data[ck] || {})) towerBest(ck, c);
    const shownNames = (key, c) => chalPids(key, c).map((p) => shown(chalNameOf(p, c))).join(' + ');      // 双人的每个名字各查各的
    function chalList(board) {
        const k = chalKey(board);
        data[k] ||= {};
        return Object.entries(data[k]).filter(([key, c]) => chalKnown(key, c)).sort(([, a], [, b]) => cmpOf(k)(a, b)).map(([key]) => key);
    }

    function save() {
        dirty = true;
        order = null;
        stats.markDirty();
        if (saveTimer) return;
        saveTimer = setTimeout(flush, SAVE_DELAY);
        saveTimer.unref?.();
    }

    function flush() {
        saveTimer = null;
        if (!dirty) return;
        dirty = false;
        try {
            fs.writeFileSync(file + '.tmp', JSON.stringify(data));
            fs.renameSync(file + '.tmp', file);
        } catch (e) { log(`[ranked] 写不了 ${file}：${e.message}`); }
    }

    // 排行：本赛季打过计分局的人，按分数、再按胜场
    function ranking() {
        if (!order) {
            order = Object.entries(data.players).filter(([, p]) => p.w + p.l > 0)
                .sort(([, a], [, b]) => b.rating - a.rating || b.w - a.w || a.l - b.l).map(([pid]) => pid);
        }
        return order;
    }
    const rankOf = (pid) => { const i = ranking().indexOf(pid); return i < 0 ? 0 : i + 1; };
    function champion() {
        const top = ranking()[0];
        const p = top && data.players[top];
        return p && p.w + p.l >= CHAMP_MIN ? top : null;
    }
    const titleOf = (pid) => (pid && pid === champion() ? TITLE : '');

    // 12-24 用户"让积分一直累计"：不再每月换赛季。data.season 停在最后一次换的那个月，别改它：
    // 同步脚本（pbz-ranked-sync.mjs）按它算增量，名字一变就当成"新赛季从 1000 起"，会把以前的分再加一遍。
    // 历届盟主（data.champions）留着给网页看；发给客户端的赛季那一段是空的
    const sinceReset = (t) => seasonOf(t) >= data.season;      // 这一场是不是最后一次清零之后打的（作弊判定退分用）

    function err(why, to) { send(`PBZS|RERR|${why}`, to); }

    // 验签：pid 认识、时间戳新、签名没用过。不对回 RERR 并返回 null
    // tsAt：时间戳在第几段（RALIVE 的在后面）；quiet：出错不回 RERR（心跳每 2 秒一个，不刷错误）
    function verify(f, sigAt, from, now, tsAt = 3, quiet = false) {
        const pid = clean(f[2], 16);
        const p = data.players[pid];
        if (!p) { if (!quiet) err('unknown', from); return null; }
        const ts = Number(f[tsAt]);
        if (!(Math.abs(now / 1000 - ts) <= TS_SKEW)) { if (!quiet) err('stale', from); return null; }
        const sig = clean(f[sigAt], 64);
        const want = sign(p.sec, f.slice(1, sigAt));
        if (sig.length !== want.length || !crypto.timingSafeEqual(Buffer.from(sig), Buffer.from(want))) { if (!quiet) err('badsig', from); return null; }
        if (seen.has(sig)) return null;     // 重放（或者 UDP 重复）：不处理也不报错
        seen.set(sig, now);
        return pid;
    }

    function me(pid, to) {
        const p = data.players[pid];
        send(`PBZS|RME|${pid}|${p.rating}|${rankOf(pid)}|${p.w}|${p.l}|${titleOf(pid)}||${p.v || 0}`, to);
        const c = cfg();
        send(`PBZS|RRULES|${c.rules || RULES}`, to);
        if (c.minver) send(`PBZS|RVER|${c.minver}`, to);
    }

    function matchOf(sid, mid, now) {
        const key = `${sid}|${mid}`;
        let m = matches.get(key);
        if (!m) { m = { key, sid, mid, start: {}, opp: {}, res: {}, fp: {}, alive: {}, aliveSigned: {}, ep: {}, stat: {}, statDone: {}, at: now, done: false }; matches.set(key, m); }
        return m;
    }

    // 这个 pid 是不是这个会话里的一方、对方是不是 opp
    function inSession(sid, pid, opp) {
        const s = sessions.get(sid);
        if (s) return (s.host === pid && s.client === opp) || (s.client === pid && s.host === opp);
        const r = rosters.get(sid);
        return !!r && pid !== opp && r.members.has(pid) && r.members.has(opp);
    }

    // 这一局的两个人。两人会话只有两方；多人房里别的成员也能对着同一个局号报开局（观众捣乱），
    // 所以只认互相指认的那一对（各自签名的 RSTART 里 opp 正好是对方）；别人报的不影响这一局。还没凑成一对 = null
    function pairOf(m) {
        for (const [a, b] of Object.entries(m.opp)) if (a !== b && m.opp[b] === a) return [a, b];
        return null;
    }

    function resolve(m, now, final) {
        if (m.done) return;
        const pids = pairOf(m);
        if (!pids) { if (final) { m.done = true; log(`[ranked] 对局 ${m.key} 只有一方开始过，不计分`); } return; }
        const [a, b] = pids;
        // §210 规则指纹：两边这一局实际用的规则不一样（一般是有一方模组旧、不认新规则）→ 不计分。指纹开局就报了，不是打完才说
        const mode = cfg().rfp, fa = m.fp[a], fb = m.fp[b];
        // 12-24 新版对决房：一开局就跑掉的人来不及报指纹，不能让他躲掉这场（房间已经按最低版本挡过，不会是旧模组）。
        // 只放过"没报的那方输"；没报的那方说自己赢、或者两边都没报，照旧不计分
        const lack = fa && !fb ? b : fb && !fa ? a : null, other = lack === a ? b : a;
        const fled = m.mesh && mode === 'require' && lack && !(m.res[lack] && m.res[lack].win);
        if (fled && !m.res[other] && !final) return;
        if (!(fled && m.res[other] && m.res[other].win) && mode !== 'off' && ((fa && fb && fa !== fb) || (mode === 'require' && (!fa || !fb)))
            && (m.res[a] || m.res[b] || final)) {
            m.done = true;
            const nick = (pid) => (data.players[pid] ? data.players[pid].nick : '?');
            const note = fa && fb ? `双方规则指纹不一致（${nick(a)} ${fa} / ${nick(b)} ${fb}），不计分`
                : `${!fa ? nick(a) : nick(b)} 没报规则指纹（模组版本旧），不计分`;
            // 推给两边的 code：rules = 两边都报了、规则不一样；oldmod = 有一方（或两边）没报（≤0.31.0 的模组），旧客户端显示"本局不计分 / 服务器说明：oldmod"
            record(m, null, null, note, now, 0, fa && fb ? 'rules' : 'oldmod');
            return;
        }
        const ra = m.res[a], rb = m.res[b];
        let winner = null, why = '';
        // 12-24 新版对决房：只有房主收不到某位选手、两位选手之间还通 → 模组报 why = void（不计）。
        // 只能帮对手、不能帮自己：对手说自己赢，照对手的算（不然快输的人报一句"不计"就躲掉了）；对手认输 / 也说不计 / 一直没报 → 这局不计
        const na = ra && ra.why === 'void', nb = rb && rb.why === 'void';
        if (na || nb) {
            const other = na ? rb : ra;
            if (!other && !final && now - (na ? ra : rb).at < SINGLE_WAIT) return;
            if (!(other && other.win)) { m.done = true; record(m, null, null, '房主和一位选手断线，不计分', now, 0, 'link'); return; }
        }
        if (ra && rb) {
            if (ra.win !== rb.win) { winner = ra.win ? a : b; why = ra.why === 'end' || rb.why === 'end' ? 'end' : ra.why; }
            else if (ra.win && rb.win) {
                // 双方都说自己赢（一般是都说"对方掉线"）：心跳先停的那方输
                const ta = m.alive[a] || 0, tb = m.alive[b] || 0;
                if (Math.abs(ta - tb) >= ALIVE_GAP) { winner = ta > tb ? a : b; why = 'drop'; }
                // §179.2 心跳分不出（输的一方只断了对战连接、大厅这条还通，两边心跳都在）：两边报的比分对得上、有人领先 → 领先的赢
                else { const lead = leader(ra, rb); if (lead) { winner = lead === 'a' ? a : b; why = 'drop-score'; } }
            }
            if (!winner) { m.done = true; record(m, null, null, '对不上，作废', now, 0, 'void'); return; }
        } else if (ra || rb) {
            const [rep, r] = ra ? [a, ra] : [b, rb];
            if (!final && now - r.at < SINGLE_WAIT) return;
            winner = r.win ? rep : rep === a ? b : a;
            why = 'drop';
        } else {
            if (final) { m.done = true; log(`[ranked] 对局 ${m.key} 两边都没报结果，不计分`); }
            return;
        }
        m.done = true;
        const loser = winner === a ? b : a;
        apply(m, winner, loser, why, now);
    }

    // §179.2 两份报告里的比分（RRES2 的 score = <我>:<对方>）互相对得上（a 的 x:y = b 的 y:x）且不相等 → 'a' / 'b' 领先；否则 null
    function leader(ra, rb) {
        const pa = /^(\d{1,2}):(\d{1,2})$/.exec(ra.score || ''), pb = /^(\d{1,2}):(\d{1,2})$/.exec(rb.score || '');
        if (!pa || !pb || pa[1] !== pb[2] || pa[2] !== pb[1] || pa[1] === pa[2]) return null;
        return Number(pa[1]) > Number(pa[2]) ? 'a' : 'b';
    }

    function apply(m, w, l, why, now) {
        const pw = data.players[w], pl = data.players[l];
        if (!pw || !pl) return;
        const pair = `${dayOf(now)}|${[w, l].sort().join('|')}`;
        const n = data.pairs[pair] || 0;
        if (n >= DAILY_PAIR) { record(m, w, l, `今天这两人已经记了 ${DAILY_PAIR} 场`, now, 0, 'cap'); return; }
        data.pairs[pair] = n + 1;
        const [nw, nl, d] = elo(pw.rating, pl.rating);
        pw.rating = nw; pl.rating = nl;
        pw.w++; pl.l++;
        record(m, w, l, why, now, d);
    }

    function record(m, w, l, note, now, d = 0, code = 'ok') {
        const nick = (pid) => (pid && data.players[pid] ? data.players[pid].nick : '?');
        const line = w ? `${nick(w)} 胜 ${nick(l)}（${note}，${d ? '±' + d : '不计分'}）` : `${pairOf(m).map(nick).join(' / ')}：${note}`;
        log(`[ranked] 对局 ${m.key}：${line}`);
        // §202 h = 这局的主机（作弊判定按主机 / 客机区分用）、ps = 两边 pid（作废的局 w / l 是空的，靠它找得到）
        data.history.push({ t: now, sid: m.sid, mid: m.mid, w, l, d, note, h: hostOf(m.sid), ps: pairOf(m) });
        // §179.2 B1 作废次数（本赛季，两边各记一次：分不出是谁的错，只显示、不罚——用户 2026-11-09 定）
        if (code === 'void') for (const pid of pairOf(m)) { const p = data.players[pid]; if (p) p.v = (p.v || 0) + 1; }
        if (data.history.length > 500) data.history.splice(0, data.history.length - 500);
        save();
        // §179.3 客机复核报了对不上：记下来（不跨赛季清，留着观察），积分照常；推给两边的 code ok → dispute
        let sendCode = code;
        const dsp = Object.entries(m.res).find(([pid, r]) => pairOf(m).includes(pid) && /^dsp:\d+$/.test(r.why || ''));
        if (dsp) {
            const by = dsp[0], against = pairOf(m).find((pid) => pid !== by) || '';
            const n = Number(dsp[1].why.slice(4));
            data.disputes.push({ t: now, sid: m.sid, mid: m.mid, by, against, host: hostOf(m.sid), n, w, l, d, code,
                                 byNick: nick(by), againstNick: nick(against) });
            if (data.disputes.length > 2000) data.disputes.splice(0, data.disputes.length - 2000);
            if (data.players[against]) data.players[against].dsp = (data.players[against].dsp || 0) + 1;
            log(`[ranked] 对局 ${m.key}：${nick(by)} 报争议（${n} 处对不上，对方 ${nick(against)}），积分照常`);
            if (code === 'ok') sendCode = 'dispute';
            save();
        }
        // §110.11 记了分的局：两边的统计算进本赛季（统计晚到的在 RSTAT 那里补）
        if (code === 'ok' && w) {
            m.winner = w;
            for (const pid of pairOf(m)) if (m.stat[pid]) addStat(m, pid);
        }
        // 推给两边（用户 2026-11-06"对局的过程看不到我的积分变化么"）：不用等联机程序下一次 RHELLO
        for (const pid of pairOf(m)) {
            const p = data.players[pid], to = m.ep[pid];
            if (!p || !to) continue;
            const win = !w ? '-' : pid === w ? '1' : '0';
            const delta = !w ? 0 : pid === w ? d : -d;
            send(`PBZS|RRESULT|${m.sid}|${m.mid}|${win}|${delta >= 0 ? '+' : ''}${delta}|${p.rating}|${rankOf(pid)}|${sendCode}`, to);
        }
    }

    function addStat(m, pid) {
        if (m.statDone[pid] || !m.winner || !pairOf(m).includes(pid)) return;
        m.statDone[pid] = true;
        const p = data.players[pid];
        // 用户 2026-11-06"玩家的排行榜里能额外显示这个玩家使用率最高的武器么"：每人本赛季每把武器用了几局
        for (const w of stats.add(m.stat[pid], pid === m.winner)) if (p) (p.wpn ||= {})[w] = (p.wpn[w] || 0) + 1;
        save();
    }

    function onControl(f, from) {
        const now = clock();
        switch (f[1]) {
            case 'RREG': {
                const pid = clean(f[2], 16), sec = clean(f[3], 64);
                if (sec.length < 32 || pidOf(sec) !== pid) { err('badsig', from); return true; }
                const p = data.players[pid];
                if (p && p.sec !== sec) { err('taken', from); return true; }
                if (!p) {
                    data.players[pid] = { sec, nick: cleanNick(f[4]), rating: START, w: 0, l: 0, since: now };
                    log(`[ranked] 新玩家 ${pid} ${cleanNick(f[4])}`);
                    save();
                }
                me(pid, from);
                return true;
            }
            case 'RHELLO': {
                const pid = verify(f, 5, from, now);
                if (!pid) return true;
                const p = data.players[pid], nick = cleanNick(f[4]);
                if (p.nick !== nick) { p.nick = nick; save(); }
                const ver = clean(f[6] || '', 20);
                if (p.ver !== ver) { p.ver = ver; save(); }
                if (isOld(p)) { err(`old|${cfg().minver}`, from); return true; }      // §188
                me(pid, from);
                // §202 作弊判定 / 撤销的提示：离线时攒着，下次 RHELLO 补发（新客户端按编号去重，旧客户端不认、忽略）
                if (p.notes?.length) { for (const x of p.notes) send(x, from); delete p.notes; save(); }
                return true;
            }
            case 'RSTART': {
                const pid = verify(f, 7, from, now);
                if (!pid) return true;
                if (isOld(data.players[pid])) { err(`old|${cfg().minver}`, from); return true; }    // §188 不开始 = 这局不计分
                const sid = clean(f[4], 16), mid = clean(f[5], 12), opp = clean(f[6], 16);
                if (!inSession(sid, pid, opp)) { send(`PBZS|RACK|${sid}|${mid}|nosession`, from); return true; }
                const m = matchOf(sid, mid, now);
                if (rosters.has(sid)) m.mesh = true;
                if (!m.start[pid]) m.opp[pid] = opp;      // 对手只认第一次报的：打到一半改口不算
                m.start[pid] = now;
                m.alive[pid] = now;
                m.ep[pid] = from;
                send(`PBZS|RACK|${sid}|${mid}|start`, from);
                return true;
            }
            case 'RALIVE': {
                const m = matches.get(`${clean(f[3], 16)}|${clean(f[4], 12)}`);
                const pid = clean(f[2], 16);
                if (!m || m.done || !m.start[pid]) return true;
                // §179.2 带签名的（RALIVE|pid|sid|mid|ts|sig）：验过才算；这一局见过带签名的之后，不带签名的（可能是别人替他发的）不算
                if (f.length >= 7) {
                    if (!verify(f, 6, from, now, 5, true)) return true;
                    m.aliveSigned[pid] = true;
                } else if (m.aliveSigned[pid]) return true;
                m.alive[pid] = now; m.ep[pid] = from;
                return true;
            }
            case 'RRES':
            case 'RRES2': {
                const v2 = f[1] === 'RRES2';
                const pid = verify(f, v2 ? 10 : 9, from, now);
                if (!pid) return true;
                const sid = clean(f[4], 16), mid = clean(f[5], 12), opp = clean(f[6], 16);
                const m = matches.get(`${sid}|${mid}`);
                send(`PBZS|RACK|${sid}|${mid}|res`, from);
                if (!m || !m.start[pid] || m.opp[pid] !== opp || !inSession(sid, pid, opp) || m.done || m.res[pid]) return true;
                // 同一局同一个人只认第一份：RRES2 已经收下、只是 RACK 丢了，客户端退回发 RRES 时上面 m.res[pid] 已拦，不会记两次
                m.res[pid] = { win: f[7] === '1', why: clean(f[8], 8), at: now, score: v2 ? clean(f[9], 8) : '' };
                m.ep[pid] = from;
                resolve(m, now, false);
                return true;
            }
            case 'RFP': {        // §210
                const pid = verify(f, 7, from, now);
                if (!pid) return true;
                const sid = clean(f[4], 16), mid = clean(f[5], 12);
                send(`PBZS|RACK|${sid}|${mid}|fp`, from);
                const m = matchOf(sid, mid, now);        // 可能比 RSTART 先到（UDP 不保序）
                if (!m.done && !m.fp[pid]) m.fp[pid] = clean(f[6], 16);
                return true;
            }
            case 'RSTAT': {
                const pid = verify(f, 7, from, now);
                if (!pid) return true;
                const sid = clean(f[4], 16), mid = clean(f[5], 12);
                const m = matches.get(`${sid}|${mid}`);
                send(`PBZS|RACK|${sid}|${mid}|stat`, from);
                if (!m || !m.start[pid] || m.stat[pid]) return true;
                m.stat[pid] = String(f[6] || '').slice(0, 1200);
                addStat(m, pid);
                return true;
            }
            case 'RSTATS':
                send(stats.query(f[2], f[3]), from);
                return true;
            case 'RTOP': {
                const list = ranking(), pages = Math.max(1, Math.ceil(list.length / PAGE));
                const page = Math.min(Math.max(1, Number(f[2]) || 1), pages);
                const rows = list.slice((page - 1) * PAGE, page * PAGE).map((pid, i) => {
                    const p = data.players[pid];
                    return `${(page - 1) * PAGE + i + 1}\t${shown(p.nick)}\t${p.rating}\t${p.w}\t${p.l}\t${titleOf(pid)}\t${stats.favWeapon(p)}\t${p.v || 0}`;
                });
                send(`PBZS|RTOPS||${page}|${pages}` + (rows.length ? '\n' + rows.join('\n') : ''), from);
                return true;
            }
            case 'RCHAL': {      // 12-11 挑战战绩：RCHAL|pid|ts|局号|c|分数|Boss|精英|小怪|秒|世界等级|[队友 <身份>~<昵称>|]签名
                const withMate = f.length >= 14;      // 12-11 一队一行：双人榜多一项队友（签名挪到第 13 项）
                const pid = verify(f, withMate ? 13 : 12, from, now);
                if (!pid) return true;
                const run = clean(f[4], 16);
                send(`PBZS|RACK|${run}|c|chal`, from);
                const n = (i, hi) => { const v = Number(f[i]); return Number.isInteger(v) && v >= 0 && v <= hi ? v : null; };
                const r = { sc: n(6, 1e6), b: n(7, 1e4), e: n(8, 1e5), m: n(9, 1e6), sec: n(10, 30 * 86400), lv: n(11, 999) };
                if (Object.values(r).some((v) => v === null)) return true;
                r.t = now;
                const [bcode, bdRaw] = String(f[5]).split(':');      // 12-24 登楼带束缚：榜代码后面跟 :<编号>（插件确认过这台认束缚才会这么发）
                const bd = bdRaw === undefined ? 0 : /^\d{1,3}$/.test(bdRaw) ? Number(bdRaw) : -1;
                const ck = { c2: 'chal2', c66: 'chal66', tw: 'tower', tw2: 'tower2', br: 'towerrush', br2: 'towerrush2', cz: 'chess', cz2: 'chess2' }[bcode] || 'chal';      // 12-11 第 5 项：c = 单人榜，c2 = 双人榜；12-21 c66 = 六十六天；12-23 tw / tw2 = 登楼
                const tower = ck.startsWith('tower');
                if (tower && (r.sc < 1 || r.sc > TOWER_TOP(ck) || r.sec < 20)) return true;      // 登楼挑战最多 51 层，Boss Rush 30 层
                if (ck.startsWith('chess') && !(r.sc <= 200 && r.b <= 10 && r.e >= 1 && r.e <= 4 && r.m <= 50 && r.lv >= 1 && r.lv <= 10 && r.sc === r.b * 10 + r.m + [50, 25, 10, 0][r.e - 1])) return true;      // 积分算式和 pbz_chess_rules.lua 的 R.score 一样
                if (bd < 0 || bd > BIND_MAX || (!tower && bd)) return true;
                if (tower) r.bd = bd;
                data[ck] ||= {};
                let key = pid, team = null;
                if ((ck === 'chal2' || ck === 'tower2' || ck === 'towerrush2') && withMate) {
                    const [mRaw, ...nParts] = String(f[12] || '').split('~');
                    const mPid = /^[0-9a-fA-F]{1,16}$/.test(mRaw || '') ? mRaw : '';
                    const mNick = cleanNick(nParts.join('~'));
                    const mate = mPid && mPid !== pid ? mPid : (mNick !== '?' ? 'n:' + mNick : '');
                    if (mate) {
                        const pids = [pid, mate].sort();
                        key = pids.join('+');
                        team = { pids, names: { [pid]: data.players[pid].nick, [mate]: data.players[mate]?.nick || mNick } };
                    }
                }
                const old = data[ck][key];
                // 两人都会交同一局：同样的数字 10 分钟内再来一次不算新的一局
                let sig = `${r.sc}|${r.b}|${r.e}|${r.m}` + (r.bd ? `|${r.bd}` : '');      // 用时两台差零点几秒，不进
                let dup = !!(old && old.lastSig === sig && now - (old.lastT || 0) < 600000);
                // 12-21 六十六天一局交好几次（倒下 / 弃权 / 离开房间）：第 13 项 r~<这局编号>，同一局只算一局
                if (ck === 'chal66' && withMate && /^r~[0-9a-fA-F]{1,16}$/.test(String(f[12] || ''))) {
                    sig = String(f[12]);
                    dup = !!(old && old.lastSig === sig);
                }
                const runs = (old?.runs || 0) + (dup ? 0 : 1);
                if (tower && old) {      // 只和同一种束缚的那条比，再从各种束缚里挑最好的当这一行
                    const same = old.sets[bd], was = old.bd + '|' + old.sc + '|' + old.sec;
                    if (!same || cmpOf(ck)(r, same) < 0) { old.sets[bd] = { ...r }; towerBest(ck, old); }
                    old.runs = runs;
                    if (!dup) { old.lastSig = sig; old.lastT = now; }
                    if (team) old.names = { ...(old.names || {}), ...team.names };
                    if (was !== old.bd + '|' + old.sc + '|' + old.sec) log(`[ranked] 登楼新纪录（${TOWER_NAME[ck]}）${chalNames(key, old)}：${towerPts(ck, old) / 100} 分 = ${old.sc} 层、束缚 ${old.bd}（×${bindPct(old.bd) / 100}）/ ${old.sec} 秒`);
                } else if (!old || cmpOf(ck)(r, old) < 0) {
                    data[ck][key] = { ...r, runs, lastSig: sig, lastT: now, ...(team || {}) };
                    if (tower) towerBest(ck, data[ck][key]);
                    if (tower) log(`[ranked] 登楼新纪录（${TOWER_NAME[ck]}）${chalNames(key, data[ck][key])}：${towerPts(ck, r) / 100} 分 = ${r.sc} 层、束缚 ${r.bd} / ${r.sec} 秒 / Boss ${r.b} / 倒下 ${r.e} / 击杀 ${r.m}`);
                    else log(`[ranked] 挑战新纪录（${ck === 'chess' ? '自走棋单人' : ck === 'chess2' ? '自走棋联机' : ck === 'chal2' ? '双人' : ck === 'chal66' ? '六十六天' : '单人'}）${chalNames(key, data[ck][key])}：${r.sc} 分 / Boss ${r.b} / 精英 ${r.e} / 小怪 ${r.m}（${r.sec} 秒）`);
                } else {
                    old.runs = runs;
                    if (!dup) { old.lastSig = sig; old.lastT = now; }
                    if (team) old.names = { ...(old.names || {}), ...team.names };      // 名字跟着最新的报
                }
                save();
                return true;
            }
            case 'RCTOP': {      // RCTOP|页|pid（可选，回我的名次）→ RCTOPS|页|总页数|我的名次|我的最好|榜号[|b1|束缚|折算分×100] \n 名次\t昵称\t分数\tBoss\t精英\t小怪\t秒\t等级\t局数
                const board = CHAL_KEYS[f[4]] ? Number(f[4]) : 1, ck = chalKey(board);      // 12-11 第 4 项 = 哪个榜（旧客户端不发 = 单人）
                const list = chalList(board), pages = Math.max(1, Math.ceil(list.length / PAGE));
                const page = Math.min(Math.max(1, Number(f[2]) || 1), pages);
                // 我的名次 = 有我在里面的最好那一行（双人榜一个人可能和不同队友各有一行）
                const mine = clean(f[3] || '', 16), mi = mine ? list.findIndex((key) => chalPids(key, data[ck][key]).includes(mine)) : -1, mr = mi >= 0 ? data[ck][list[mi]] : null;
                const rows = list.slice((page - 1) * PAGE, page * PAGE).map((key, i) => {
                    const c = data[ck][key];
                    return `${(page - 1) * PAGE + i + 1}\t${clean(shownNames(key, c), 52)}\t${c.sc}\t${c.b}\t${c.e}\t${c.m}\t${c.sec}\t${c.lv}\t${c.runs || 1}` + (ck.startsWith('tower') ? `\t${c.bd || 0}\t${towerPts(ck, c)}` : '');      // 后两列 12-24：束缚编号、折算分 × 100（旧插件只取前 9 列）
                });
                const meStr = (mr ? `${mi + 1}|${mr.sc}|${mr.b}|${mr.e}|${mr.m}` : '0||||') + `|${board}`
                    + (ck.startsWith('tower') ? `|b1|${mr ? mr.bd || 0 : ''}|${mr ? towerPts(ck, mr) : ''}` : '');      // b1 = 这台认束缚；后面是我那条的束缚和折算分
                send(`PBZS|RCTOPS|${page}|${pages}|${meStr}` + (rows.length ? '\n' + rows.join('\n') : ''), from);
                return true;
            }
            case 'RVLIST':      // 12-23 登楼的自定义关卡（pbz-levels.mjs）
            case 'RVGET': return levels.onOpen(f, from);
            case 'RVPUT':
            case 'RVDEL':
            case 'RVGOT':
            case 'RVREC': {
                const pid = verify(f, f.length - 1, from, now);
                if (pid) levels.onSigned(pid, f.slice(0, -1), from);
                return true;
            }
            case 'RWHO': {
                const pid = clean(f[2], 16), p = data.players[pid];
                if (p) send(`PBZS|RWHOIS|${pid}|${shown(p.nick)}|${p.rating}|${rankOf(pid)}|${titleOf(pid)}`, from);
                return true;
            }
        }
        return false;
    }

    // §325 两台服务器合并排位（旧服务器下线前）：同步工具（pbz-ranked-sync.mjs）把另一台的变化写成 <数据文件>.inbox.json
    // （先写 .tmp 再改名），这里每 2 秒看一次：同赛季才加（分数 / 胜 / 负 / 作废次数 / 常用武器的增量，新玩家照对方的账号建），
    // 记下编号 data.sync.last、马上存盘、删掉 inbox。同一个编号只加一次（存盘后、删文件前崩了也不会加两次）
    const inboxFile = file + '.inbox.json';
    let inboxCheck = 0;
    function inbox(now) {
        if (now - inboxCheck < 2000) return;
        inboxCheck = now;
        let text;
        try { text = fs.readFileSync(inboxFile, 'utf8'); } catch { return; }
        const drop = () => { try { fs.unlinkSync(inboxFile); } catch { /* 已经没了 */ } };
        let m;
        try { m = JSON.parse(text); } catch (e) { log(`[ranked] 合并文件读不了：${e.message}，删掉`); drop(); return; }
        if (!m || typeof m.id !== 'string' || !m.players) { drop(); return; }
        data.sync ||= {};
        if (data.sync.last === m.id) { drop(); return; }
        let n = 0;
        if (m.season === data.season) {
            const num = (x) => (Number.isFinite(Number(x)) ? Math.round(Number(x)) : 0);
            for (const [pid0, x] of Object.entries(m.players)) {
                const pid = clean(pid0, 16);
                let p = data.players[pid];
                if (!p) {
                    if (!x.sec || pidOf(x.sec) !== pid) continue;
                    p = data.players[pid] = { sec: x.sec, nick: cleanNick(x.nick), rating: START, w: 0, l: 0, since: num(x.since) || now };
                } else if (x.sec && p.sec !== x.sec) continue;
                p.rating += num(x.dr);
                p.w = Math.max(0, p.w + num(x.dw));
                p.l = Math.max(0, p.l + num(x.dl));
                if (num(x.dv)) p.v = Math.max(0, (p.v || 0) + num(x.dv));
                for (const [w, c] of Object.entries(x.dwpn || {})) {
                    const k = clean(w, 32), v = Math.max(0, ((p.wpn ||= {})[k] || 0) + num(c));
                    if (v) p.wpn[k] = v; else delete p.wpn[k];
                }
                n++;
            }
        }
        data.sync.last = m.id;
        data.sync.at = now;
        save();
        flush();
        drop();
        log(`[ranked] 合并 ${m.id}：${m.season === data.season ? `${n} 人` : `赛季不同（${m.season} / ${data.season}），跳过`}`);
    }

    function tick() {
        const now = clock();
        inbox(now);
        for (const m of matches.values()) {
            if (!m.done) resolve(m, now, now - m.at > MATCH_TTL);
            if (now - m.at > MATCH_TTL) matches.delete(m.key);
        }
        for (const [sid, s] of sessions) if (now - s.at > MATCH_TTL) sessions.delete(sid);
        for (const [id, r] of rosters) if (now - r.at > MATCH_TTL) rosters.delete(id);
        for (const [sig, t] of seen) if (now - t > TS_SKEW * 2000) seen.delete(sig);
        const today = dayOf(now);
        for (const k of Object.keys(data.pairs)) if (!k.startsWith(today)) { delete data.pairs[k]; dirty = true; }
        stats.tick();
    }

    // ---- §202 举报判定作弊后：作废这一场、退分、审计（判定本身在不公开的 pbz-verdict.mjs，这里只管 ranked.json 里的数）
    // 找举报说的那一场：先看内存里的对局（还没结算 = pending），再按 局号 + 两个人 + 时间 翻 history
    function findMatch(a, b, mid, t, windowMs) {
        mid = String(mid ?? '');
        if (!a || !b || !mid) return { state: 'none' };
        for (const m of matches.values()) {
            if (m.mid !== mid || !m.start[a] || !m.start[b] || m.at > t + 60_000) continue;
            if (!m.done) { if (t - m.at <= windowMs + MATCH_TTL) return { state: 'pending', sid: m.sid, mid }; continue; }
            const h = [...data.history].reverse().find((x) => x.sid === m.sid && x.mid === mid);
            if (h && t - h.t > windowMs) continue;
            return h ? histState(h) : { state: 'void', sid: m.sid, mid };
        }
        for (let i = data.history.length - 1; i >= 0; i--) {
            const h = data.history[i];
            if (h.mid !== mid || h.t > t + 60_000 || t - h.t > windowMs) continue;
            const ps = h.w ? [h.w, h.l] : h.ps || [];
            if (ps.includes(a) && ps.includes(b)) return histState(h);
        }
        return { state: 'none' };
    }
    const histState = (h) => (h.w ? { state: 'found', sid: h.sid, mid: h.mid, w: h.w, l: h.l, d: h.d, t: h.t, host: h.h || '', season: seasonOf(h.t) }
                                  : { state: 'void', sid: h.sid, mid: h.mid });
    // 这一场里这个 pid 上报 / 心跳用的地址（内存里，6 小时；不存盘）
    const epOf = (sid, mid, pid) => matches.get(`${sid}|${mid}`)?.ep[pid] || '';
    const verdictOf = (sid, mid) => data.verdicts.find((v) => v.sid === sid && v.mid === String(mid));
    function notify(pid, text, to) {
        const p = data.players[pid];
        if (!p) return;
        (p.notes ||= []).push(text);
        if (p.notes.length > 10) p.notes.splice(0, p.notes.length - 10);
        if (to) send(text, to);
    }
    // RVERDICT|<判定号>|<sid>|<mid>|<v 作废 / u 撤销>|<t 被判的人 / r 举报人>|<分数变化，带正负号>|<现在的分数>|<名次>
    function tell(v, kind, deltaOf) {
        for (const [pid, role] of [[v.target, 't'], [v.reporter, 'r']]) {
            const p = data.players[pid];
            if (!p) continue;
            const dl = deltaOf(pid);
            notify(pid, `PBZS|RVERDICT|${v.id}|${v.sid}|${v.mid}|${kind}|${role}|${dl >= 0 ? '+' : ''}${dl}|${p.rating}|${rankOf(pid)}`, epOf(v.sid, v.mid, pid));
        }
    }
    // o = { sid, mid, target, reporter, refundIfTargetLost, recordOnly, info }；同一场只处理一次（撤销过的也不再处理）
    function voidForCheat(o) {
        const now = clock();
        const mid = String(o.mid);
        if (verdictOf(o.sid, mid)) return { ok: false, why: 'done' };
        const h = [...data.history].reverse().find((x) => x.sid === o.sid && x.mid === mid);
        if (!h || !h.w) return { ok: false, why: 'nomatch' };
        if (![h.w, h.l].includes(o.target) || ![h.w, h.l].includes(o.reporter) || o.target === o.reporter) return { ok: false, why: 'notpair' };
        const id = 'V' + now.toString(36).toUpperCase() + crypto.randomBytes(2).toString('hex').toUpperCase();
        const sameSeason = sinceReset(h.t);
        const refund = !o.recordOnly && h.d > 0 && sameSeason && (h.w === o.target || !!o.refundIfTargetLost);
        const v = { id, t: now, sid: h.sid, mid, target: o.target, reporter: o.reporter, w: h.w, l: h.l, d: h.d, matchT: h.t,
                    season: seasonOf(h.t), refunded: refund, status: o.recordOnly ? 'recorded' : 'executed',
                    why: o.recordOnly ? (o.recordWhy || 'record') : !refund ? (h.d <= 0 ? 'nodelta' : !sameSeason ? 'season' : 'targetlost') : '',
                    targetNick: data.players[o.target]?.nick || '?', reporterNick: data.players[o.reporter]?.nick || '?', ...(o.info || {}) };
        if (refund) {
            const pw = data.players[h.w], pl = data.players[h.l];
            if (pw) { pw.rating -= h.d; pw.w = Math.max(0, pw.w - 1); }
            if (pl) { pl.rating += h.d; pl.l = Math.max(0, pl.l - 1); }
        }
        h.x = id;
        if (!o.recordOnly && data.players[o.target]) data.players[o.target].cheat = (data.players[o.target].cheat || 0) + 1;
        data.verdicts.push(v);
        if (data.verdicts.length > 5000) data.verdicts.splice(0, data.verdicts.length - 5000);
        save();
        log(`[verdict] ${id} 对局 ${h.sid}|${mid}：${v.targetNick} 判定作弊（举报人 ${v.reporterNick}）`
            + (refund ? `，作废、退分 ±${h.d}` : v.status === 'recorded' ? '，只记录' : `，不退分（${v.why}）`));
        if (!o.recordOnly) tell(v, 'v', (pid) => (!refund ? 0 : pid === h.w ? -h.d : h.d));
        return { ok: true, v };
    }
    // 人工撤销：退过的分加回去（同赛季才加；跨赛季只改状态）、作弊次数 −1、提示两边
    function undoVerdict(id, why = '') {
        const now = clock();
        const v = data.verdicts.find((x) => x.id === id);
        if (!v) return { ok: false, why: 'nofound' };
        if (v.status !== 'executed') return { ok: false, why: v.status };
        const back = v.refunded && v.season >= data.season;
        if (back) {
            const pw = data.players[v.w], pl = data.players[v.l];
            if (pw) { pw.rating += v.d; pw.w++; }
            if (pl) { pl.rating -= v.d; pl.l++; }
        }
        const p = data.players[v.target];
        if (p) p.cheat = Math.max(0, (p.cheat || 0) - 1);
        const h = data.history.find((x) => x.x === id);
        if (h) delete h.x;
        v.status = 'undone';
        v.undo = { t: now, why: clean(why, 120), restored: back };
        save();
        log(`[verdict] ${id} 已撤销（${v.undo.why || '没写原因'}）${back ? `，分数恢复 ±${v.d}` : v.refunded ? '，跨赛季了，分数不动' : ''}`);
        tell(v, 'u', (pid) => (!back ? 0 : pid === v.w ? v.d : -v.d));
        return { ok: true, v };
    }
    // ---- §202 END

    return {
        onControl,
        tick,
        flush: () => { flush(); levels.flush(); },
        levels,
        stats,
        findMatch,
        epOf,
        voidForCheat,
        undoVerdict,
        cheatOf: (pid) => data.players[pid]?.cheat || 0,
        known: (pid) => !!data.players[pid],
        titleOf,
        maskName: shown,      // 大厅服务端转发房间名 / 昵称前也过这里
        // 大厅服务器在客机 JOIN 排位房间时调：记下这个会话的两方
        session(sid, host, client) { sessions.set(sid, { host, client, at: clock() }); },
        // 12-24 新版对决房：客机 JOIN（host = false）/ 房主每次 REG（host = true，换房主后也从这里跟着换）时调
        roster: rosterAdd,
        // 能不能进盟主房：'' = 能；'unknown' 没登记；'old|<最低版本>' 版本低（同 RSTART 的规矩，早点挡在门口）
        gate: (pid) => (!data.players[pid] ? 'unknown' : isOld(data.players[pid]) ? `old|${cfg().minver}` : ''),
        data: () => data,
    };
}

// §179.3 争议记录（客机复核报的）：按被报的人汇总——几次、几个不同的人报、其中他当主机的几次、最近几条。all = 每条都列
export function dumpDisputes(data, all = false) {
    const list = data.disputes || [];
    const nick = (pid) => data.players?.[pid]?.nick || '?';
    const when = (t) => new Date(t + 8 * 3600_000).toISOString().slice(0, 16).replace('T', ' ');
    const one = (x) => `  ${when(x.t)}  ${x.byNick || nick(x.by)} 报 ${x.againstNick || nick(x.against)}（${x.n} 处）  对局 ${x.sid}|${x.mid}  `
        + `${x.w ? (x.w === x.by ? '报的人赢' : '报的人输') : '没分胜负'} ${x.code}${x.d ? ' ±' + x.d : ''}${x.host === x.against ? '  对方是主机' : ''}`;
    if (!list.length) return '没有争议记录';
    const by = new Map();
    for (const x of list) {
        const g = by.get(x.against) || { n: 0, reporters: new Set(), asHost: 0, rows: [] };
        g.n++; g.reporters.add(x.by); if (x.host === x.against) g.asHost++; g.rows.push(x);
        by.set(x.against, g);
    }
    const out = [`共 ${list.length} 条争议，涉及 ${by.size} 人（按被报次数排）`];
    for (const [pid, g] of [...by].sort((a, b) => b[1].n - a[1].n)) {
        out.push(`${nick(pid)} [${pid}]：被报 ${g.n} 次（${g.reporters.size} 个不同的人，其中当主机 ${g.asHost} 次）`);
        for (const x of all ? g.rows : g.rows.slice(-3)) out.push(one(x));
    }
    return out.join('\n');
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
    const i = process.argv.indexOf('--dump-disputes');
    if (i < 0 || !process.argv[i + 1]) {
        console.log('用法：node server/pbz-ranked.mjs --dump-disputes <ranked.json> [--all]');
        process.exit(1);
    }
    console.log(dumpDisputes(JSON.parse(fs.readFileSync(process.argv[i + 1], 'utf8')), process.argv.includes('--all')));
}
