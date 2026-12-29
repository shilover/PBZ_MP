// §110 武林盟主（排位）的联机程序一侧：本机密钥、和大厅服务器的排位往来（登记 / 我的分数 / 规则 / 排行榜 / 对方称号），
// 以及看主机状态包里的 mt= 判断开局 / 打完 / 弃权 / 掉线并上报。协议见服务端 pbz-ranked.mjs 文件头和 HANDOVER §110.1。
// 模组不用管上报：开局 / 结束都从状态包里看出来（§110.2）。
// F4c-3（docs/EXTENSIONS.md §4.3）：这个文件不再编进基底，而是和 RankedPlugin.cs 一起编成扩展包的插件 lobby_ranked.dll（NativeAOT）。
//   基底每轮把会话快照（RankSnap）经 pbzx_cmd 推过来，这里只认快照、不认 Session；收发包经基底的 Host.Send / Recv（查同意、查仅本地模式）；
//   给面板的 rk* 字段经 Host.Reply 以私有键（_rk*）回给基底，基底的 PluginRanked.WriteLobby 再写成和以前一样的 lobby.txt 行。
using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Text;

namespace ForNet
{
    // 基底每轮推过来的会话快照（Session + IRoomLink 里排位要看的那几项）。Has = 现在有联机；IsRoom = 传输是房间连接（服务器大厅 / 对局走 Steam）
    struct RankSnap
    {
        public bool Has, IsRoom, Connected;
        public int Serial;              // 会话序号：同一个联机对象序号不变（对应以前的 ReferenceEquals(s, cur.Ses)）
        public string Role, Mode, Sid, LocalMt, PeerMt, PeerRk, PeerQuit, LocalQuit, LocalRkd, LocalRfp;
        public string RoomId; public bool MpRank;     // 12-24 多人排位房（新版对决）：房间号 = 对局的会话号，见 Duel.cs
    }

    // §110.11 一局里自己的武器 / 影之武装 / 招式统计（用户 2026-11-06"能做武器使用率统计么""招式能统计也可以统计"）。
    // 本机状态包（发包线程）：wc= 手里的武器、wcs= 装着的影之武装、ev=<招式号>:<招式> 放招；
    // 对方状态包（收包线程）：res=<结果号>:<我的招式号>:<hit|deflect|miss>:<伤害> 对方报我的招打没打中。两个线程都会调，所以加锁
    class MatchStats
    {
        readonly object gate = new object();
        bool on;
        int samples;
        readonly Dictionary<string, int> weapons = new Dictionary<string, int>(), edges = new Dictionary<string, int>();
        readonly Dictionary<string, string> moveOf = new Dictionary<string, string>();     // 招式号 → 招式名
        readonly Dictionary<string, int[]> moves = new Dictionary<string, int[]>();         // 招式名 → {放出, 命中, 被格挡, 落空, 伤害}
        readonly HashSet<string> results = new HashSet<string>();

        public void Start()
        {
            lock (gate) { on = true; samples = 0; weapons.Clear(); edges.Clear(); moveOf.Clear(); moves.Clear(); results.Clear(); }
        }

        public void Stop() { lock (gate) on = false; }

        // ".../Weapon/Double/Weapon_Hun_JueYing.Weapon_Hun_JueYing" → "Double/JueYing"（服务端按资源名、文件夹名查中文名）
        public static string WeaponKey(string path)
        {
            if (string.IsNullOrEmpty(path)) return "";
            var p = path.Split('/');
            var asset = p[p.Length - 1];
            int dot = asset.IndexOf('.');
            if (dot >= 0) asset = asset.Substring(0, dot);
            if (asset.StartsWith("Weapon_Hun_")) asset = asset.Substring(11);
            else if (asset.StartsWith("Weapon_")) asset = asset.Substring(7);
            var folder = p.Length >= 2 ? p[p.Length - 2] : asset;
            return Clean(folder) + "/" + Clean(asset);
        }

        // GA_Hun_Double_Air_A_C → Double_Air_A；GA_HuangJinHuoChong_DeflectCounter_C → HuangJinHuoChong_DeflectCounter
        public static string MoveKey(string ga)
        {
            var s = ga ?? "";
            if (s.StartsWith("GA_Hun_")) s = s.Substring(7);
            else if (s.StartsWith("GA_")) s = s.Substring(3);
            if (s.EndsWith("_C")) s = s.Substring(0, s.Length - 2);
            return Clean(s);
        }

        static string Clean(string s) { return (s ?? "").Replace(":", "").Replace(",", "").Replace(";", "").Replace("|", "").Replace("=", ""); }

        public void Local(string wc, string wcs, string ev)
        {
            lock (gate)
            {
                if (!on) return;
                samples++;
                var w = WeaponKey(wc);
                if (w.Length > 1) weapons[w] = (weapons.ContainsKey(w) ? weapons[w] : 0) + 1;
                var e = WeaponKey(wcs);
                if (e.Length > 1) edges[e] = (edges.ContainsKey(e) ? edges[e] : 0) + 1;
                foreach (var one in (ev ?? "").Split(','))
                {
                    int c = one.IndexOf(':');
                    if (c <= 0) continue;
                    var id = one.Substring(0, c);
                    if (moveOf.ContainsKey(id)) continue;      // 同一招会在好几个包里重复
                    var name = MoveKey(one.Substring(c + 1));
                    if (name.Length == 0) continue;
                    moveOf[id] = name;
                    Of(name)[0]++;
                }
            }
        }

        int[] Of(string name)
        {
            int[] m;
            if (!moves.TryGetValue(name, out m)) moves[name] = m = new int[5];
            return m;
        }

        public void Peer(string res)
        {
            if (string.IsNullOrEmpty(res)) return;
            lock (gate)
            {
                if (!on) return;
                foreach (var one in res.Split(','))
                {
                    var p = one.Split(':');
                    if (p.Length < 4 || results.Contains(p[0])) continue;   // 对方会重复发几秒，按结果号去重
                    string name;
                    if (!moveOf.TryGetValue(p[1], out name)) continue;
                    results.Add(p[0]);
                    var m = Of(name);
                    double dmg;
                    if (p[2] == "hit") { m[1]++; if (double.TryParse(p[3], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out dmg)) m[4] += (int)Math.Round(dmg); }
                    else if (p[2] == "deflect") m[2]++;
                    else if (p[2] == "miss") m[3]++;
                }
            }
        }

