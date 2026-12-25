// RankedPlugin.cs —— 排位（武林盟主）的联机程序插件入口（F4c-3，docs/EXTENSIONS.md §4.3；接口 docs/EXTENSIONS_API.md API 2）。
// 和 Ranked.cs 一起编成 NativeAOT 原生库 lobby_ranked.dll（build_ranked.bat），放在 PBZ_MP\ext\ranked\，由基底的 Ext.cs 用 LoadLibrary 装入。
// 导出（都是 cdecl）：pbzx_init(const PbzxCtx*) / pbzx_cmd(const char* kv) / pbzx_tick() / pbzx_shutdown()
// 基底 → 插件（pbzx_cmd 的 k=v 文本，一行一对）：
//   poll=1 dir= addr= nick= active=0|1 lang=zh|en ver= ses=0|1 sno= role= mode= conn=0|1 room=0|1 sid= lmt= pmt= prk= lquit= pquit= lrkd= lrfp=
//        每轮一次（基底 Tick）：Poll + Track + 回 _rk* 字段
//   req=top page=N / req=stats kind=w|e|m page=N / req=export / req=import key= / req=who pid=
//   req=chal sc= b= e= m= sec= lv=（12-11 里武林挑战战绩）/ req=ctop page=N（挑战排行榜；回话键 ctop / ctn / ct1..ct10 / cseq，进 lobby.txt 的 x.ranked.*）
//   req=rtop page=N（12-24 武林盟主排行榜 + 我的积分，任何联机方式；回话键 rtop / rme / rvoid / rold / rtn / rt1..rt10，用 ~ 分隔）
//   req=duel ev=start mid= opp= / score mid= me= op= / res mid= res= / end mid= win= why= me= op= res=（12-24 新版对决房的排位，模组在事件发生时报，见 Duel.cs）
//        回话键 duel（<局号>:<live|done|nosession>）、who_<pid>（分数~名次~称号）
//   req=vlist page= sort= / vget lid= / vput rev=（内容在 net\tower_up.txt）/ vdel / vrec lid= rev= sc= sec= mate= maten=（12-23 登楼自定义关卡，Levels.cs）
//   stat=start | stop | local wc= wcs= ev= | peer res=          （§110.11 本机 / 对方包的统计，发包 / 收包线程直接推）
// 插件 → 基底（ctx.reply，私有键以 _ 开头、不进 lobby.txt）：_ver、_sup、_rk*（见 RankClient.Publish）、_key（export）、_imp（import：ok / err:<原因>）、
//   _who_<pid>（对方称号）、_log / _logn（给面板的最后一行日志 + 序号）
// 收发包只经 ctx.send / recv：基底查该包 manifest 登记的同意键（@ranked = 基底的"武林盟主"同意）和"仅本地模式"，没同意一个包都发不出去。
using System;
using System.Collections.Generic;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;

namespace ForNet
{
    // ---- 基底里同名工具的最小替身（Ranked.cs 原样用它们；基底的实现在 Program.cs / ServerLobby.cs / Reliable.cs）
    static class Kv { public static readonly Encoding Utf8 = new UTF8Encoding(false); }
    static class L { public static volatile bool En; public static string T(string zh, string en) { return En ? en : zh; } }
    static class Proto { public static string App = "?"; }     // 基底每轮 poll 的 ver= 给（§188 RHELLO 带版本）
    static class Link { public static double UnixNow() { return (DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds; } }
    static class LobbyServer
    {
        public static string Clean(string s) { return (s ?? "").Replace("|", " ").Replace("\t", " ").Replace("\r", " ").Replace("\n", " "); }
        // 提示里显示的服务器：填的是域名就"域名（ip:port）"，填的是 IP 就只显示解析出的 ip:port（同基底 LobbyServer.Show）
        public static string Show(string text, string ep)
        {
            text = (text ?? "").Trim();
            if (ep == null) return text;
            int c = text.LastIndexOf(':');
            var host = c > 0 ? text.Substring(0, c) : text;
            if (text.Length == 0 || LooksLikeIp(host)) return ep;
            return text + "（" + ep + "）";
        }
        static bool LooksLikeIp(string s)
        {
            var p = s.Split('.');
            if (p.Length != 4) return false;
            int n;
            foreach (var x in p) if (!int.TryParse(x, out n) || n < 0 || n > 255) return false;
            return true;
        }
    }

    // ---- 基底给的回调（PbzxCtx）
    unsafe static class Host
    {
        [StructLayout(LayoutKind.Sequential)]
        public struct Ctx
        {
            public int version, id;
            public IntPtr log, consent, send, recv, reply, name;
            public IntPtr resolve;      // API 2
        }
        public static Ctx C;

