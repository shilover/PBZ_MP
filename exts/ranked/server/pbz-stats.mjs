// 武林盟主排位的武器 / 影之武装 / 招式统计 + 网页（docs/HANDOVER.md §110.11）。由 pbz-ranked.mjs 加载，和它一样不公开源码。
// 用户 2026-11-06："能做武器使用率统计么""只做排位就行，招式能统计也可以统计，网页端也可以做"。
//
// 每局结束两边的联机程序各发一份自己这局的统计（RSTAT，签名同 RRES），只有记了分的局（RRESULT ok）才算进本赛季的统计：
//   RSTAT|pid|ts|sid|mid|<统计>|sig   统计 = w=<文件夹/资源名>:<占比%>,…;e=<影之武装>;m=<招式>:<用了几次>:<命中>:<被格挡>:<落空>:<伤害>,…
//   RSTATS|<w 武器 / e 影之武装 / m 招式>|<页>   ← RSTATSR|<种类>|<赛季>|<页>|<总页数>|<本赛季计入的人次>\n<一行一个，\t 分隔>
//     武器 / 影之武装：名字\t用了几人次\t使用率%\t胜率%     招式：名字\t用了几次\t命中率%\t被格挡%\t平均伤害
// 武器按"这局拿着它的时间占 20% 以上"算用过（一局可以算两把）；影之武装按装着的那一个算。
// 网页：createStats 给了 webDir 时每分钟（有变化才）写 <webDir>/ranked.json，第一次再写 index.html（静态页，自己拉 json）。
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const PAGE = 10;
const MIN_SHARE = 20;
const WEB_EVERY = 60_000;

// ---- 名字
const HERE = path.dirname(fileURLToPath(import.meta.url));
export function loadNames(file = path.join(HERE, 'pbz-names.json')) {
    try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch { return { weapon: {}, phantom: {}, overrides: {} }; }
}

// "Double/JueYing"、"ShuangYue" → 中文名；查不到给资源名
export function weaponName(raw, names, kind = 'weapon') {
    const [folder, asset] = raw.includes('/') ? raw.split('/') : [raw, raw];
    const tab = names[kind] || {}, ov = names.overrides || {};
    for (const k of [asset, folder]) {
        if (ov[k]) return ov[k];
        if (tab[k]) return tab[k];
    }
    // 模糊匹配只给 4 个字母以上的（招式名拆出来的 A / B 之类别误中）：ShuangYue → TianShaShuangYue，ZhanMa → ZhanMaBlade
    for (const k of [asset, folder]) {
        if (k.length < 4) continue;
        const hit = Object.keys(tab).find((id) => id.endsWith(k) || id.startsWith(k) || (id.length >= 4 && k.endsWith(id)));
        if (hit) return tab[hit];
    }
    return asset;
}

// 招式没有官方中文名表（游戏数据没解包到技能名），按名字的结构拼一个看得懂的：Double_Air_A → 黑伤双刃 · 空中 A
const MOVE_WORDS = {
    Air: '空中', AdvancedDash: '闪身', Dash: '冲刺', Stance: '架势', Charge: '蓄力', Charged: '蓄力', DeflectCounter: '弹反反击',
    Counter: '反击', PerfectDodge: '完美闪避', Dodge: '闪避', Summon: '召唤', Ultimate: '绝技', Execution: '处决', Execute: '处决',
    Heavy: '重击', Light: '轻击', Throw: '投掷', Jump: '跳', Sprint: '疾跑', Snap: '瞬', Draw: '拔刀', Release: '松手', Combo: '连招',
    Special: '特殊', Skill: '武器技', Finisher: '收招', Parry: '格挡', Block: '格挡', Clone: '分身', Passive: '被动',
};
export function moveName(raw, names) {
    const parts = raw.split('_').filter(Boolean);
    const out = [];
    for (const p of parts) {
        if (MOVE_WORDS[p]) { out.push(MOVE_WORDS[p]); continue; }
        const w = weaponName(p, names, 'weapon');
        if (w !== p) { out.push(w); continue; }
        const e = weaponName(p, names, 'phantom');
        if (e !== p) { out.push(e); continue; }
        out.push(p);
    }
    // 第一个是武器名时和后面隔开：黑伤双刃 · 空中 A
    return out.length > 1 ? out[0] + ' · ' + out.slice(1).join(' ') : out[0] || raw;
}

// ---- 解析联机程序发来的统计
export function parseStat(s) {
    const r = { w: {}, e: '', m: {} };
    for (const part of String(s || '').split(';')) {
        const i = part.indexOf('=');
        if (i < 0) continue;
        const k = part.slice(0, i), v = part.slice(i + 1);
        if (k === 'e') r.e = v.slice(0, 64);
        else if (k === 'w') for (const x of v.split(',')) { const [n, p] = x.split(':'); if (n && Number(p) > 0) r.w[n.slice(0, 64)] = Math.min(100, Number(p)); }
        else if (k === 'm') for (const x of v.split(',')) {
            const [n, u, h, d, ms, dmg] = x.split(':');
            const uses = Math.min(500, Number(u) || 0);
            if (n && uses > 0) r.m[n.slice(0, 64)] = { uses, hit: Math.min(uses, Number(h) || 0), deflect: Math.min(uses, Number(d) || 0), miss: Math.min(uses, Number(ms) || 0), dmg: Math.min(1e7, Number(dmg) || 0) };
        }
    }
    return r;
}

