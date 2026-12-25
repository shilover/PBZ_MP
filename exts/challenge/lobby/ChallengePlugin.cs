// ChallengePlugin.cs —— 约战页的联机程序插件 lobby_challenge.dll（NativeAOT；接口见 fornet/docs/EXTENSIONS_API.md，API 2）。
// 只管收发：把 Lua 给的请求发给大厅服务器（PBZS|CH|…，大厅转给约战板，格式见 tools/challenge/pbz-challenge-udp.mjs）、丢包重发、拼回话。内容一概不看。
// Lua → 插件（ext 命令）：
//   req=list | mine | act  rid=<流水号> addr=<大厅> dir=<net 目录> op=<操作> args=<k=v;k=v，值已按 %XX 编好>
// 插件 → Lua（x.challenge.<键>）：<req>1..<req>N = 每张战帖一行，<req>0 = <rid>~<行数>~<第一行原样>（最后写，Lua 看它变了再读别的）
// 身份 = net\challenge_key.txt 里的 32 位随机数，第一次用时生成。它相当于自己战帖的钥匙，所以只在这里读写：不给 Lua、不进日志。
//   没回话 <rid>~0~fail，没同意 / 仅本地 <rid>~0~deny，地址解析不了 <rid>~0~addr
// 收发包只经基底的 send / recv：没同意 manifest 里那几项，一个包都发不出去。
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

namespace ForNet
{
    unsafe static class ChallengePlugin
    {
        [StructLayout(LayoutKind.Sequential)]
        public struct Ctx
        {
            public int version, id;
            public IntPtr log, consent, send, recv, reply, name;
            public IntPtr resolve;
        }
        const string Head = "PBZS|CH";
        const int Tries = 5, MaxRows = 12;
        const long Gap = 600;                 // 毫秒：没回话隔多久再发
        static readonly Encoding Utf8 = new UTF8Encoding(false);
        static readonly object gate = new object();
        static Ctx C;

        class Req { public string Tag, Rid, Seq, Addr, Me, Op, Args; public int N; public long At; public string[] Parts; }
        static readonly Dictionary<string, Req> open = new Dictionary<string, Req>();       // 每种请求同时只有一个，新的顶掉旧的
        static readonly Dictionary<string, string> tokens = new Dictionary<string, string>();   // 大厅 ip:port → 令牌
        static readonly Dictionary<string, int> rows = new Dictionary<string, int>();

        // ---------------------------------------------------------------- 基底的回调
        static byte[] Z(string s) { var b = Utf8.GetBytes(s ?? ""); Array.Resize(ref b, b.Length + 1); return b; }
        static void Log(string s) { var b = Z(s); fixed (byte* p = b) ((delegate* unmanaged[Cdecl]<int, byte*, void>)C.log)(C.id, p); }
        static void Reply(string k, string v)
        {
            var kb = Z(k); var vb = Z(v);
            fixed (byte* pk = kb) fixed (byte* pv = vb) ((delegate* unmanaged[Cdecl]<int, byte*, byte*, void>)C.reply)(C.id, pk, pv);
        }
        static int Send(string addr, string text)
        {
            var ab = Z(addr); var d = Utf8.GetBytes(text);
            fixed (byte* pa = ab) fixed (byte* pd = d) return ((delegate* unmanaged[Cdecl]<int, byte*, byte*, int, int>)C.send)(C.id, pa, pd, d.Length);
        }
        static string Resolve(string addr)
        {
            var ab = Z(addr); var ob = new byte[64];
            fixed (byte* pa = ab) fixed (byte* po = ob)
            {
                int n = ((delegate* unmanaged[Cdecl]<int, byte*, byte*, int, int>)C.resolve)(C.id, pa, po, ob.Length);
                return n > 0 ? Utf8.GetString(ob, 0, Math.Min(n, ob.Length)) : null;
            }
        }
        static int Recv(byte[] buf, out string from)
        {
            var ab = new byte[64]; int n;
            fixed (byte* pa = ab) fixed (byte* pb = buf) n = ((delegate* unmanaged[Cdecl]<int, byte*, int, byte*, int, int>)C.recv)(C.id, pa, ab.Length, pb, buf.Length);
            int m = 0; while (m < ab.Length && ab[m] != 0) m++;
            from = Utf8.GetString(ab, 0, m);
            return n;
        }

        // ---------------------------------------------------------------- 导出
        [UnmanagedCallersOnly(EntryPoint = "pbzx_init", CallConvs = new[] { typeof(CallConvCdecl) })]
        static int Init(Ctx* c)
        {
            if (c == null || c->version < 2) return 1;
            C = *c;
            return 0;
        }
        [UnmanagedCallersOnly(EntryPoint = "pbzx_cmd", CallConvs = new[] { typeof(CallConvCdecl) })]
        static void Cmd(byte* kv)
        {
            try
            {
                int n = 0; while (n < 65536 && kv[n] != 0) n++;
                var d = new Dictionary<string, string>();
                foreach (var l in Utf8.GetString(kv, n).Split('\n')) { int i = l.IndexOf('='); if (i > 0) d[l.Substring(0, i)] = l.Substring(i + 1); }
                lock (gate) Handle(d);
            }
            catch (Exception ex) { Log("约战 cmd 出错：" + ex.Message); }
        }
        [UnmanagedCallersOnly(EntryPoint = "pbzx_tick", CallConvs = new[] { typeof(CallConvCdecl) })]
        static void Tick()
        {
            try { lock (gate) { if (open.Count > 0) { Pump(); Resend(); } } }
            catch (Exception ex) { Log("约战 tick 出错：" + ex.Message); }
        }
        [UnmanagedCallersOnly(EntryPoint = "pbzx_shutdown", CallConvs = new[] { typeof(CallConvCdecl) })]
        static void Shutdown() { }

