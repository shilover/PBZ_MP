// challenge_plugin.c —— 约战页的联机程序插件 lobby_challenge.dll（普通 C，MSVC 编；接口见 fornet/docs/EXTENSIONS_API.md，API 2）。
// 12-28 从 C# / NativeAOT 换成 C，协议和行为不变：原来 1.2 MB 里几乎全是 .NET 运行时，被 BitDefender 一系误报。
// 只管收发：把 Lua 给的请求发给大厅服务器（PBZS|CH|…，大厅转给约战板，格式见 tools/challenge/pbz-challenge-udp.mjs）、丢包重发、拼回话。内容一概不看。
// Lua → 插件（ext 命令）：
//   req=list | mine | act  rid=<流水号> addr=<大厅> dir=<net 目录> op=<操作> args=<k=v;k=v，值已按 %XX 编好>
// 插件 → Lua（x.challenge.<键>）：<req>1..<req>N = 每张战帖一行，<req>0 = <rid>~<行数>~<第一行原样>（最后写，Lua 看它变了再读别的）
// 身份 = net\challenge_key.txt 里的 32 位随机数，第一次用时生成。它相当于自己战帖的钥匙，所以只在这里读写：不给 Lua、不进日志。
//   没回话 <rid>~0~fail，没同意 / 仅本地 <rid>~0~deny，地址解析不了 <rid>~0~addr
// 收发包只经基底的 send / recv：没同意 manifest 里那几项，一个包都发不出去。
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <bcrypt.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    int32_t version, id;
    void (__cdecl *log)(int, const char *);
    int (__cdecl *consent)(int, const char *);
    int (__cdecl *send)(int, const char *, const uint8_t *, int);
    int (__cdecl *recv)(int, char *, int, uint8_t *, int);
    void (__cdecl *reply)(int, const char *, const char *);
    const char *(__cdecl *name)(int);
    int (__cdecl *resolve)(int, const char *, char *, int);
} Ctx;

#define EXPORT __declspec(dllexport)
enum { TRIES = 5, MAX_ROWS = 12, GAP_MS = 600, MAX_PARTS = 32, MAX_TOKENS = 16, MAX_CMD = 65536 };

// 每种请求同时只有一个，新的顶掉旧的
typedef struct {
    int open, n, all;
    uint64_t at;
    char addr[64], seq[9], me[33];
    char *rid, *op, *args;
    char *parts[MAX_PARTS];
} Req;

static const char *const TAGS[3] = { "list", "mine", "act" };
static Ctx C;
static SRWLOCK gate = SRWLOCK_INIT;
static Req reqs[3];
static int rows[3];
static struct { char addr[64]; char *tok; } tokens[MAX_TOKENS];   // 大厅 ip:port → 令牌
static int tokenNext;
static char me[33];
static char *meDir;

// ---------------------------------------------------------------- 小工具
static void logf_(const char *fmt, ...)
{
    char b[512]; va_list a;
    va_start(a, fmt); _vsnprintf_s(b, sizeof b, _TRUNCATE, fmt, a); va_end(a);
    C.log(C.id, b);
}
static char *dupn(const char *s, size_t n)
{
    char *p = (char *)malloc(n + 1);
    if (p) { memcpy(p, s, n); p[n] = 0; }
    return p;
}
static int randHex(char *out, int bytes)          // out 要 bytes * 2 + 1 字节
{
    static const char H[] = "0123456789abcdef";
    uint8_t b[16]; int i;
    if (bytes > (int)sizeof b || BCryptGenRandom(NULL, b, (ULONG)bytes, BCRYPT_USE_SYSTEM_PREFERRED_RNG) != 0) return 0;
    for (i = 0; i < bytes; i++) { out[i * 2] = H[b[i] >> 4]; out[i * 2 + 1] = H[b[i] & 15]; }
    out[bytes * 2] = 0;
    return 1;
}
static void closeReq(Req *r)
{
    int i;
    free(r->rid); free(r->op); free(r->args);
    for (i = 0; i < MAX_PARTS; i++) free(r->parts[i]);
    memset(r, 0, sizeof *r);
}

