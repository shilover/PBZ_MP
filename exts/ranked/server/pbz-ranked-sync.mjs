// §325 两台大厅服务器的武林盟主排位合并（旧服务器下线前用；用户 2026-11-15："盟主排行同步和合并一下数据，直到旧服务器关掉"）。
// 跑在新服务器上（systemd 定时器每分钟一次）：读本机和旧服务器的 ranked.json，各自和"上次同步后的样子"比出增量，
// 把 A 的增量写进 B 的 inbox、B 的写进 A 的（pbz-ranked.mjs 每 2 秒收一次），两边的排行榜就是两边对局加在一起。
//   - 账号天然对得上：pid = sha256(sec) 前 16 位，同一个玩家在两台上是同一个 pid；对方没有的玩家照原账号（sec / 昵称）建
//   - 增量 = 分数、胜、负、作废次数、常用武器局数；Elo 每局赢的加多少输的减多少，增量相加就是合并结果
//   - 不合并：对局记录 / 争议 / 作弊判定 / 每天同一对人 3 场的上限 / 武器招式统计页（各台自己的）
//   - 两台赛季不一样（月初刚换、另一台还没换）这一轮不动；换了赛季后增量按"新赛季从 1000 起"算
//   - 先存状态再发 inbox；没收到就每轮重发同一个编号（服务器按编号只加一次），收到了才把基准往前挪
// 用法：
//   node pbz-ranked-sync.mjs init  --local <ranked.json> --state <state.json> --remote-cmd "<ssh …>"   本机服务停着时：把旧服务器的数据拷过来当起点
//   node pbz-ranked-sync.mjs cycle --local <ranked.json> --state <state.json> --remote-cmd "<ssh …>"   同步一轮
// 旧服务器那边：root 的 authorized_keys 里这把钥匙 command= 限定成 pbz-ranked-sync-remote.sh（只认 get / put）
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

export const START = 1000;
const ZERO = () => ({ r: START, w: 0, l: 0, v: 0, wpn: {} });
const num = (x) => (Number.isFinite(Number(x)) ? Math.round(Number(x)) : 0);
const vecOf = (p) => ({ r: num(p.rating), w: num(p.w), l: num(p.l), v: num(p.v), wpn: { ...(p.wpn || {}) } });

// 一台服务器的 ranked.json → { pid: 向量 }
export function vecs(data) {
    const out = {};
    for (const [pid, p] of Object.entries(data.players || {})) out[pid] = vecOf(p);
    return out;
}

// 当前数据相对基准的增量（只列有变化的人；基准里没有 = 按新赛季起点 1000 / 0 算）。
// 每条都带建账号用的 sec / 昵称 / 登记时间：对方没有这个人时照原账号建（同一个 sec，玩家在两台上是同一个号）
export function diff(data, base, baseSeason) {
    const out = {};
    const fresh = baseSeason !== data.season;
    for (const [pid, p] of Object.entries(data.players || {})) {
        const b = (!fresh && base[pid]) || ZERO(), c = vecOf(p);
        const d = { dr: c.r - b.r, dw: c.w - b.w, dl: c.l - b.l, dv: c.v - b.v };
        const dwpn = {};
        for (const w of new Set([...Object.keys(c.wpn), ...Object.keys(b.wpn)])) {
            const x = num(c.wpn[w]) - num(b.wpn[w]);
            if (x) dwpn[w] = x;
        }
        if (!(d.dr || d.dw || d.dl || d.dv || Object.keys(dwpn).length)) continue;
        if (Object.keys(dwpn).length) d.dwpn = dwpn;
        out[pid] = { ...d, sec: p.sec, nick: p.nick, since: p.since };
    }
    return out;
}

// 照 pbz-ranked.mjs inbox() 的算法把增量加到向量上（胜 / 负 / 作废 / 武器不低于 0），算"对方收下以后它的样子"
export function apply(base, delta) {
    const out = {};
    for (const [pid, v] of Object.entries(base)) out[pid] = { ...v, wpn: { ...v.wpn } };
    for (const [pid, d] of Object.entries(delta)) {
        const v = out[pid] || (d.sec ? ZERO() : null);
        if (!v) continue;
        v.r += num(d.dr);
        v.w = Math.max(0, v.w + num(d.dw));
        v.l = Math.max(0, v.l + num(d.dl));
        v.v = Math.max(0, v.v + num(d.dv));
        for (const [w, c] of Object.entries(d.dwpn || {})) {
            const x = Math.max(0, num(v.wpn[w]) + num(c));
            if (x) v.wpn[w] = x; else delete v.wpn[w];
        }
        out[pid] = v;
    }
    return out;
}