        // w=<武器>:<占比%>,…;e=<影之武装>;m=<招式>:<放出>:<命中>:<被格挡>:<落空>:<伤害>,…（放出多的在前，太长从后面砍）
        public string Payload()
        {
            lock (gate)
            {
                var sb = new StringBuilder("w=");
                bool first = true;
                foreach (var kv in weapons)
                {
                    int pct = samples > 0 ? (int)Math.Round(kv.Value * 100.0 / samples) : 0;
                    if (pct <= 0) continue;
                    sb.Append(first ? "" : ",").Append(kv.Key).Append(':').Append(pct);
                    first = false;
                }
                string edge = "";
                int best = 0;
                foreach (var kv in edges) if (kv.Value > best) { best = kv.Value; edge = kv.Key; }
                sb.Append(";e=").Append(edge).Append(";m=");
                var list = new List<KeyValuePair<string, int[]>>(moves);
                list.Sort((a, b) => b.Value[0].CompareTo(a.Value[0]));
                first = true;
                foreach (var kv in list)
                {
                    var one = kv.Key + ":" + string.Join(":", Array.ConvertAll(kv.Value, x => x.ToString()));
                    if (sb.Length + one.Length + 1 > 1000) break;
                    sb.Append(first ? "" : ",").Append(one);
                    first = false;
                }
                return sb.ToString();
            }
        }
    }

    partial class RankClient
    {
        const double HelloEvery = 20, HelloFast = 3, AfterMatchFast = 240;   // 秒：平时 / 还没拿到分数时 / 打完后几分钟内（等结算）
        const double RetryEvery = 3, GiveUpAfter = 600, AliveEvery = 2, LostAfter = 6;
        // §179.2 结果先发 RRES2（带比分）；旧服务端不认、不回 RACK，发了这么久还没 RACK 就退回旧的 RRES。
        // 正常网络下 RACK 几十毫秒就回（重发间隔 3 秒，15 秒 = 5 次都没回才退），不会两种都发；万一 RRES2 其实收下了、只是 RACK 丢了，
        // 服务端同一局同一个人只认第一份，补发的 RRES 不会再记一次（tests/test_ranked_server.mjs ⑬）
        const double Res2Fallback = 15;

        readonly string keyPath;
        string key;
        public string Pid { get; private set; }
        string sec;

        string server;          // 解析出来的 "ip:port"（基底 Host.Resolve），null = 没解析出 / 没填
        string serverText;
        bool justReg;
        DateTime lastResolve = DateTime.MinValue, lastHello = DateTime.MinValue, lastAlive = DateTime.MinValue, lastFromServer = DateTime.MinValue;
        DateTime fastUntil = DateTime.MinValue, startedAt = DateTime.MinValue, probeAt = DateTime.MinValue;
        // 最近一次发出要回话的请求（RHELLO / RTOP）。"没回应"只看问了没回：以前看"8 秒没收到包"，
        // 拿到分数后 20 秒才问一次，中间必然报没回应（用户 2026-11-06 截图，服务器其实好好的）
        DateTime askedAt = DateTime.MinValue;

        // 这台大厅服务器开没开排位：-1 还不知道，0 没开（没开 --ranked 的服务器不回 R 开头的包），1 开了。
        // 用户 2026-11-06："没开就隐藏标签"——0 时连接方式里不列"武林盟主"
        public int Support = -1;
        const double ProbeEvery = 30, ProbeWait = 8;

        // 给游戏内面板看的（Publish 回给基底，基底写进 lobby.txt）
        public string Me = "", Rules = "", Error = "", Note = "", TopHead = "";
        public string Voids = "";       // §179.2 本赛季作废次数（RME 第 10 段；旧服务端没有 = 空）
        public string MinVer = "";      // §188 服务器要求的最低版本（RVER / RERR|old|<版本>；没配 = 空）
        public bool Old;                // §188 本机版本低于最低版本：服务器不发规则，打不了武林盟主
        // 上一局的结算：<序号>|<胜 1 / 负 0 / 作废 ->|<分数变化>|<现在的分数>|<名次>|<ok / cap / void>；序号每次 +1，游戏看到变了就在屏幕上提示
        public string Result = "";
        int resultSeq;
        public List<string[]> Top = new List<string[]>();
        // §110.11 统计页：<种类 w/e/m>|<赛季>|<页>|<总页数>|<本赛季计入的人次>；行 = 武器 / 影之武装：名字 人次 使用率 胜率，招式：名字 放出 命中率 被格挡率 平均伤害
        public string StatHead = "";
        public List<string[]> StatRows = new List<string[]>();
        // 12-11 里武林挑战排行榜：<页>|<总页数>|<我的名次 0 = 没上榜>|<我的分>|<Boss>|<精英>|<小怪>；行 = 名次 昵称 分 Boss 精英 小怪 秒 等级 局数
        public string ChalHead = "";
        public List<string[]> ChalRows = new List<string[]>();
        public int ChalSeq;     // 挑战战绩被服务器收下的次数（Lua 看到变了就重新拿排行）
        public Action<string> Log = delegate { };
        int rating = -1, ratingBefore = -1;
        readonly HashSet<string> seenVerdicts = new HashSet<string>();     // §202 RVERDICT 去重（服务器当场推一次、下次 RHELLO 再补发一次）
        string nick = "";

        readonly Dictionary<string, string[]> who = new Dictionary<string, string[]>();     // pid → {昵称, 分数, 名次, 称号}
        readonly Dictionary<string, DateTime> whoAsked = new Dictionary<string, DateTime>();

        class Match { public bool Duel; public string Sid, Mid, Opp; public int Serial; public bool Ended; public DateTime LostSince = DateTime.MinValue; public int Me, Op; public bool FpSent; }     // FpSent：§210 规则指纹报过了；Me / Op：我看到的比分（§179.2 掉线时报给服务器）
        public readonly MatchStats Stats = new MatchStats();     // §110.11 本机包 / 对方包的统计（基底经 stat= 命令推过来）
        Match cur;
        class Pending { public string Kind, Sid, Mid; public string[] Fields; public DateTime Next, Until, Since; }
        readonly List<Pending> pend = new List<Pending>();

        public RankClient(string dir)
        {
            dirNet = dir;
            keyPath = Path.Combine(dir, "rank_key.txt");
            LoadKey();
        }