        static byte[] Z(string s) { var b = Kv.Utf8.GetBytes(s ?? ""); Array.Resize(ref b, b.Length + 1); return b; }
        static string FromZ(byte* p, int max)
        {
            if (p == null) return "";
            int n = 0; while (n < max && p[n] != 0) n++;
            return Kv.Utf8.GetString(p, n);
        }

        public static void Log(string s)
        {
            if (C.log == IntPtr.Zero) return;
            var b = Z(s);
            fixed (byte* p = b) ((delegate* unmanaged[Cdecl]<int, byte*, void>)C.log)(C.id, p);
        }
        public static void Reply(string k, string v)
        {
            if (C.reply == IntPtr.Zero) return;
            var kb = Z(k); var vb = Z(v);
            fixed (byte* pk = kb) fixed (byte* pv = vb) ((delegate* unmanaged[Cdecl]<int, byte*, byte*, void>)C.reply)(C.id, pk, pv);
        }
        public static int Send(string addr, byte[] data)
        {
            if (C.send == IntPtr.Zero) return -1;
            var ab = Z(addr);
            fixed (byte* pa = ab) fixed (byte* pd = data) return ((delegate* unmanaged[Cdecl]<int, byte*, byte*, int, int>)C.send)(C.id, pa, pd, data.Length);
        }
        // 收一包：返回长度（0 = 没有），from = "ip:port"
        public static int Recv(out string from, byte[] buf)
        {
            from = "";
            if (C.recv == IntPtr.Zero) return 0;
            var ab = new byte[64];
            int n;
            fixed (byte* pa = ab) fixed (byte* pb = buf)
            {
                n = ((delegate* unmanaged[Cdecl]<int, byte*, int, byte*, int, int>)C.recv)(C.id, pa, ab.Length, pb, buf.Length);
                if (n > 0) from = FromZ(pa, ab.Length);
            }
            return n;
        }
        // "域名或IP[:端口]" → "ip:port"；认不出返回 null
        public static string Resolve(string addr)
        {
            if (C.resolve == IntPtr.Zero) return null;
            var ab = Z(addr); var ob = new byte[64];
            int n;
            fixed (byte* pa = ab) fixed (byte* po = ob) n = ((delegate* unmanaged[Cdecl]<int, byte*, byte*, int, int>)C.resolve)(C.id, pa, po, ob.Length);
            if (n <= 0) return null;
            return Kv.Utf8.GetString(ob, 0, Math.Min(n, ob.Length));
        }
    }

    unsafe static class RankedPlugin
    {
        const string Version = "0.35.0";
        static RankClient rk;
        static int logN;
        static readonly object gate = new object();     // stat= 从发包 / 收包线程来，poll 从界面线程来；RankClient 自己不锁

        [UnmanagedCallersOnly(EntryPoint = "pbzx_init", CallConvs = new[] { typeof(CallConvCdecl) })]
        static int Init(Host.Ctx* c)
        {
            try
            {
                if (c == null || c->version < 2) return 1;      // 要 API 2（resolve）
                Host.C = *c;
                Host.Log("ranked 插件 init（v" + Version + "，API " + c->version + "）");
                Host.Reply("_ver", Version);
                return 0;
            }
            catch (Exception) { return 2; }
        }

        [UnmanagedCallersOnly(EntryPoint = "pbzx_cmd", CallConvs = new[] { typeof(CallConvCdecl) })]
        static void Cmd(byte* kv)
        {
            try { Handle(Parse(kv)); }
            catch (Exception ex) { Host.Log("ranked pbzx_cmd 出错：" + ex.GetType().Name + " " + ex.Message); }
        }

        [UnmanagedCallersOnly(EntryPoint = "pbzx_tick", CallConvs = new[] { typeof(CallConvCdecl) })]
        static void Tick() { }       // Poll 由基底的 poll= 命令驱动（它带着会话快照），tick 里没事

        [UnmanagedCallersOnly(EntryPoint = "pbzx_shutdown", CallConvs = new[] { typeof(CallConvCdecl) })]
        static void Shutdown() { }

        static Dictionary<string, string> Parse(byte* kv)
        {
            var d = new Dictionary<string, string>();
            if (kv == null) return d;
            int n = 0; while (n < 1 << 20 && kv[n] != 0) n++;
            var text = Kv.Utf8.GetString(kv, n);
            foreach (var line in text.Split('\n'))
            {
                int i = line.IndexOf('=');
                if (i > 0) d[line.Substring(0, i)] = line.Substring(i + 1).TrimEnd('\r');
            }
            return d;
        }
        static string G(Dictionary<string, string> d, string k) { string v; return d.TryGetValue(k, out v) ? v : ""; }