// 同步一轮（纯逻辑，读写交给 io：{ putLocal(msg), putRemote(msg), log(text), now }）。返回 state（调用方存盘）和这轮做了什么
export function cycle(state, L, R, io) {
    const log = io.log || (() => {});
    const now = io.now ?? Date.now();
    const p = state.pending;
    if (p) {
        const okL = !p.local || L.sync?.last === p.local.id;
        const okR = !p.remote || R.sync?.last === p.remote.id;
        if (!(okL && okR)) {
            // 还没收下：重发同一份（同一个编号服务器只加一次）
            if (!okL) io.putLocal(p.local);
            if (!okR) io.putRemote(p.remote);
            if (now - p.at > 5 * 60_000) log(`[sync] ${p.id} 已经 ${Math.round((now - p.at) / 60_000)} 分钟没被收下（本机 ${okL ? '已收' : '未收'} / 旧服务器 ${okR ? '已收' : '未收'}）`);
            return { state, did: 'waiting' };
        }
        state = { ...state, local: p.nextLocal, remote: p.nextRemote, pending: null };
        log(`[sync] ${p.id} 两边都收下了`);
    }
    if (L.season !== R.season) { log(`[sync] 两台赛季不一样（本机 ${L.season} / 旧服务器 ${R.season}），这轮不动`); return { state, did: 'season' }; }
    const dL = diff(L, state.local, state.season), dR = diff(R, state.remote, state.season);
    const nL = Object.keys(dL).length, nR = Object.keys(dR).length;
    if (!nL && !nR) {
        if (state.season !== L.season) state = { ...state, season: L.season, local: vecs(L), remote: vecs(R) };
        return { state, did: 'idle' };
    }
    const id = 'S' + now.toString(36).toUpperCase();
    const pending = {
        id, at: now,
        local: nR ? { id: id + 'L', season: L.season, players: dR } : null,      // 旧服务器的变化 → 本机
        remote: nL ? { id: id + 'R', season: R.season, players: dL } : null,     // 本机的变化 → 旧服务器
        nextLocal: apply(vecs(L), dR),
        nextRemote: apply(vecs(R), dL),
    };
    state = { ...state, season: L.season, pending };
    io.saveState?.(state);           // 先记下要发什么，再发：发完没来得及记的话下一轮会算重
    if (pending.local) io.putLocal(pending.local);
    if (pending.remote) io.putRemote(pending.remote);
    log(`[sync] ${id}：本机 ${nL} 人有变化 → 旧服务器；旧服务器 ${nR} 人有变化 → 本机`);
    return { state, did: 'sent' };
}

// ---- 命令行（新服务器上 root 跑）
function arg(name, def = '') { const i = process.argv.indexOf(name); return i >= 0 && process.argv[i + 1] ? process.argv[i + 1] : def; }
function writeAtomic(file, text, owner) {
    fs.writeFileSync(file + '.tmp', text);
    if (owner) try { fs.chownSync(file + '.tmp', owner.uid, owner.gid); } catch { /* 不是 root 就算了 */ }
    fs.renameSync(file + '.tmp', file);
}
function main() {
    const cmd = process.argv[2];
    const local = arg('--local'), stateFile = arg('--state'), remoteCmd = arg('--remote-cmd');
    if (!['init', 'cycle'].includes(cmd) || !local || !stateFile || !remoteCmd) {
        console.error('用法：node pbz-ranked-sync.mjs init|cycle --local <ranked.json> --state <state.json> --remote-cmd "<ssh …>"');
        process.exit(2);
    }
    const sh = (sub, input) => execFileSync('/bin/sh', ['-c', `${remoteCmd} ${sub}`], { input, maxBuffer: 64 << 20, timeout: 30_000 }).toString('utf8');
    const getRemote = () => JSON.parse(sh('get'));
    const st = fs.statSync(path.dirname(local));
    const owner = { uid: st.uid, gid: st.gid };
    const log = (t) => console.log(t);
    if (cmd === 'init') {
        const R = getRemote();
        writeAtomic(local, JSON.stringify(R), owner);
        writeAtomic(stateFile, JSON.stringify({ season: R.season, local: vecs(R), remote: vecs(R), pending: null }));
        log(`[sync] 起点：旧服务器的数据（${Object.keys(R.players || {}).length} 个玩家，赛季 ${R.season}）已拷到 ${local}`);
        return;
    }
    const state = JSON.parse(fs.readFileSync(stateFile, 'utf8'));
    const L = JSON.parse(fs.readFileSync(local, 'utf8'));
    const R = getRemote();
    const io = {
        log,
        saveState: (s) => writeAtomic(stateFile, JSON.stringify(s)),
        putLocal: (m) => writeAtomic(local + '.inbox.json', JSON.stringify(m), owner),
        putRemote: (m) => sh('put', JSON.stringify(m)),
    };
    const r = cycle(state, L, R, io);
    writeAtomic(stateFile, JSON.stringify(r.state));
}
if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) main();