        // ---- 密钥：net\rank_key.txt（key=64 位十六进制）。pid = sha256(sec) 前 16 位，sec = sha256("pbz-rank|" + key)
        void LoadKey()
        {
            string k = null;
            try { if (File.Exists(keyPath)) foreach (var line in File.ReadAllLines(keyPath)) if (line.StartsWith("key=")) k = line.Substring(4).Trim(); }
            catch (Exception) { }
            if (!ValidKey(k))
            {
                var b = new byte[32];
                RandomNumberGenerator.Fill(b);
                k = Hex(b);
                SaveKey(k);
            }
            SetKey(k);
        }

        void SaveKey(string k)
        {
            try { File.WriteAllText(keyPath, "key=" + k + "\n", Kv.Utf8); }
            catch (Exception ex) { Error = L.T("排位密钥保存失败：", "Can't save the ranked key: ") + ex.Message; }
        }

        void SetKey(string k)
        {
            key = k;
            sec = Sha(Kv.Utf8.GetBytes("pbz-rank|" + k));
            Pid = Sha(Kv.Utf8.GetBytes(sec)).Substring(0, 16);
            Me = ""; rating = -1; ratingBefore = -1; Note = "";
            lastHello = DateTime.MinValue;
        }

        static bool ValidKey(string k)
        {
            if (k == null || k.Length != 64) return false;
            foreach (var c in k) if ("0123456789abcdef".IndexOf(c) < 0) return false;
            return true;
        }

        public string ExportKey() { return key; }

        // 换电脑：导入别处导出的密钥。联机中不能换（上报用的是开局时的身份）
        public bool ImportKey(string k, out string why)
        {
            k = (k ?? "").Trim().ToLowerInvariant();
            if (k.StartsWith("key=")) k = k.Substring(4);
            if (!ValidKey(k)) { why = L.T("剪贴板内容并非排位密钥（64 位十六进制）", "The clipboard does not hold a ranked key (64 hex digits)"); return false; }
            if (cur != null && !cur.Ended) { why = L.T("排位对局中无法更换密钥", "Can't change the key during a ranked match"); return false; }
            if (last.Has && last.MpRank) { why = L.T("先离开盟主房再换密钥（房间按进来时的账号记分）", "Leave the ranked room before changing the key"); return false; }
            SaveKey(k);
            SetKey(k);
            why = "";
            return true;
        }

        static string Hex(byte[] b)
        {
            var sb = new StringBuilder(b.Length * 2);
            foreach (var x in b) sb.Append(x.ToString("x2"));
            return sb.ToString();
        }

        static string Sha(byte[] b) { using (var h = SHA256.Create()) return Hex(h.ComputeHash(b)); }

        static string Clean(string s) { return LobbyServer.Clean(s ?? "").Trim(); }
        static string Ts() { return ((long)Link.UnixNow()).ToString(); }

        // 签名：HMAC-SHA256(sec, 字段从命令名起用 | 连起来)
        string Signed(params string[] f)
        {
            var body = string.Join("|", f);
            using (var h = new HMACSHA256(Kv.Utf8.GetBytes(sec))) return "PBZS|" + body + "|" + Hex(h.ComputeHash(Kv.Utf8.GetBytes(body)));
        }

        int Raw(string text)
        {
            if (server == null) return -1;
            return Host.Send(server, Kv.Utf8.GetBytes(text));      // 基底查同意（@ranked）/ 仅本地模式；被拒就当没发（返回 -2）
        }
        // 12-22 双开：协议是对另一台服务器同意的（换了服务器还没确认）时，询问全被基底拦下，8 秒后却算成"这台服务器没开排位"，
        // 面板连盟主方式都切不过去，也就走不到确认协议那一步。没获准问 = 还不知道（-1），每 BlockedEvery 秒再试，同意后马上能问到
        bool blocked;
        const double BlockedEvery = 3;

        // ---- 基底每轮推一次（poll=1）。active = 现在选的是武林盟主方式（或者正连着排位房间）；s = 当前联机的快照（Has = false 表示没联机）
        public void Poll(string addr, string myNick, bool active, RankSnap s)
        {
            var now = DateTime.UtcNow;
            nick = Clean(myNick);
            if (addr != serverText)
            {
                serverText = addr;
                server = null;
                lastResolve = DateTime.MinValue;
                probeAt = DateTime.MinValue;
                Support = -1;     // 12-22：没填服务器 = 还不知道（以前报 0，联机程序就把武林盟主换回服务器大厅，接着开成普通 1v1 房）
                Me = ""; Rules = ""; Top.Clear(); TopHead = "";
            }
            if (addr.Trim().Length == 0) { Support = -1; return; }
            if (server == null)
            {
                if ((now - lastResolve).TotalSeconds < 5) return;
                lastResolve = now;
                server = Host.Resolve(addr);
                if (server == null)
                {
                    Support = 0;
                    Error = addr.Trim().Length == 0 ? L.T("请先在设置中填写大厅服务器地址", "Set the lobby server first") : L.T("大厅服务器地址无法识别：", "Can't resolve the lobby server: ") + addr;
                    return;
                }
                Error = "";
                lastHello = DateTime.MinValue;
                startedAt = now;
            }
            Receive(now);
            // 问一下服务器开没开排位（顺带拿排行榜第 1 页）：问了 8 秒没回 R 开头的包 = 没开；之后每 30 秒再问，开了标签会出来
            if (!blocked && probeAt != DateTime.MinValue && Support != 1 && lastFromServer < probeAt && (now - probeAt).TotalSeconds > ProbeWait) Support = 0;
            if ((now - probeAt).TotalSeconds > (blocked ? BlockedEvery : ProbeEvery) && !(active && Support == 1))
            {
                probeAt = askedAt = now;
                blocked = Raw("PBZS|RTOP|" + topPage) == -2;      // 12-24 要的是正在看的那页：以前固定第 1 页，每 30 秒会把翻到后面的榜冲掉
                if (blocked) Support = -1;
            }
            double every = Me.Length == 0 ? HelloFast : now < fastUntil ? 5 : HelloEvery;
            if (active && (now - lastHello).TotalSeconds > every)
            {
                lastHello = askedAt = now;
                Raw(Signed("RHELLO", Pid, Ts(), nick) + "|" + Proto.App);      // §188 版本放在签名后面（不签），旧服务端照样认
            }
            if (active && !blocked && askedAt > lastFromServer && (now - askedAt).TotalSeconds > 6)
                Error = NoAnswer();
            last = s;
            if (cur != null && cur.Duel && !cur.Ended) DuelTrack(s, now); else Track(s, now);
            TowerTick();
            LevelTick(now);
            foreach (var p in pend.ToArray())
            {
                if (now > p.Until && p.Kind == "fp") { pend.Remove(p); continue; }     // §210 旧服务端不认 RFP：不吵
                if (now > p.Until) { pend.Remove(p); Log(L.T("排位上报一直没收到回音，放弃：", "Ranked report never acknowledged, gave up: ") + p.Kind + " " + p.Mid); continue; }
                if (now < p.Next) continue;
                p.Next = now.AddSeconds(RetryEvery);
                if (p.Fields[0] == "RRES2" && (now - p.Since).TotalSeconds > Res2Fallback)
                {
                    Array.Resize(ref p.Fields, 8);      // 去掉比分
                    p.Fields[0] = "RRES";
                    Log(L.T("排位服务器没回 RRES2（旧版？），改用 RRES 上报", "Ranked server didn't ack RRES2 (old version?), falling back to RRES"));
                }
                var f = (string[])p.Fields.Clone();
                f[2] = Ts();       // 每次重发换时间戳（服务器按签名去重，同一局的结果只认第一次）
                Raw(Signed(f));
            }
        }

