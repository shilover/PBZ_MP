// 玩家名字屏蔽词（12-24 用户：所有能显示别的玩家自定义名称的地方，政治敏感的地区 / 人名、侮辱性词汇换成 *；放服务器上，以后改词只更新服务器）。
// 词库 pbz-words.txt（同目录，明文，改了几秒内自动重读）；没有它就用 pbz-words.dat（只有哈希，公开仓库 / 自建服用这份）。
// 存盘的数据不改，只在发出去的时候换：改了词库，以前的名字也跟着变。模组自带一份同样的算法（mod/PBZ_MP/Scripts/base_words.lua），改这里要一起改。
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const LEET = { 0: 'o', 1: 'i', 3: 'e', 4: 'a', 5: 's', 7: 't', '@': 'a', $: 's', '!': 'i' };
const enc = new TextEncoder();
export function hash(s) {      // FNV-1a 32 位
    let h = 2166136261;
    for (const b of enc.encode(s)) h = Math.imul(h ^ b, 16777619) >>> 0;
    return h.toString(16).padStart(8, '0');
}
// 一个字 → 统一写法；'' = 分隔用的，跳过
function norm(c, leet) {
    let n = c.codePointAt(0);
    if (n >= 0xFF01 && n <= 0xFF5E) n -= 0xFEE0;
    if (n >= 65 && n <= 90) n += 32;
    if (n < 0x80) {
        const x = String.fromCharCode(n);
        if (leet && LEET[x]) return LEET[x];
        return (n >= 97 && n <= 122) || (n >= 48 && n <= 57) ? x : '';
    }
    if (n === 0xB7 || (n >= 0x2000 && n <= 0x2BFF) || (n >= 0x3000 && n <= 0x303F) || (n >= 0xFE00 && n <= 0xFE0F)) return '';
    return String.fromCodePoint(n);
}
const isLetter = (x) => x.length === 1 && x >= 'a' && x <= 'z';
// 词库文字 → { lens, set }：键 = <s 任何位置 / w 单独成词><字数>:<哈希>
export function compile(text) {
    const keys = new Set();
    for (const raw of String(text).split(/\r?\n/)) {
        const line = raw.trim();
        if (!line || line[0] === '#') continue;
        const word = line[0] === '=', cs = [...line.slice(word ? 1 : 0)].map((c) => norm(c, false)).filter(Boolean);
        if (cs.length >= 2 || (cs.length === 1 && cs[0].codePointAt(0) >= 0x3400)) keys.add((word ? 'w' : 's') + cs.length + ':' + hash(cs.join('')));
    }
    return fromKeys(keys);
}
export function fromKeys(keys) {
    const set = new Set(keys), lens = new Set();
    for (const k of set) if (k[0] === 's') lens.add(Number(k.slice(1, k.indexOf(':'))));
    return { set, lens: [...lens].sort((a, b) => a - b) };
}
export function mask(list, s) {
    const cs = [...String(s ?? '')], hit = new Array(cs.length).fill(false);
    let any = false;
    for (const leet of [false, true]) {
        const seq = [];
        cs.forEach((c, i) => { const x = norm(c, leet); if (x) seq.push([x, i]); });
        const mark = (a, b) => { for (let i = seq[a][1]; i <= seq[b][1]; i++) hit[i] = true; any = true; };
        for (const n of list.lens) for (let i = 0; i + n <= seq.length; i++) if (list.set.has(`s${n}:${hash(seq.slice(i, i + n).map((x) => x[0]).join(''))}`)) mark(i, i + n - 1);
        // 单独成词：原文里连着的一串字母；整个名字去掉分隔后就是那个词的也算（f u c k）。两个字母的不猜数字写法（5b、55）
        const word = (a, b) => { const n = b - a + 1; if (n >= (leet ? 3 : 2) && list.set.has(`w${n}:${hash(seq.slice(a, b + 1).map((x) => x[0]).join(''))}`)) mark(a, b); };
        for (let a = 0; a < seq.length;) {
            if (!isLetter(seq[a][0])) { a++; continue; }
            let b = a;
            while (b + 1 < seq.length && isLetter(seq[b + 1][0]) && seq[b + 1][1] === seq[b][1] + 1) b++;
            word(a, b);
            a = b + 1;
        }
        if (seq.length && seq.every((x) => isLetter(x[0]))) word(0, seq.length - 1);
    }
    return any ? cs.map((c, i) => (hit[i] ? '*' : c)).join('') : String(s ?? '');
}

export function createWords({ dir = HERE, log = () => {}, now = Date.now } = {}) {
    const TXT = path.join(dir, 'pbz-words.txt'), DAT = path.join(dir, 'pbz-words.dat');
    let list = fromKeys([]), stamp = '', at = -1e12, cache = new Map();
    function check(force) {
        if (!force && now() - at < 3000) return;
        at = now();
        for (const f of [TXT, DAT]) {
            let st;
            try { st = fs.statSync(f); } catch { continue; }
            const sig = `${f}|${st.mtimeMs}|${st.size}`;
            if (sig === stamp) return;
            try {
                const text = fs.readFileSync(f, 'utf8');
                const next = f === TXT ? compile(text) : fromKeys(text.split(/\s+/).filter((x) => /^[sw]\d+:[0-9a-f]{8}$/.test(x)));
                if (!next.set.size && list.set.size) { log('[words] 词库是空的（正在传？），先用原来的'); return; }
                list = next; stamp = sig; cache = new Map();
                log(`[words] 名字屏蔽词 ${list.set.size} 条（${path.basename(f)}）`);
            } catch (e) { log(`[words] 读不了 ${f}：${e.message}`); }
            return;
        }
        if (stamp !== '-') { stamp = '-'; log('[words] 没有词库，名字不屏蔽'); }
    }
    check(true);
    return {
        mask(s) {
            check();
            s = String(s ?? '');
            let r = cache.get(s);
            if (r === undefined) { if (cache.size > 5000) cache.clear(); r = mask(list, s); cache.set(s, r); }
            return r;
        },
        size: () => list.set.size,
    };
}