        // ---------------------------------------------------------------- 请求
        static string G(Dictionary<string, string> d, string k) { string v; return d.TryGetValue(k, out v) ? v : ""; }
        static string Hex(int bytes) { return Convert.ToHexString(RandomNumberGenerator.GetBytes(bytes)).ToLowerInvariant(); }
        static void Handle(Dictionary<string, string> d)
        {
            var tag = G(d, "req");
            if (tag != "list" && tag != "mine" && tag != "act") return;
            var r = new Req { Tag = tag, Rid = G(d, "rid"), Seq = Hex(4), Me = Me(G(d, "dir")), Op = G(d, "op"), Args = G(d, "args") };
            r.Addr = Resolve(G(d, "addr"));
            if (r.Addr == null) { open.Remove(tag); Finish(r, "addr"); return; }
            Pump();                              // 上一次留下的迟到回话先清掉
            open[tag] = r;
            Fire(r);
        }
        static string me, meDir;
        static string Me(string dir)
        {
            if (me != null && meDir == dir) return me;
            meDir = dir; me = null;
            var path = dir.Length > 0 ? Path.Combine(dir, "challenge_key.txt") : null;
            try
            {
                if (path != null && File.Exists(path))
                    foreach (var l in File.ReadAllLines(path)) if (l.StartsWith("key=") && Ok(l.Substring(4).Trim())) me = l.Substring(4).Trim();
            }
            catch (Exception ex) { Log("约战身份读取失败：" + ex.Message); }
            if (me != null) return me;
            me = Hex(16);
            try { if (path != null) File.WriteAllText(path, "key=" + me + "\n"); }
            catch (Exception ex) { Log("约战身份保存失败，重开游戏后将无法管理现有战帖：" + ex.Message); }
            return me;
        }
        static bool Ok(string s)
        {
            if (s.Length != 32) return false;
            foreach (var c in s) if ("0123456789abcdef".IndexOf(c) < 0) return false;
            return true;
        }
        static void Fire(Req r)
        {
            string tok; if (!tokens.TryGetValue(r.Addr, out tok)) tok = "-";
            r.N++; r.At = Environment.TickCount64;
            int rc = Send(r.Addr, string.Join("|", Head, tok, r.Seq, r.Me, r.Op, r.Args));
            if (rc == -2) { open.Remove(r.Tag); Finish(r, "deny"); }
        }
        static void Resend()
        {
            var now = Environment.TickCount64;
            foreach (var r in new List<Req>(open.Values))
            {
                if (now - r.At < Gap) continue;
                if (r.N >= Tries) { open.Remove(r.Tag); Finish(r, "fail"); } else Fire(r);
            }
        }
        static void Pump()
        {
            var buf = new byte[2048]; string from; int n;
            for (int k = 0; k < 64 && (n = Recv(buf, out from)) > 0; k++)
            {
                var f = Utf8.GetString(buf, 0, n).Split(new[] { '|' }, 6);
                if (f.Length < 4 || f[0] != "PBZS") continue;
                Req r = null;
                foreach (var x in open.Values) if (x.Seq == f[2] && x.Addr == from) r = x;
                if (r == null) continue;
                if (f[1] == "CHT") { tokens[r.Addr] = f[3]; Fire(r); }
                else if (f[1] == "CHR" && f.Length == 6) Part(r, f);
            }
        }
        static void Part(Req r, string[] f)
        {
            int i, all;
            if (!int.TryParse(f[3], NumberStyles.None, CultureInfo.InvariantCulture, out i) || !int.TryParse(f[4], NumberStyles.None, CultureInfo.InvariantCulture, out all)) return;
            if (all < 1 || all > 32 || i < 1 || i > all) return;
            if (r.Parts == null || r.Parts.Length != all) r.Parts = new string[all];
            r.Parts[i - 1] = f[5];
            foreach (var p in r.Parts) if (p == null) return;
            open.Remove(r.Tag);
            Finish(r, string.Concat(r.Parts));
        }
        static void Finish(Req r, string body)
        {
            var l = body.Split('\n');
            int n = Math.Min(l.Length - 1, MaxRows), was;
            for (int i = 1; i <= n; i++) Reply(r.Tag + i, l[i]);
            rows.TryGetValue(r.Tag, out was);
            for (int i = n + 1; i <= was; i++) Reply(r.Tag + i, "");
            rows[r.Tag] = n;
            Reply(r.Tag + "0", r.Rid + "~" + n + "~" + l[0]);
        }
    }
}