        readonly byte[] rxBuf = new byte[65536];

        void Receive(DateTime now)
        {
            for (int guard = 0; guard < 200; guard++)
            {
                string from;
                int n = Host.Recv(out from, rxBuf);
                if (n <= 0) break;
                if (from != server) continue;
                lastFromServer = now;
                Support = 1;
                if (Error == NoAnswer()) Error = "";
                var text = Kv.Utf8.GetString(rxBuf, 0, n);
                var lines = text.Split('\n');
                var f = lines[0].Split('|');
                if (f.Length < 2 || f[0] != "PBZS") continue;
                if (f[1].StartsWith("RV") && LevelReceive(f, lines, text)) continue;      // 登楼自定义关卡（Levels.cs）
                switch (f[1])
                {
                    case "RME":       // RME|pid|分数|名次|胜|负|称号|赛季
                        if (f.Length < 9 || f[2] != Pid) break;
                        // 新账号：RREG 不带版本，这时放行去进盟主房会被服务器当成旧版挡回来（12-24 双开实测）。马上再问候一次把版本带上，那次回话才算登记好
                        if (justReg) { justReg = false; lastHello = DateTime.MinValue; break; }
                        int r;
                        if (int.TryParse(f[3], out r))
                        {
                            // 旧服务端不推 RRESULT：看打完后分数变了多少
                            if (ratingBefore >= 0 && r != ratingBefore && (cur == null || cur.Ended))
                                SetResult(r > ratingBefore ? "1" : "0", r - ratingBefore, r, f[4], "ok");
                            rating = r;
                        }
                        Me = f[3] + "|" + f[4] + "|" + f[5] + "|" + f[6] + "|" + f[7] + "|" + f[8];
                        Voids = f.Length > 9 ? f[9] : "";
                        if (Error.Length > 0 && !Error.StartsWith(L.T("排位密钥保存失败", "Can't save"))) Error = "";
                        break;
                    case "RRULES":
                        if (f.Length > 2) Rules = f[2];
                        Old = false;
                        break;
                    case "RVER":      // §188 RVER|<最低版本>：跟着 RME / RRULES 发
                        MinVer = f.Length > 2 ? f[2] : "";
                        break;
                    case "RERR":
                        var why = f.Length > 2 ? f[2] : "";
                        if (why == "unknown") { justReg = true; Raw("PBZS|RREG|" + Pid + "|" + sec + "|" + nick); break; }
                        if (why == "old")     // §188 RERR|old|<最低版本>：清掉规则，主机开不了局
                        {
                            Old = true;
                            if (f.Length > 3) MinVer = f[3];
                            Rules = ""; Me = "";
                            Error = string.Format(L.T("为保障平衡，最低需 v{0} 版本（当前为 v{1}）", "For balance, ranked needs v{0} or newer (you have v{1})"), MinVer, Proto.App);
                            break;
                        }
                        Error = why == "taken" ? L.T("排位账号冲突（密钥不符），请更换密钥", "Ranked account conflict: use another key")
                              : why == "stale" ? L.T("本机时间与服务器相差过大，请校准系统时间", "Your clock is off: sync the system time")
                              : why == "badsig" ? L.T("排位签名无效（密钥可能已损坏）", "Bad ranked signature (broken key?)")
                              : L.T("排位服务器报错：", "Ranked server error: ") + why;
                        break;
                    case "RACK":      // RACK|sid|mid|start / res / nosession
                        if (f.Length < 5) break;
                        if (f[4] == "chal" && pend.Exists(p => p.Kind == "chal" && p.Sid == f[2])) { ChalSeq++; Host.Reply("cseq", ChalSeq.ToString()); }
                        pend.RemoveAll(p => p.Sid == f[2] && p.Mid == f[3] && (p.Kind == f[4] || f[4] == "nosession"));
                        if (f[4] == "nosession") Log(L.T("服务器不认这局排位（会话不对），这局不计分", "The server doesn't know this ranked session; not rated"));
                        break;
                    case "RRESULT":   // RRESULT|sid|mid|胜负|变化|分数|名次|ok / cap / void：服务器结算后推过来
                        if (f.Length < 9) break;
                        int dr, nr;
                        if (!int.TryParse(f[5], out dr) || !int.TryParse(f[6], out nr)) break;
                        rating = nr;
                        SetResult(f[4], dr, nr, f[7], f[8]);
                        lastHello = DateTime.MinValue;     // 马上再问一次我的信息（名次 / 胜负场跟着更新）
                        break;
                    case "RVERDICT":  // §202 RVERDICT|判定号|sid|mid|v 作废 / u 撤销|t 被判的人 / r 举报人|分数变化|现在的分数|名次
                        {
                            if (f.Length < 11 || !seenVerdicts.Add(f[2] + "|" + f[5])) break;
                            int vd, vr;
                            if (!int.TryParse(f[8], out vd) || !int.TryParse(f[9], out vr)) break;
                            rating = vr;
                            var vds = (vd > 0 ? "+" : "") + vd;
                            bool undo = f[5] == "u", target = f[6] == "t";
                            Note = undo ? L.T("对局 #" + f[4] + " 的作弊判定已撤销" + (vd != 0 ? "，分数恢复 " + vds : "") + "，现在 " + vr,
                                              "Cheat verdict on match #" + f[4] + " was withdrawn" + (vd != 0 ? ", rating restored " + vds : "") + ", now " + vr)
                                 : target ? L.T("对局 #" + f[4] + " 经举报核实判定使用修改器，已作废" + (vd != 0 ? "，分数 " + vds : "") + "，现在 " + vr,
                                                "Match #" + f[4] + ": reports confirmed cheating, match voided" + (vd != 0 ? ", rating " + vds : "") + ", now " + vr)
                                 : L.T("对局 #" + f[4] + " 经核实对方使用修改器，已作废" + (vd != 0 ? "，分数退回 " + vds : "（本场分数不变）") + "，现在 " + vr,
                                       "Match #" + f[4] + ": opponent confirmed cheating, match voided" + (vd != 0 ? ", rating refunded " + vds : " (rating unchanged)") + ", now " + vr);
                            Log(Note);
                            lastHello = DateTime.MinValue;     // 马上再问一次我的信息（名次 / 胜负场跟着更新）
                        }
                        break;
                    case "RSTATSR":   // §110.11 RSTATSR|种类|赛季|页|总页数|人次 \n 一行一个（\t 分隔）
                        if (f.Length < 7) break;
                        StatHead = f[2] + "|" + f[3] + "|" + f[4] + "|" + f[5] + "|" + f[6];
                        StatRows = new List<string[]>();
                        for (int i = 1; i < lines.Length; i++)
                        {
                            var p = lines[i].Split('\t');
                            if (p.Length >= 4) StatRows.Add(p);
                        }
                        break;
                    case "RTOPS":     // RTOPS|赛季|页|总页数 \n 名次\t昵称\t分数\t胜\t负\t称号
                        if (f.Length < 5) break;
                        TopHead = f[2] + "|" + f[3] + "|" + f[4];
                        Top = new List<string[]>();
                        for (int i = 1; i < lines.Length; i++)
                        {
                            var p = lines[i].Split('\t');
                            if (p.Length >= 6) Top.Add(p);
                        }
                        break;
                    case "RCTOPS":    // 12-11 RCTOPS|页|总页数|我的名次|我的分|Boss|精英|小怪 \n 一行一人（\t 分隔）
                        if (f.Length < 9) break;
                        ChalHead = string.Join("|", f, 2, f.Length >= 10 ? 8 : 7);     // 12-11 第 8 项 = 哪个榜（单人 1 / 双人 2）
                        ChalRows = new List<string[]>();
                        for (int i = 1; i < lines.Length; i++)
                        {
                            var p = lines[i].Split('\t');
                            if (p.Length >= 9) ChalRows.Add(p);     // 登楼的榜 12-24 起 11 列：束缚编号、折算分 × 100
                        }
                        chalMine = f.Length >= 13 && f[10] == "b1" ? f[11] + "|" + f[12] : "";
                        if (f.Length >= 11 && f[10] == "b1") bindOkFor = serverText ?? "";     // 12-24 这台认登楼的束缚
                        PublishChal();
                        TowerReply(f.Length >= 10 ? f[9] : "");
                        break;
                    case "RWHOIS":    // RWHOIS|pid|昵称|分数|名次|称号
                        if (f.Length >= 7)
                        {
                            who[f[2]] = new[] { f[3], f[4], f[5], f[6] }; Host.Reply("_who_" + f[2], f[6]);
                            Host.Reply("who_" + f[2], f[4] + "~" + f[5] + "~" + f[6].Replace("~", "-"));     // 12-24 不带 _：房间页写成员的 分数~名次~称号
                        }
                        break;
                }
            }
        }