// ---------------------------------------------------------------- 回话
// 收尾并关掉请求；body 会被改写
static void finish(int t, char *body)
{
    Req *r = &reqs[t];
    char key[16], *next = strchr(body, '\n'), *head;
    int n = 0, i, was = rows[t];
    size_t cap;
    if (next) *next++ = 0;
    while (next && n < MAX_ROWS) {
        char *l = next;
        next = strchr(l, '\n');
        if (next) *next++ = 0;
        n++;
        snprintf(key, sizeof key, "%s%d", TAGS[t], n);
        C.reply(C.id, key, l);
    }
    for (i = n + 1; i <= was; i++) { snprintf(key, sizeof key, "%s%d", TAGS[t], i); C.reply(C.id, key, ""); }
    rows[t] = n;
    cap = strlen(r->rid) + strlen(body) + 32;
    head = (char *)malloc(cap);
    if (head) {
        snprintf(head, cap, "%s~%d~%s", r->rid, n, body);
        snprintf(key, sizeof key, "%s0", TAGS[t]);
        C.reply(C.id, key, head);
        free(head);
    }
    closeReq(r);
}
static void fail(int t, const char *why)
{
    char b[8];
    strcpy_s(b, sizeof b, why);
    finish(t, b);
}

// ---------------------------------------------------------------- 身份
static int okKey(const char *s, size_t n) { size_t i; if (n != 32) return 0; for (i = 0; i < n; i++) if (!strchr("0123456789abcdef", s[i])) return 0; return 1; }
static wchar_t *keyPath(const char *dir)
{
    static const wchar_t F[] = L"challenge_key.txt";
    int n = MultiByteToWideChar(CP_UTF8, 0, dir, -1, NULL, 0);
    wchar_t *rel, *full; DWORD m;
    if (n <= 1) return NULL;
    rel = (wchar_t *)malloc((n + 1 + _countof(F)) * sizeof(wchar_t));
    if (!rel) return NULL;
    MultiByteToWideChar(CP_UTF8, 0, dir, -1, rel, n);
    if (rel[n - 2] != L'\\' && rel[n - 2] != L'/') { rel[n - 1] = L'\\'; rel[n] = 0; }
    wcscat_s(rel, n + 1 + _countof(F), F);
    m = GetFullPathNameW(rel, 0, NULL, NULL);
    if (m < MAX_PATH || rel[0] == L'\\') return rel;
    full = (wchar_t *)malloc((m + 5) * sizeof(wchar_t));       // 路径太长：加 \\?\ 前缀
    if (!full) return rel;
    wcscpy_s(full, m + 5, L"\\\\?\\");
    GetFullPathNameW(rel, m, full + 4, NULL);
    free(rel);
    return full;
}
static void readKey(const wchar_t *path)
{
    char b[4096], *l = b; DWORD n = 0, e; BOOL ok;
    HANDLE h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) {
        e = GetLastError();
        if (e != ERROR_FILE_NOT_FOUND && e != ERROR_PATH_NOT_FOUND) logf_("约战身份读取失败：错误 %lu", e);
        return;
    }
    ok = ReadFile(h, b, sizeof b - 1, &n, NULL);
    e = GetLastError();
    CloseHandle(h);
    if (!ok) { logf_("约战身份读取失败：错误 %lu", e); return; }
    b[n] = 0;
    if (n >= 3 && !memcmp(b, "\xEF\xBB\xBF", 3)) l += 3;
    while (*l) {
        size_t len = strcspn(l, "\r\n");
        if (len > 4 && !memcmp(l, "key=", 4)) {
            const char *s = l + 4; size_t k = len - 4;
            while (k && (*s == ' ' || *s == '\t')) { s++; k--; }
            while (k && (s[k - 1] == ' ' || s[k - 1] == '\t')) k--;
            if (okKey(s, k)) { memcpy(me, s, 32); me[32] = 0; }
        }
        l += len;
        while (*l == '\r' || *l == '\n') l++;
    }
}
static void writeKey(const wchar_t *path)
{
    char b[48]; DWORD w = 0, e = 0; int n = snprintf(b, sizeof b, "key=%s\n", me);
    HANDLE h = CreateFileW(path, GENERIC_WRITE, FILE_SHARE_READ, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) e = GetLastError();
    else {
        if (!WriteFile(h, b, (DWORD)n, &w, NULL) || w != (DWORD)n) { e = GetLastError(); if (!e) e = ERROR_WRITE_FAULT; }
        CloseHandle(h);
    }
    if (e) logf_("约战身份保存失败，重开游戏后将无法管理现有战帖：错误 %lu", e);
}
static int loadMe(const char *dir)
{
    wchar_t *path;
    if (me[0] && meDir && !strcmp(meDir, dir)) return 1;
    me[0] = 0;
    free(meDir); meDir = dupn(dir, strlen(dir));
    path = keyPath(dir);
    if (path) readKey(path);
    if (!me[0]) {
        if (!randHex(me, 16)) { me[0] = 0; free(path); return 0; }
        if (path) writeKey(path);
    }
    free(path);
    return 1;
}