export function createStats({ data, names = loadNames(), webDir = '', log = () => {}, ranking = () => [], show = (s) => s, now = Date.now }) {
    // data.stats 跟着排位数据一起存盘：{ season, people, weapons: {名: {n,w}}, edges: {名: {n,w}}, moves: {名: {uses,hit,deflect,miss,dmg}} }
    const fresh = (season) => ({ season, people: 0, weapons: {}, edges: {}, moves: {} });
    if (!data.stats) data.stats = fresh(data.season);
    let webDirty = true, webAt = 0;

    function rollSeason(season) {
        if (data.stats.season === season) return;
        (data.statsPast ||= []).push(data.stats);
        if (data.statsPast.length > 24) data.statsPast.shift();
        data.stats = fresh(season);
        webDirty = true;
    }

    // 一个人这局的统计算进本赛季（won = 这个人赢了）；返回这局算"用过"的武器（排行榜上的常用武器用）
    function add(stat, won) {
        const st = data.stats, s = parseStat(stat), used = [];
        st.people++;
        for (const [w, share] of Object.entries(s.w)) {
            if (share < MIN_SHARE) continue;
            used.push(w);
            const x = (st.weapons[w] ||= { n: 0, w: 0 });
            x.n++; if (won) x.w++;
        }
        if (s.e) { const x = (st.edges[s.e] ||= { n: 0, w: 0 }); x.n++; if (won) x.w++; }
        for (const [m, v] of Object.entries(s.m)) {
            const x = (st.moves[m] ||= { uses: 0, hit: 0, deflect: 0, miss: 0, dmg: 0 });
            x.uses += v.uses; x.hit += v.hit; x.deflect += v.deflect; x.miss += v.miss; x.dmg += v.dmg;
        }
        webDirty = true;
        return used;
    }

    // 一个玩家本赛季用得最多的武器的中文名（p.wpn = {武器: 局数}，同样多取先出现的）；没有 = ''
    function favWeapon(p) {
        let best = '', n = 0;
        for (const [w, c] of Object.entries(p.wpn || {})) if (c > n) { best = w; n = c; }
        return best ? weaponName(best, names, 'weapon') : '';
    }

    const pct = (a, b) => (b > 0 ? Math.round((a * 100) / b) : 0);
    function rows(kind) {
        const st = data.stats;
        if (kind === 'm') {
            return Object.entries(st.moves).sort(([, a], [, b]) => b.uses - a.uses).map(([k, v]) => ({
                raw: k, name: moveName(k, names), uses: v.uses, hitPct: pct(v.hit, v.uses), deflectPct: pct(v.deflect, v.uses),
                avgDmg: v.hit > 0 ? Math.round(v.dmg / v.hit) : 0,
            }));
        }
        const tab = kind === 'e' ? st.edges : st.weapons;
        return Object.entries(tab).sort(([, a], [, b]) => b.n - a.n).map(([k, v]) => ({
            raw: k, name: weaponName(k, names, kind === 'e' ? 'phantom' : 'weapon'), n: v.n, usePct: pct(v.n, st.people), winPct: pct(v.w, v.n),
        }));
    }

    // RSTATS 的回答
    function query(kind, page) {
        kind = kind === 'e' || kind === 'm' ? kind : 'w';
        const all = rows(kind), pages = Math.max(1, Math.ceil(all.length / PAGE));
        page = Math.min(Math.max(1, Number(page) || 1), pages);
        const body = all.slice((page - 1) * PAGE, page * PAGE).map((r) => (kind === 'm'
            ? `${r.name}\t${r.uses}\t${r.hitPct}\t${r.deflectPct}\t${r.avgDmg}`
            : `${r.name}\t${r.n}\t${r.usePct}\t${r.winPct}`));
        return `PBZS|RSTATSR|${kind}|${data.stats.season}|${page}|${pages}|${data.stats.people}` + (body.length ? '\n' + body.join('\n') : '');
    }

    function tick(force) {
        if (!webDir || !(webDirty || force) || now() - webAt < WEB_EVERY && !force) return;
        webDirty = false;
        webAt = now();
        const snap = {
            updated: new Date(now()).toISOString(), season: data.stats.season, people: data.stats.people,
            top: ranking().slice(0, 100), weapons: rows('w'), edges: rows('e'), moves: rows('m').slice(0, 60),
            champions: (data.champions || []).slice(-12).map((c) => ({ ...c, top: (c.top || []).map((t) => ({ ...t, nick: show(t.nick) })) })),
        };
        try {
            fs.mkdirSync(webDir, { recursive: true });
            fs.writeFileSync(path.join(webDir, 'ranked.json.tmp'), JSON.stringify(snap));
            fs.renameSync(path.join(webDir, 'ranked.json.tmp'), path.join(webDir, 'ranked.json'));
            const html = path.join(webDir, 'index.html');
            const src = path.join(HERE, 'pbz-web.html');
            if (fs.existsSync(src) && (!fs.existsSync(html) || fs.statSync(html).mtimeMs < fs.statSync(src).mtimeMs)) fs.copyFileSync(src, html);
        } catch (e) { log(`[stats] 写不了网页 ${webDir}：${e.message}`); }
    }

    return { add, query, rows, tick, rollSeason, favWeapon, markDirty: () => { webDirty = true; } };
}