        void SetResult(string win, int d, int r, string rank, string code)
        {
            ratingBefore = -1;
            var ds = (d > 0 ? "+" : "") + d;
            Note = code == "void" ? L.T("上一局两边报的结果对不上，作废", "Last match: reports disagreed, not rated")
                 : code == "rules" ? L.T("上一局双方实际用的规则不一致，不计分（不是封号），现在 " + r, "Last match: the two players ran different rules - not rated (not a ban), now " + r)   // §210
                 : code == "oldmod" ? L.T("上一局有一方的模组版本太旧、没报规则，不计分（不是封号），请双方更新到最新版，现在 " + r, "Last match: one player's mod is outdated - not rated (not a ban). Both please update. Now " + r)   // §210 rfp=require
                 : code == "cap" ? L.T("上一局不计分（今天和这位对手已经记了 3 场），现在 " + r, "Last match not rated (3 rated matches with this opponent today), now " + r)
                 : code == "link" ? L.T("上一局不计分（房主和一位选手断线），现在 " + r, "Last match not rated (the host lost a player's connection), now " + r)
                 : code == "dispute" ? L.T("上一局 " + ds + "，现在 " + r + "（有一方对判定有异议，已记录，积分照常）", "Last match " + ds + ", now " + r + " (a result dispute was logged; rating unaffected)")
                 : code != "ok" && code != "" && d == 0 ? L.T("上一局不计分（" + code + "），现在 " + r, "Last match not rated (" + code + "), now " + r)   // §179 以后服务端加的 code
                 : L.T("上一局 " + ds + "，现在 " + r, "Last match " + ds + ", now " + r);
            Result = (++resultSeq) + "|" + win + "|" + ds + "|" + r + "|" + rank + "|" + code;
            Log(Note);
        }

        string NoAnswer() { return L.T("大厅服务器无响应：", "The lobby server is not answering: ") + LobbyServer.Show(serverText, server); }

        public void RequestStats(string kind, int page)
        {
            askedAt = DateTime.UtcNow;
            Raw("PBZS|RSTATS|" + (kind == "e" || kind == "m" ? kind : "w") + "|" + Math.Max(1, page));
        }

