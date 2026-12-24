// 登楼的自定义关卡（12-23）：玩家上传、下载、每个关卡的下载人数和最高进度。由 pbz-ranked.mjs 载入，身份和签名用排位那套。
// 存在 <排位数据文件>.levels.json（和排位分开：一个关卡最多 6 KB，别每次记分都重写）。许可证 AGPL-3.0（见 server/LICENSE），不提供任何担保。
//
// 协议（PBZS| 控制包；带 sig 的先由 pbz-ranked.mjs 验签）：
//   RVLIST|页|pid|排序（new / hot）          ← RVLISTS|页|总页数|总数|我的关卡编号|第几段|几段 \n 一行一个（\t 分隔）：
//                                              编号 名字 作者 层数 下载人数 最高层 最高用时秒 最高是谁 内容指纹 更新时间(Unix 秒) 内容字节数 最高怪物等级
//   RVGET|编号|第几片（0 起）                ← RVDATA|编号|指纹|第几片|几片|名字|作者|内容；没有这个关卡 ← RVNONE|编号
//   RVPUT|pid|ts|指纹|第几片|几片|名字|内容|sig   ← RACK|指纹|片|vput（还没齐）；齐了 ← RVOK|指纹|ok / same / bad / full|编号
//   RVDEL|pid|ts|sig                         ← RVOK|-|del|编号
//   RVGOT|pid|ts|流水号|编号|指纹|sig        下载完成，下载人数 +1（同一个人同一份只算一次）← RACK|流水号|v|vgot
//   RVREC|pid|ts|流水号|编号|指纹|层|秒|队友身份~昵称|sig   这个关卡打到第几层 ← RACK|流水号|v|vrec；只留最高的一条
// 规则（用户 12-23）：一个玩家只能有一个关卡；内容变了再上传 = 新地图，下载人数和最高进度清掉；只改名字不清
import fs from 'node:fs';

export const LIM = { floors: 51, kinds: 60, mobs: 10, level: 100, bytes: 6000, name: 16, total: 3000 };      // 和 pbz_tower_rules.lua 的 R.C_* 一致
const PAGE = 8, ROWS = 4, PIECE = 900, SAVE_DELAY = 5000;
const clean = (s, n) => [...String(s ?? '').replace(/[|~\t\r\n\x00-\x1f]/g, ' ').trim()].slice(0, n).join('');

export function hash(s) {      // FNV-1a 64 位，和客户端 R.hash 一样
    let h = 0xcbf29ce484222325n;
    for (const b of Buffer.from(String(s), 'utf8')) h = ((h ^ BigInt(b)) * 0x100000001b3n) & 0xffffffffffffffffn;
    return h.toString(16).padStart(16, '0');
}
// 内容对不对；对就返回 { floors, level }。怪认不认识服务端不管（跟着模组版本走），只查格式和数量
export function parse(data) {
    if (typeof data !== 'string' || data.length > LIM.bytes) return null;
    const m = /^[12];([A-Za-z0-9_]+(?:,[A-Za-z0-9_]+)*);([0-9.*chrp:/]+)$/.exec(data);      // 2; = 每层可以带 c<玩家能力 1–41>、h<Boss 血量 10–300%>、p（打完给三选一）；1; 是旧的，没有这几样
    if (!m) return null;
    const keys = m[1].split(','), floors = m[2].split('/');
    if (keys.length > LIM.kinds || keys.some((k) => k.length > 60) || new Set(keys).size !== keys.length || floors.length > LIM.floors) return null;
    let level = 0;
    for (const f of floors) {
        const x = /^(\d{1,3})(?:c(\d{1,2}))?(?:h(\d{1,3}))?r?p?:(\d{1,2}\*\d{1,2}(?:\.\d{1,2}\*\d{1,2})*)$/.exec(f);
        if (!x || (x[2] !== undefined && (Number(x[2]) < 1 || Number(x[2]) > 41)) || (x[3] !== undefined && (Number(x[3]) < 10 || Number(x[3]) > 300))) return null;
        const lv = Number(x[1]);
        if (lv < 1 || lv > LIM.level) return null;
        level = Math.max(level, lv);
        let n = 0;
        for (const p of x[4].split('.')) {
            const [k, c] = p.split('*').map(Number);
            if (k >= keys.length || c < 1) return null;
            n += c;
        }
        if (n > LIM.mobs) return null;
    }
    return { floors: floors.length, level };
}