// ---------------------------------------------------------------- 收发
static const char *tokenOf(const char *addr)
{
    int i;
    for (i = 0; i < MAX_TOKENS; i++) if (tokens[i].tok && !strcmp(tokens[i].addr, addr)) return tokens[i].tok;
    return "-";
}
static void setToken(const char *addr, const char *tok)
{
    char *t = dupn(tok, strlen(tok)); int i;
    if (!t) return;
    for (i = 0; i < MAX_TOKENS; i++) if (tokens[i].tok && !strcmp(tokens[i].addr, addr)) break;
    if (i == MAX_TOKENS) { i = tokenNext; tokenNext = (tokenNext + 1) % MAX_TOKENS; }
    free(tokens[i].tok);
    strcpy_s(tokens[i].addr, sizeof tokens[i].addr, addr);
    tokens[i].tok = t;
}
static void fire(int t)
{
    Req *r = &reqs[t];
    const char *tok = tokenOf(r->addr);
    size_t cap = strlen(tok) + strlen(r->op) + strlen(r->args) + 80;
    char *m = (char *)malloc(cap);
    int n, rc;
    r->n++; r->at = GetTickCount64();
    if (!m) return;
    n = snprintf(m, cap, "PBZS|CH|%s|%s|%s|%s|%s", tok, r->seq, r->me, r->op, r->args);
    rc = C.send(C.id, r->addr, (const uint8_t *)m, n);
    free(m);
    if (rc == -2) fail(t, "deny");
}
static void resend(void)
{
    uint64_t now = GetTickCount64(); int t;
    for (t = 0; t < 3; t++) {
        if (!reqs[t].open || now - reqs[t].at < GAP_MS) continue;
        if (reqs[t].n >= TRIES) fail(t, "fail"); else fire(t);
    }
}
static int num(const char *s)                     // 只认纯数字，别的 = -1
{
    size_t n = strspn(s, "0123456789");
    return n && n < 9 && !s[n] ? atoi(s) : -1;
}
static void part(int t, char **f)
{
    Req *r = &reqs[t];
    int i = num(f[3]), all = num(f[4]), k; size_t len = 0; char *body, *p;
    if (all < 1 || all > MAX_PARTS || i < 1 || i > all) return;
    if (r->all != all) { for (k = 0; k < MAX_PARTS; k++) { free(r->parts[k]); r->parts[k] = NULL; } r->all = all; }
    p = dupn(f[5], strlen(f[5]));
    if (!p) return;
    free(r->parts[i - 1]); r->parts[i - 1] = p;
    for (k = 0; k < all; k++) { if (!r->parts[k]) return; len += strlen(r->parts[k]); }
    body = (char *)malloc(len + 1);
    if (!body) return;
    for (p = body, k = 0; k < all; k++) { size_t n = strlen(r->parts[k]); memcpy(p, r->parts[k], n); p += n; }
    *p = 0;
    finish(t, body);
    free(body);
}
static void pump(void)
{
    static char buf[2049];
    char from[65], *f[6]; int k, n, t, m;
    for (k = 0; k < 64; k++) {
        memset(from, 0, sizeof from);
        n = C.recv(C.id, from, 64, (uint8_t *)buf, 2048);
        if (n <= 0) return;
        buf[n < 2048 ? n : 2048] = 0;
        for (f[0] = buf, m = 1; m < 6; m++) { char *p = strchr(f[m - 1], '|'); if (!p) break; *p = 0; f[m] = p + 1; }
        if (m < 4 || strcmp(f[0], "PBZS")) continue;
        for (t = 0; t < 3; t++) if (reqs[t].open && !strcmp(reqs[t].seq, f[2]) && !strcmp(reqs[t].addr, from)) break;
        if (t == 3) continue;
        if (!strcmp(f[1], "CHT")) { setToken(reqs[t].addr, f[3]); fire(t); }
        else if (!strcmp(f[1], "CHR") && m == 6) part(t, f);
    }
}