        // 12-11 里武林挑战：交一局的战绩（签名、收到 RACK 前每 3 秒重发，最多 10 分钟）
        public void SubmitChallenge(string sc, string b, string e, string m, string sec, string lv, string k = "1", string mate = "", string mateNick = "", string rid = "", string bind = "")
        {
            Func<string, string> num = x => { long v; return long.TryParse((x ?? "").Trim(), out v) && v >= 0 ? v.ToString() : "0"; };
            var rb = new byte[6];
            RandomNumberGenerator.Fill(rb);
            var run = Hex(rb);
            var kk = (k ?? "").Trim();
            // 12-23 登楼：k=4 单人 tw / 5 双人 tw2（挑战）/ 6 br / 7 br2（Boss Rush）。旧服务器不认，会当成里武林挑战单人榜记下来 → 先问一次榜，服务器回的榜号对得上才交
            bool rush = kk == "6" || kk == "7";
            bool chess = kk == "9" || kk == "10";      // 12-29 自走棋单人 / 联机：同登楼，服务器认这个榜才交
            if (chess && chessOkFor != (serverText ?? "") || chess && chessOkFor.Length == 0)
            {
                towerPend = () => SubmitChallenge(sc, b, e, m, sec, lv, k, mate, mateNick, rid, bind);
                towerBind = false;
                towerAsk = int.Parse(kk);
                RequestChalTop(1, towerAsk);
                towerTry = 1; towerAt = DateTime.UtcNow;
                return;
            }
            // 12-24 带束缚的（bind = 编号）：服务器回过 b1 才交，不认束缚的服务器会把它当没带的记下来
            int bd; if (!int.TryParse((bind ?? "").Trim(), out bd) || bd < 0 || bd > 511 || !(kk == "4" || kk == "5" || rush)) bd = 0;
            if ((kk == "4" || kk == "5" || rush) && (!TowerOk(rush) || bd > 0 && !BindOk()))
            {
                towerPend = () => SubmitChallenge(sc, b, e, m, sec, lv, k, mate, mateNick, rid, bind);
                towerBind = bd > 0;
                towerAsk = int.Parse(kk);
                RequestChalTop(1, towerAsk);
                towerTry = 1; towerAt = DateTime.UtcNow;
                return;
            }
            var board = kk == "9" ? "cz" : kk == "10" ? "cz2" : kk == "4" ? "tw" : kk == "5" ? "tw2" : kk == "6" ? "br" : kk == "7" ? "br2" : kk == "2" ? "c2" : kk == "3" ? "c66" : "c";     // 12-11 双人榜 = c2；12-21 六十六天榜 = c66（旧服务器不看这一项，照旧进单人榜）     // 12-11 双人榜 = c2（旧服务器不看这一项，照旧进单人榜）
            if (bd > 0) board += ":" + bd;
            // 12-11 用户"双人榜一队一行"：双人榜多带一项队友 = <排位身份>~<昵称>（服务器按两人记一行；新服务器按字段数认，旧客户端照旧 12 项）
            var mp = System.Text.RegularExpressions.Regex.IsMatch(mate ?? "", "^[0-9a-fA-F]{1,16}$") ? mate : "";
            var mn = System.Text.RegularExpressions.Regex.Replace(mateNick ?? "", "[|~\t\r\n]", " ").Trim();
            if (mn.Length > 24) mn = mn.Substring(0, 24);
            var rd = System.Text.RegularExpressions.Regex.IsMatch(rid ?? "", "^[0-9a-fA-F]{1,16}$") ? rid : "";
            if (board == "c66" && rd.Length > 0)      // 12-21 六十六天一局会交好几次（倒下 / 弃权 / 离开）：带这局的编号，服务器按它数局数
                Queue("chal", run, "c", "RCHAL", Pid, "", run, board, num(sc), num(b), num(e), num(m), num(sec), num(lv), "r~" + rd);
            else if ((board == "c2" || kk == "5" || kk == "7") && (mp.Length > 0 || mn.Length > 0))
                Queue("chal", run, "c", "RCHAL", Pid, "", run, board, num(sc), num(b), num(e), num(m), num(sec), num(lv), mp + "~" + mn);
            else
                Queue("chal", run, "c", "RCHAL", Pid, "", run, board, num(sc), num(b), num(e), num(m), num(sec), num(lv));
            Log((chess ? L.T("自走棋战绩已提交：", "Auto Chess result submitted: ") : board.StartsWith("tw") || rush ? L.T("登楼战绩已提交：", "Tower result submitted: ") : L.T("里武林挑战战绩已提交：", "Challenge result submitted: ")) + num(sc) + " / " + num(b) + " / " + num(e) + " / " + num(m));
        }

        // 12-23 登楼的榜：服务器认不认（回话第 8 项 = 榜号），没确认前战绩先压着；5 秒没回再问，最多 24 次
        string towerOkFor = "", rushOkFor = "", chessOkFor = "";      // 换了服务器要重新问；Boss Rush 的榜（6 / 7）比挑战的晚加，分开认
        bool TowerOk(bool rush) { var x = rush ? rushOkFor : towerOkFor; return x.Length > 0 && x == (serverText ?? ""); }
        string bindOkFor = "", chalMine = "";
        bool BindOk() { return bindOkFor.Length > 0 && bindOkFor == (serverText ?? ""); }
        bool towerBind;      // 压着的那局带了束缚
        Action towerPend;
        int towerAsk = 4, towerTry, bindNo;
        DateTime towerAt;
        void TowerReply(string board)
        {
            if (board == "4" || board == "5") towerOkFor = serverText ?? "";
            if (board == "6" || board == "7") towerOkFor = rushOkFor = serverText ?? "";
            if (board == "9" || board == "10") chessOkFor = serverText ?? "";
            var p = towerPend;
            if (p == null) return;
            if (towerAsk >= 9)
            {
                if (chessOkFor.Length > 0 && chessOkFor == (serverText ?? "")) { towerPend = null; p(); }
                else if (board == "" || board == "1")
                {
                    if ((DateTime.UtcNow - towerAt).TotalSeconds > 5) return;
                    towerPend = null;
                    Log(L.T("这台服务器版本旧，没有自走棋的榜，战绩没交", "This server is too old for the Auto Chess board; result not submitted"));
                }
                return;
            }
            if (TowerOk(towerAsk >= 6) && (!towerBind || BindOk())) { towerPend = null; p(); }
            else if (TowerOk(towerAsk >= 6))
            {
                towerPend = null;
                Log(L.T("这台服务器版本旧，不认登楼的束缚，战绩没交", "This server is too old for Tower vows; result not submitted"));
                Host.Reply("cbno", (++bindNo).ToString());
            }
            else if (board == "" || board == "1")
            {
                if ((DateTime.UtcNow - towerAt).TotalSeconds > 5) return;
                towerPend = null;
                Log(L.T("这台服务器版本旧，没有登楼的榜，战绩没交", "This server is too old for the Tower board; result not submitted"));
            }
        }
        void TowerTick()
        {
            if (towerPend == null || (DateTime.UtcNow - towerAt).TotalSeconds < 5) return;
            if (towerTry >= 24) { towerPend = null; Log(L.T("服务器一直没回应，登楼战绩没交", "No reply from the server; Tower result not submitted")); return; }
            towerTry++; towerAt = DateTime.UtcNow;
            RequestChalTop(1, towerAsk);
        }