export function createLevels({ file, log = () => {}, send, nickOf, idOf, show = (s) => s, now: clock = Date.now }) {
    let data = { v: 1, levels: {} };      // 编号 → { pid, name, author, data, rev, floors, level, t, got: { pid: 1 }, best: { floor, sec, pids, name, t } }
    try { const d = JSON.parse(fs.readFileSync(file, 'utf8')); if (d && d.levels) data = d; }
    catch (e) { if (e.code !== 'ENOENT') log(`[levels] 读不了 ${file}：${e.message}，从空的开始`); }
    let dirty = false, timer = null;
    function flush() {
        timer = null;
        if (!dirty) return;
        dirty = false;
        try { fs.writeFileSync(file + '.tmp', JSON.stringify(data)); fs.renameSync(file + '.tmp', file); }
        catch (e) { log(`[levels] 写不了 ${file}：${e.message}`); }
    }
    function save() {
        dirty = true;
        if (!timer) { timer = setTimeout(flush, SAVE_DELAY); timer.unref?.(); }
    }
    const count = (l) => Object.keys(l.got || {}).length;
    const uploads = new Map();      // pid → { rev, parts, n, name, at }

    function store(pid, rev, name, text) {
        const id = idOf(pid), old = data.levels[id], info = parse(text);
        if (!info || hash(text) !== rev || !name) return ['bad', id];
        if (!old && Object.keys(data.levels).length >= LIM.total) return ['full', id];
        const t = clock();
        if (old && old.rev === rev) {      // 内容没变：只更新名字
            old.name = name; old.author = nickOf(pid); save();
            return ['same', id];
        }
        data.levels[id] = { pid, name, author: nickOf(pid), data: text, rev, floors: info.floors, level: info.level, t, got: {}, best: null };
        log(`[levels] ${nickOf(pid)} ${old ? '换了' : '上传了'}关卡「${name}」：${info.floors} 层，${text.length} 字节`);
        save();
        return ['ok', id];
    }

    // 不用签名的：看列表、取内容
    function onOpen(f, from) {
        if (f[1] === 'RVLIST') {
            const all = Object.entries(data.levels), hot = f[4] === 'hot';
            all.sort(([, a], [, b]) => (hot ? count(b) - count(a) : 0) || b.t - a.t);
            const pages = Math.max(1, Math.ceil(all.length / PAGE)), page = Math.min(Math.max(1, Number(f[2]) || 1), pages);
            const mine = /^[0-9a-f]{16}$/.test(f[3] || '') && data.levels[idOf(f[3])] ? idOf(f[3]) : '';
            const rows = all.slice((page - 1) * PAGE, page * PAGE).map(([id, l]) => {
                const b = l.best;
                return [id, show(l.name), clean(show(l.author), 12), l.floors, count(l), b ? b.floor : 0, b ? b.sec : 0, b ? clean(show(b.name), 24) : '', l.rev, Math.floor(l.t / 1000), l.data.length, l.level].join('\t');
            });
            const n = Math.max(1, Math.ceil(rows.length / ROWS));      // 一包最多 4 行，别超过一个 UDP 包能安全走的大小
            for (let i = 0; i < n; i++) send(`PBZS|RVLISTS|${page}|${pages}|${all.length}|${mine}|${i + 1}|${n}` + rows.slice(i * ROWS, (i + 1) * ROWS).map((r) => '\n' + r).join(''), from);
            return true;
        }
        if (f[1] === 'RVGET') {
            const l = data.levels[clean(f[2], 16)];
            if (!l) { send(`PBZS|RVNONE|${clean(f[2], 16)}`, from); return true; }
            const n = Math.ceil(l.data.length / PIECE), i = Math.min(Math.max(0, Number(f[3]) || 0), n - 1);
            send(`PBZS|RVDATA|${clean(f[2], 16)}|${l.rev}|${i}|${n}|${show(l.name)}|${show(l.author)}|${l.data.slice(i * PIECE, (i + 1) * PIECE)}`, from);
            return true;
        }
        return false;
    }

    // 验过签名的（f 是去掉签名的字段）
    function onSigned(pid, f, from) {
        const t = clock();
        switch (f[1]) {
            case 'RVPUT': {
                const rev = clean(f[4], 16), i = Number(f[5]), n = Number(f[6]), name = clean(f[7], LIM.name), id = idOf(pid);
                if (!/^[0-9a-f]{16}$/.test(rev) || !(n >= 1 && n <= 10) || !(i >= 0 && i < n)) return;
                const cur = data.levels[id];
                let u = uploads.get(pid);
                if (cur && cur.rev === rev && cur.name === name && !(u && u.rev === rev)) { send(`PBZS|RVOK|${rev}|${cur.fresh === rev ? 'ok' : 'same'}|${id}`, from); return; }      // 收齐过了，那次的回话丢了
                if (!u || u.rev !== rev || u.n !== n || t - u.at > 60_000) { u = { rev, n, parts: [], at: t }; uploads.set(pid, u); }
                u.at = t; u.name = name; u.parts[i] = String(f[8] || '').slice(0, 1000);
                for (let k = 0; k < n; k++) if (u.parts[k] === undefined) { send(`PBZS|RACK|${rev}|${i}|vput`, from); return; }
                uploads.delete(pid);
                const [ok] = store(pid, rev, name, u.parts.join(''));
                if (ok === 'ok') data.levels[id].fresh = rev;
                send(`PBZS|RVOK|${rev}|${ok}|${id}`, from);
                return;
            }
            case 'RVDEL': {
                const id = idOf(pid);
                if (data.levels[id]) { log(`[levels] ${nickOf(pid)} 撤下了关卡「${data.levels[id].name}」`); delete data.levels[id]; save(); }
                send(`PBZS|RVOK|-|del|${id}`, from);
                return;
            }
            case 'RVGOT': {
                send(`PBZS|RACK|${clean(f[4], 16)}|v|vgot`, from);
                const l = data.levels[clean(f[5], 16)];
                if (l && l.rev === f[6] && pid !== l.pid && !(l.got ||= {})[pid]) { l.got[pid] = 1; save(); }
                return;
            }
            case 'RVREC': {
                send(`PBZS|RACK|${clean(f[4], 16)}|v|vrec`, from);
                const l = data.levels[clean(f[5], 16)], floor = Number(f[7]), sec = Number(f[8]);
                if (!l || l.rev !== f[6] || !Number.isInteger(floor) || floor < 1 || floor > l.floors || !Number.isInteger(sec) || sec < 1 || sec > 30 * 86400) return;
                const b = l.best;
                if (b && (b.floor > floor || (b.floor === floor && b.sec <= sec))) return;
                const [, ...nk] = String(f[9] || '').split('~'), mate = clean(nk.join('~'), 24);
                l.best = { floor, sec, pid, name: clean(nickOf(pid), 24) + (mate ? ' + ' + mate : ''), t };
                log(`[levels] 关卡「${l.name}」新的最高进度：${l.best.name} ${floor} / ${l.floors} 层，${sec} 秒`);
                save();
            }
        }
    }
    return { onOpen, onSigned, flush, data: () => data };
}