// ---------------------------------------------------------------- 请求
static const char *get(char **k, char **v, int n, const char *key)       // 同名的后一个算数
{
    while (n-- > 0) if (!strcmp(k[n], key)) return v[n];
    return "";
}
static void handle(char *s)
{
    char *k[32], *v[32]; int n = 0, t, len; Req r;
    const char *tag, *x;
    while (s && n < 32) {
        char *e = strchr(s, '\n'), *q;
        if (e) *e++ = 0;
        q = strchr(s, '=');
        if (q && q > s) { *q = 0; k[n] = s; v[n++] = q + 1; }
        s = e;
    }
    tag = get(k, v, n, "req");
    for (t = 0; t < 3; t++) if (!strcmp(tag, TAGS[t])) break;
    if (t == 3) return;
    memset(&r, 0, sizeof r);
    if (!randHex(r.seq, 4) || !loadMe(get(k, v, n, "dir"))) { logf_("约战 cmd 出错：取不到随机数"); return; }
    memcpy(r.me, me, sizeof r.me);
    x = get(k, v, n, "rid"); r.rid = dupn(x, strlen(x));
    x = get(k, v, n, "op"); r.op = dupn(x, strlen(x));
    x = get(k, v, n, "args"); r.args = dupn(x, strlen(x));
    if (!r.rid || !r.op || !r.args) { closeReq(&r); return; }
    len = C.resolve(C.id, get(k, v, n, "addr"), r.addr, sizeof r.addr);
    r.addr[sizeof r.addr - 1] = 0;
    if (len <= 0) { closeReq(&reqs[t]); reqs[t] = r; fail(t, "addr"); return; }
    if (len < (int)sizeof r.addr) r.addr[len] = 0;
    pump();                              // 上一次留下的迟到回话先清掉
    closeReq(&reqs[t]);
    r.open = 1;
    reqs[t] = r;
    fire(t);
}

// ---------------------------------------------------------------- 导出
EXPORT int __cdecl pbzx_init(const Ctx *c)
{
    if (!c || c->version < 2) return 1;
    C = *c;
    return 0;
}
EXPORT void __cdecl pbzx_cmd(const char *kv)
{
    char *s = kv ? dupn(kv, strnlen(kv, MAX_CMD)) : NULL;
    if (!s) return;
    AcquireSRWLockExclusive(&gate);
    handle(s);
    ReleaseSRWLockExclusive(&gate);
    free(s);
}
EXPORT void __cdecl pbzx_tick(void)
{
    AcquireSRWLockExclusive(&gate);
    if (reqs[0].open || reqs[1].open || reqs[2].open) { pump(); resend(); }
    ReleaseSRWLockExclusive(&gate);
}
EXPORT void __cdecl pbzx_shutdown(void) { }