        public void RequestChalTop(int page, int board = 1)
        {
            if (page < 1) page = 1;
            Raw("PBZS|RCTOP|" + page + "|" + Pid + "|" + (board >= 2 && board <= 10 && board != 8 ? board.ToString() : "1"));
        }

        // 挑战排行榜走普通回话键（不带 _，基底原样写进 lobby.txt 的 x.ranked.<键>），不经基底的排位 API
        public void PublishChal()
        {
            Action<string, string> put = (k, v) => Host.Reply(k, (v ?? "").Replace("\r", " ").Replace("\n", " "));
            put("ctop", ChalHead);
            put("ctbd", chalMine);      // 12-24 我那条的 束缚|折算分×100；空 = 这台服务器不认束缚
            put("ctn", ChalRows.Count.ToString());
            for (int i = 0; i < 10; i++)
                put("ct" + (i + 1), i < ChalRows.Count ? string.Join("|", ChalRows[i], 0, Math.Min(11, ChalRows[i].Length)).Replace("\t", " ") : "");
        }

        public void RequestTop(int page)
        {
            if (page < 1) page = 1;
            askedAt = DateTime.UtcNow;
            topPage = page;
            Raw("PBZS|RTOP|" + page);
        }
        int topPage = 1;

        // 12-24 排行榜页的"武林盟主"标签：不在盟主方式下也能看（req=rtop）。顺带问一次我的积分（平时只有盟主方式才问）
        public void RequestRankBoard(int page)
        {
            RequestTop(page);
            if ((DateTime.UtcNow - lastHello).TotalSeconds < 3) return;
            lastHello = DateTime.UtcNow;
            Raw(Signed("RHELLO", Pid, Ts(), nick) + "|" + Proto.App);
        }

        // 同挑战榜：键不带 _，任何方式下都进 lobby.txt（x.ranked.r*）。基底会把 | 换成 /，所以这里用 ~ 分隔，内容里的 ~ 换掉
        void PublishBoard()
        {
            Action<string, string> put = (k, v) => Host.Reply(k, (v ?? "").Replace("\r", " ").Replace("\n", " "));
            put("rtop", TopHead.Replace("|", "~"));
            put("rme", Me.Replace("|", "~"));
            put("rvoid", Voids);
            put("rold", Old ? MinVer : "");
            put("rtn", Top.Count.ToString());
            for (int i = 0; i < 10; i++)
            {
                var c = new string[7];
                for (int j = 0; j < 7; j++) c[j] = i < Top.Count && j < Top[i].Length ? Top[i][j].Replace("~", "-").Replace("\t", " ") : "";
                put("rt" + (i + 1), i < Top.Count ? string.Join("~", c) : "");
            }
        }

        // 对方的称号（"武林盟主" / 空）；没问过就问一次（30 秒内不重复问）
        public string TitleOf(string pid)
        {
            if (string.IsNullOrEmpty(pid)) return "";
            string[] w;
            if (who.TryGetValue(pid, out w)) return w[3];
            DateTime t;
            if (!whoAsked.TryGetValue(pid, out t) || (DateTime.UtcNow - t).TotalSeconds > 30)
            {
                whoAsked[pid] = DateTime.UtcNow;
                Raw("PBZS|RWHO|" + pid);
            }
            return "";
        }

        void Queue(string kind, string sid, string mid, params string[] fields)
        {
            pend.Add(new Pending { Kind = kind, Sid = sid, Mid = mid, Fields = fields, Next = DateTime.MinValue, Until = DateTime.UtcNow.AddSeconds(GiveUpAfter), Since = DateTime.UtcNow });
        }

        // §179.3 客机复核：模组记的这一局对不上的次数（rkd=<局号>:<次数>）→ why = dsp:<次数>（服务器只记争议、积分照常）；没有 = end
        static string DisputeWhy(string localRkd, string mid)
        {
            var p = (localRkd ?? "").Split(':');
            int n;
            return p.Length == 2 && p[0] == mid && int.TryParse(p[1], out n) && n > 0 ? "dsp:" + Math.Min(n, 99) : "end";
        }

        void Report(bool win, string why)
        {
            cur.Ended = true;
            fastUntil = DateTime.UtcNow.AddSeconds(AfterMatchFast);
            Queue("res", cur.Sid, cur.Mid, "RRES2", Pid, "", cur.Sid, cur.Mid, cur.Opp, win ? "1" : "0", why, cur.Me + ":" + cur.Op);
            Stats.Stop();
            Queue("stat", cur.Sid, cur.Mid, "RSTAT", Pid, "", cur.Sid, cur.Mid, Stats.Payload());     // §110.11 只有记了分的局服务器才算
            Log(L.T("排位对局 #" + cur.Mid + " 上报：" + (win ? "胜" : "负") + "（" + why + "）",
                    "Ranked match #" + cur.Mid + " reported: " + (win ? "win" : "loss") + " (" + why + ")"));
        }