        static void LogLine(string m)
        {
            Host.Log(m);
            Host.Reply("_logn", (++logN).ToString());
            Host.Reply("_log", m);
        }

        static void Handle(Dictionary<string, string> d)
        {
            lock (gate)
            {
                string v;
                if (d.TryGetValue("poll", out v))
                {
                    L.En = G(d, "lang") == "en";
                    var ver = G(d, "ver"); if (ver.Length > 0) Proto.App = ver;
                    if (rk == null)
                    {
                        var dir = G(d, "dir");
                        if (dir.Length == 0) return;
                        rk = new RankClient(dir) { Log = LogLine };
                    }
                    var s = new RankSnap
                    {
                        Has = G(d, "ses") == "1", IsRoom = G(d, "room") == "1", Connected = G(d, "conn") == "1",
                        Role = G(d, "role"), Mode = G(d, "mode"), Sid = G(d, "sid"),
                        LocalMt = G(d, "lmt"), PeerMt = G(d, "pmt"), PeerRk = G(d, "prk"), PeerQuit = G(d, "pquit"), LocalQuit = G(d, "lquit"),
                        LocalRkd = G(d, "lrkd"), LocalRfp = G(d, "lrfp"), RoomId = G(d, "rid"), MpRank = G(d, "mprk") == "1",
                    };
                    int sno; int.TryParse(G(d, "sno"), out sno); s.Serial = sno;
                    if (s.Sid == "") s.Sid = null;
                    rk.Poll(G(d, "addr"), G(d, "nick"), G(d, "active") == "1", s);
                    rk.Publish();
                    return;
                }
                if (d.TryGetValue("stat", out v))
                {
                    if (rk == null) return;
                    switch (v)
                    {
                        case "start": rk.Stats.Start(); break;
                        case "stop": rk.Stats.Stop(); break;
                        case "local": rk.Stats.Local(G(d, "wc"), G(d, "wcs"), G(d, "ev")); break;
                        case "peer": rk.Stats.Peer(G(d, "res")); break;
                    }
                    return;
                }
                if (d.TryGetValue("req", out v))
                {
                    if (rk == null) { Host.Reply("_imp", "err:" + L.T("排位还没初始化", "ranked not initialised")); return; }
                    int pg, bd;
                    switch (v)
                    {
                        case "top": rk.RequestTop(int.TryParse(G(d, "page"), out pg) ? pg : 1); break;
                        case "rtop": rk.RequestRankBoard(int.TryParse(G(d, "page"), out pg) ? pg : 1); break;      // 12-24
                        case "duel": rk.DuelEvent(G(d, "ev"), G(d, "mid"), G(d, "opp"), G(d, "me"), G(d, "op"), G(d, "win"), G(d, "why"), G(d, "res")); break;      // 12-24 新版对决房，Duel.cs
                        case "stats": rk.RequestStats(G(d, "kind"), int.TryParse(G(d, "page"), out pg) ? pg : 1); break;
                        case "export": Host.Reply("_key", rk.ExportKey()); break;
                        case "import":
                            {
                                string why;
                                Host.Reply("_imp", rk.ImportKey(G(d, "key"), out why) ? "ok" : "err:" + why);
                                rk.Publish();
                            }
                            break;
                        case "chal": rk.SubmitChallenge(G(d, "sc"), G(d, "b"), G(d, "e"), G(d, "m"), G(d, "sec"), G(d, "lv"), G(d, "k"), G(d, "mate"), G(d, "maten"), G(d, "rid"), G(d, "bind")); break;      // 12-11 里武林挑战
                        case "ctop": rk.RequestChalTop(int.TryParse(G(d, "page"), out pg) ? pg : 1, int.TryParse(G(d, "board"), out bd) ? bd : 1); break;
                        // 12-23 登楼自定义关卡（Levels.cs）
                        case "vlist": rk.LevelList(int.TryParse(G(d, "page"), out pg) ? pg : 1, G(d, "sort")); break;
                        case "vget": rk.LevelGet(G(d, "lid")); break;
                        case "vput": rk.LevelPut(G(d, "rev")); break;
                        case "vdel": rk.LevelDel(); break;
                        case "vrec": rk.LevelRec(G(d, "lid"), G(d, "rev"), G(d, "sc"), G(d, "sec"), G(d, "mate"), G(d, "maten")); break;
                        case "who": { var pid = G(d, "pid"); if (G(d, "fresh") == "1") rk.Forget(pid); var t = rk.TitleOf(pid); if (t.Length > 0) Host.Reply("_who_" + pid, t); } break;
                    }
                }
            }
        }
    }
}