        // §110.2 从主机的 mt=<状态>:<回合>:<主机分>:<客机分>:<赢家>:<局号> 判开局 / 打完；弃权看 quit=，掉线看连接
        void Track(RankSnap s, DateTime now)
        {
            bool ranked = s.Has && s.IsRoom && s.Mode == "ranked" && !string.IsNullOrEmpty(s.Sid);
            // 2026-11-06 用户在对局中点"断开"测试，两局都作废了：以前会话号一变就当"自己走了"报输，可主机这边会话号变
            // 是对方断了又重新加入（主机的连接一直在），两边都报输 → 对不上。现在分开：
            //   我这边的联机没了 / 换了一个（点了断开、换了房间）→ 算我输；同一个联机、会话号变了（对方走了又回来 / 客机掉线后自动重连）→ 当对方掉线，报赢
            if (cur != null && !cur.Ended && (!ranked || s.Serial != cur.Serial))
            {
                // 12-22 双开实测：客机断开后主机 6 秒没收到包就重新开放房间（会话序号变了），比下面 LostAfter 先到 → 主机也报负、作废，
                // 逃跑的不算输。变之前已经是"对方掉线"的 = 对方走了，不是我走了
                bool lost = cur.LostSince != DateTime.MinValue;
                Report(lost, lost ? "drop" : "quit");
                return;
            }
            if (cur != null && !cur.Ended && s.Sid != cur.Sid)
            {
                Report(true, "drop");
                return;
            }
            if (!ranked) return;
            bool host = s.Role == "host";
            var mt = host ? s.LocalMt : s.PeerMt;
            var p = (mt ?? "").Split(':');
            string state = p.Length == 6 ? p[0] : "", id = p.Length == 6 ? p[5] : "";
            bool fighting = state == "cd" || state == "fight" || state == "rend";
            var opp = s.PeerRk;
            // 新的一局只认"第 1 回合倒计时"：断线重连后主机那边还停在上一局的回合里，不能当成新的一局（2026-11-06 第二局作废就是这么来的）
            bool begin = state == "cd" && p[1] == "1";
            if (begin && !string.IsNullOrEmpty(opp) && opp != Pid && (cur == null || cur.Mid != id || cur.Sid != s.Sid))
            {
                if (cur != null && !cur.Ended) Report(false, "quit");
                cur = new Match { Sid = s.Sid, Mid = id, Opp = opp, Serial = s.Serial };
                Stats.Start();
                ratingBefore = rating;
                Queue("start", cur.Sid, cur.Mid, "RSTART", Pid, "", cur.Sid, cur.Mid, opp);
                Log(L.T("排位对局 #" + id + " 开始", "Ranked match #" + id + " started"));
            }
            if (cur == null || cur.Ended) return;
            // §210 规则指纹：模组在第 1 回合倒计时定下规则后写 rfp=<局号>:<指纹>，报给服务器（服务器自己比两边的，对不上不计分）。
            // 开局那一刻就报，打完再改没用。旧服务端不认 RFP、不回 RACK，重发到 GiveUpAfter 就算了（不写日志）
            if (!cur.FpSent)
            {
                var q = (s.LocalRfp ?? "").Split(':');
                if (q.Length == 2 && q[0] == cur.Mid && q[1].Length > 0)
                {
                    cur.FpSent = true;
                    Queue("fp", cur.Sid, cur.Mid, "RFP", Pid, "", cur.Sid, cur.Mid, Clean(q[1]));
                }
            }
            if ((now - lastAlive).TotalSeconds > AliveEvery)
            {
                lastAlive = now;
                Raw(Signed("RALIVE", Pid, cur.Sid, cur.Mid, Ts()));      // §179.2 带签名（旧服务端只看前 4 段，照旧认）
            }
            if (!s.Connected)
            {
                if (cur.LostSince == DateTime.MinValue) cur.LostSince = now;
                if ((now - cur.LostSince).TotalSeconds > LostAfter) Report(true, "drop");
                return;
            }
            cur.LostSince = DateTime.MinValue;
            if (id != cur.Mid && !fighting && state != "idle") return;
            int me, op;
            if (id == cur.Mid && int.TryParse(p[2], out me) && int.TryParse(p[3], out op))
            {
                cur.Me = host ? me : op;      // mt= 是主机视角（主机分:客机分）
                cur.Op = host ? op : me;
            }
            if (state == "end" && id == cur.Mid && int.TryParse(p[2], out me) && int.TryParse(p[3], out op))
                Report(host ? me > op : op > me, host ? "end" : DisputeWhy(s.LocalRkd, cur.Mid));
            else if (state == "idle" || (id != cur.Mid && state.Length > 0))
            {
                // 没经过 end 就回到自由活动 = 有人弃权。客机弃权会在自己的状态包里带 quit=<局号>；主机弃权没有这个标记
                bool clientQuit = (host ? s.PeerQuit : s.LocalQuit) == cur.Mid;
                Report(host ? clientQuit : !clientQuit, "quit");
            }
        }

        // 给基底（它写进 lobby.txt 的 rk / rkpid / rkrules / rkme / rkerr / rknote / rktop / rkn / rkt1..）：私有键 _rk*，基底 Ext.Status 不写它们，
        // PluginRanked.WriteLobby 去掉下划线原样写出。rk* 行里的 | 是字段分隔，原样写。行数固定 10：没有的行回空串（基底按 rkn / rksn 只写前几行）
        public void Publish()
        {
            Action<string, string> raw = (k, v) => Host.Reply("_" + k, (v ?? "").Replace("\r", " ").Replace("\n", " "));
            Host.Reply("_sup", Support.ToString());
            PublishBoard();
            raw("rkpid", Pid);
            Host.Reply("pid", Pid ?? "");      // 12-23 不带 _ = 任何联机方式都进 lobby.txt（x.ranked.pid）：rkpid 只有武林盟主方式才写，双人榜在服务器大厅拿不到身份 → 一队记成两行
            raw("rkrules", Rules);
            raw("rkme", Me);
            raw("rkvoid", Voids);
            raw("rkminver", MinVer);         // §188
            raw("rkold", Old ? "1" : "0");
            raw("rkerr", Error);
            raw("rknote", Note);
            raw("rkres", Result);
            raw("rktop", TopHead);
            raw("rkn", Top.Count.ToString());
            for (int i = 0; i < 10; i++)
            {
                raw("rkt" + (i + 1), i < Top.Count ? string.Join("|", Top[i], 0, 6).Replace("\t", " ") : "");
                raw("rkw" + (i + 1), i < Top.Count && Top[i].Length > 6 ? Top[i][6] : "");     // §110.11 这名玩家本赛季用得最多的武器（旧服务端没有这列）
            }
            // §110.11 统计页：rkstat=<种类>|<赛季>|<页>|<总页数>|<人次>，rksn=行数，rks1..rks10=<列…>（| 分隔）
            raw("rkstat", StatHead);
            raw("rksn", StatRows.Count.ToString());
            for (int i = 0; i < 10; i++)
                raw("rks" + (i + 1), i < StatRows.Count ? string.Join("|", StatRows[i]).Replace("\t", " ") : "");
        }
    }
}
