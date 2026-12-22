// 本地 AI 对手（HANDOVER §75，连接方式"本地 AI"）：tests/fake_remote.py 默认那一套（--ai on --rdy 1 --res-dmg 400，
// 当客机）搬成 C#，玩家不用装 Python。
// 不联网但走真的联机路径：MainForm 在本机开两个 Session——游戏这边当主机（net\），AI 当客机（net\ai\），127.0.0.1 互连；
// 本类只读写 net\ai\ 下的文件，和 fake_remote.py --peer 一样：读 state_remote.txt（= 你），写 state_local.txt（= AI 发给你的包）。
// 所以替身、判定、对局流程（主机 = 游戏的 matchStep）、可靠事件、Boss 血条都和真人联机是同一套代码。
// 规则改了要两边一起改：fake_remote.py 是离线测试用的那份。
// F5（docs/FORNET_F5_F6.md）：这份是影之刃零适配的一部分（mod/PBZ_MP/lobby/），基底 fornet 只有 LocalAiApi.cs 的接口；
// 4net 0.5 起编成单独的 AI 插件 games\pbz\pbz_localai.dll（PbzLocalAi.csproj / build_localai.bat，docs/FORNET_GENERIC_DLL.md），
// 不再编进联机程序；只经插件 SDK（AiHost / AiPipe / AiKv）拿联机程序的东西。文件末尾 AiPluginEntry.Register 把自己登记给 SDK。
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace ForNet
{

    // 多人本地 AI 的一个机器人实例（在主机进程内 30Hz 跑，复用 LocalAi 的出招/站位/喝药/配装核心）
    sealed class MpLocalAi : IMpAiBot
    {
        sealed class PeerSnapshot
        {
            public int Pid;
            public Dictionary<string, string> Kv;
            public double LastRx;
        }

        double lastZOut = double.NaN;     // §326.4 上一次发出去的高度（不含起跳）
        const double Hz = 30.0;
        const double StickySec = 4.0;
        const double AliveTimeout = 4.0;
        const double KillerWindow = 8.0;
        const double DefaultHpm = 3085.5;
        const double DefaultShm = 800.0;
        const double FallbackDmg = 400.0;

        readonly LocalAi core;
        readonly string abilFile;
        readonly object mpLock = new object();
        readonly AutoResetEvent wake = new AutoResetEvent(false);
        readonly Dictionary<int, PeerSnapshot> peers = new Dictionary<int, PeerSnapshot>();
        readonly Dictionary<string, double> mtdSeen = new Dictionary<string, double>();
        readonly Dictionary<string, int> mtcSeen = new Dictionary<string, int>();
        readonly HashSet<int> aiPids = new HashSet<int>();
        readonly HashSet<int> parts = new HashSet<int>();
        readonly Dictionary<int, int> teamOf = new Dictionary<int, int>();

        volatile bool stop;
        Thread th;
        int hostPid = 1;
        int memberResourceMask; // MP host-owned only; never read the 1v1 loadout's training flags.
        string hostMatchSt = "idle";
        string hostMode = "elim";
        int hostLives = 3;
        int curMid;
        int benchedMid;
        bool seenHostMpm;
        int curSpawnGen = -1;
        double curYaw;
        bool hasHostSpot;
        double spotX, spotY, spotZ, spotYaw;
        double lastHpm = DefaultHpm;
        int myDeaths, lastKiller, hrN;
        string hrAnim = "-";
        bool myDown, myOut;
        int lastAttackerPid;
        double lastAttackerAt = -999;
        int stickyTargetPid;
        double stickyUntil = -999;
        double lastT;
        // §538 等招放完：房主按 AI 编号报 mpab=<编号>:<替身还挂着攻击技能>:<替身收到的最后一个招式号>（1v1 是 trainBusy=）
        const double ActInfoTimeout = 1.0;     // 房主这么久没报 = 不知道
        double actInfoAt = -999;
        bool actBusy;
        int actEv;
        int lastFireId;                        // 我最近发出去的一招（架势不算）
        double lastFireAt = -999;

        public int Pid { get; private set; }
        public string Name { get; private set; }
        public int Level { set { core.Level = value == LocalAi.DummyLevel ? 1 : value; } }     // §342 木桩只做 1v1，多人房按普通
        public IAiLoad Load { set { if (value is LocalAi.Loadout) core.Load = (LocalAi.Loadout)value; } }
        public Action<int, string> OnState { set; private get; }
        public Action<string> Log { set { core.Log = value; } }

        public MpLocalAi(int pid, string name, string abilitiesFile)
        {
            Pid = pid;
            Name = name ?? ("[AI] AI" + pid);
            abilFile = abilitiesFile;
            core = new LocalAi("", abilitiesFile);
            core.hp = -1;
        }

        public void Start()
        {
            lastT = LocalAi.Now();
            th = AiHost.Thread("mp-ai-" + Pid, Run);
            th.Start();
        }

        public void Stop()
        {
            stop = true;
            try { wake.Set(); } catch (Exception) { }
            if (th != null) th.Join(2000);
        }

        public void SetMeta(int host, ICollection<int> ais)
        {
            lock (mpLock)
            {
                if (host > 0 && host != hostPid) { hostPid = host; memberResourceMask = 0; actInfoAt = -999; }
                aiPids.Clear();
                if (ais != null) foreach (var id in ais) aiPids.Add(id);
            }
        }

        public void RemovePlayer(int pid)
        {
            var deadKeys = new List<string>();
            string prefix = pid + ":";
            lock (mpLock)
            {
                peers.Remove(pid);
                if (pid == hostPid) { memberResourceMask = 0; actInfoAt = -999; }
                foreach (var k in mtdSeen.Keys) if (k.StartsWith(prefix, StringComparison.Ordinal)) deadKeys.Add(k);
                foreach (var k in deadKeys) mtdSeen.Remove(k);
                deadKeys.Clear();
                foreach (var k in mtcSeen.Keys) if (k.StartsWith(prefix, StringComparison.Ordinal)) deadKeys.Add(k);
                foreach (var k in deadKeys) mtcSeen.Remove(k);
                if (stickyTargetPid == pid) stickyTargetPid = 0;
            }
        }

        bool SameTeamLocked(int a, int b)
        {
            int ta, tb;
            return teamOf.TryGetValue(a, out ta) && teamOf.TryGetValue(b, out tb) && ta > 0 && ta == tb;
        }

        static void ParseIntMap(string csv, Dictionary<int, int> dst)
        {
            dst.Clear();
            if (string.IsNullOrEmpty(csv)) return;
            foreach (var part in csv.Split(','))
            {
                var p = part.Split(':');
                int k, v;
                if (p.Length >= 2 && int.TryParse(p[0], out k) && int.TryParse(p[1], out v)) dst[k] = v;
            }
        }

        internal static bool TryMemberResources(string csv, int selfPid, out int mask)
        {
            mask = 0;
            if (string.IsNullOrEmpty(csv)) return true;
            if (csv.Length > 8192) return false;
            var seen = new HashSet<int>();
            int selected = 0;
            foreach (var entry in csv.Split(','))
            {
                var pair = entry.Split(':');
                int pid, value;
                if (pair.Length != 2 || !int.TryParse(pair[0], NumberStyles.None, CultureInfo.InvariantCulture, out pid) || pid <= 0
                    || !int.TryParse(pair[1], NumberStyles.None, CultureInfo.InvariantCulture, out value) || value > 15
                    || !seen.Add(pid) || seen.Count > 256) return false;
                if (pid == selfPid) selected = value;
            }
            mask = selected;
            return true;
        }

        // §538 房主包里没有我这一项（替身没了 / 离得远没在放招 / 旧版模组）= 不知道
        void ReadActInfoLocked(string csv, double now)
        {
            actInfoAt = -999;
            foreach (var entry in csv.Split(','))
            {
                var f = entry.Split(':');
                int p, busy, ev;
                if (f.Length < 3 || !int.TryParse(f[0], out p) || p != Pid || !int.TryParse(f[1], out busy) || !int.TryParse(f[2], out ev)) continue;
                actInfoAt = now; actBusy = busy != 0; actEv = ev;
                return;
            }
        }

        // §538 替身是不是还在放我上一招。刚发出去、替身还没收到的那一招，和不知道时一样按出招时间算：
        // ActWaitMax 秒内当还在放（宁可慢一点，不顶掉慢招；到点照常出，不会卡住）
        bool ActingLocked(double now)
        {
            bool recent = now - lastFireAt < LocalAi.ActWaitMax;
            if (now - actInfoAt > ActInfoTimeout) return recent;
            return actBusy || (actEv < lastFireId && recent);
        }

        void NoteFiredLocked(double now)
        {
            foreach (var e in core.events)
                if (e.T <= now && e.Id > lastFireId && e.Name.IndexOf("_Stance", StringComparison.Ordinal) < 0) { lastFireId = e.Id; lastFireAt = e.T; }
        }

        void ResetForNewMatchLocked(int newMid)
        {
            curMid = newMid;
            benchedMid = 0;
            curSpawnGen = -1;
            mtdSeen.Clear();
            mtcSeen.Clear();
            myDeaths = 0;
            lastKiller = 0;
            hrN = 0;
            hrAnim = "-";
            myDown = false;
            myOut = false;
            lastAttackerPid = 0;
            lastAttackerAt = -999;
            stickyTargetPid = 0;
            stickyUntil = -999;
            core.hp = lastHpm > 0 ? lastHpm : DefaultHpm;
            core.medLeft = core.Load.Potions;
            core.combo.Clear();
            core.events.Clear();
        }

        public void FeedPacket(int pid, string body)
        {
            if (pid <= 0 || pid == Pid || string.IsNullOrEmpty(body)) return;
            var kv = AiKv.Parse(body);
            double now = LocalAi.Now();
            bool urgent = false;
            lock (mpLock)
            {
                PeerSnapshot snap;
                if (!peers.TryGetValue(pid, out snap)) { snap = new PeerSnapshot { Pid = pid }; peers[pid] = snap; }
                snap.Kv = kv;
                snap.LastRx = now;

                if (pid == hostPid)
                {
                    int resourceMask;
                    memberResourceMask = TryMemberResources(LocalAi.Get(kv, "trainMembers"), Pid, out resourceMask) ? resourceMask : 0;
                    double hm = LocalAi.Num(kv, "hpm", 0);
                    if (hm > 0) lastHpm = hm;
                    string mpm = LocalAi.Get(kv, "mpm");
                    if (mpm.Length > 0)
                    {
                        var mp = mpm.Split(':');
                        if (mp.Length >= 1 && mp[0].Length > 0) hostMatchSt = mp[0];
                        int newMid;
                        if (mp.Length >= 2 && int.TryParse(mp[1], out newMid) && newMid > 0 && newMid != curMid) ResetForNewMatchLocked(newMid);
                        int lv;
                        if (mp.Length >= 3 && int.TryParse(mp[2], out lv) && lv > 0) hostLives = lv;
                        parts.Clear();
                        if (mp.Length >= 6 && mp[5].Length > 0)
                        {
                            foreach (var ps in mp[5].Split(',')) { int pId; if (int.TryParse(ps, out pId) && pId > 0) parts.Add(pId); }
                        }
                        if (hostMatchSt == "idle") benchedMid = 0;
                        else if (!seenHostMpm && curMid > 0) benchedMid = curMid;
                        seenHostMpm = true;
                    }
                    else
                    {
                        // §326 复测 1：房主只在对局里发 mpm=（MP.wire），没有 = 对局外。以前没有这一支，补进来的 AI 收不到 idle、
                        // 一直带着 mwo=1（benched），房主下一局开局按 §318 把它当"只看不上场"排掉
                        hostMatchSt = "idle";
                        parts.Clear();
                        benchedMid = 0;
                    }
                    string mpx = LocalAi.Get(kv, "mpx");
                    if (mpx.Length > 0)
                    {
                        var xp = mpx.Split(':');
                        if (xp.Length >= 1 && xp[0].Length > 0) hostMode = xp[0];
                    }
                    if (kv.ContainsKey("mpt")) ParseIntMap(LocalAi.Get(kv, "mpt"), teamOf);
                    ReadActInfoLocked(LocalAi.Get(kv, "mpab"), now);

                    // §335 AI 打 AI：房主游戏里看到的 mta=<出手 AI>:<挨打 AI>:<段>:<累计>，只认打我、出手的是别的 AI、不同队的
                    string mta = LocalAi.Get(kv, "mta");
                    if (mta.Length > 0)
                    {
                        foreach (var item in mta.Split(','))
                        {
                            var f = item.Split(':');
                            int apid, vpid; double cum;
                            if (f.Length >= 4 && int.TryParse(f[0], out apid) && int.TryParse(f[1], out vpid) && vpid == Pid && apid != Pid
                                && aiPids.Contains(apid) && !SameTeamLocked(apid, Pid) && f[2].Length > 0
                                && double.TryParse(f[3], NumberStyles.Float, CultureInfo.InvariantCulture, out cum))
                            {
                                ApplyCumulativeDamageLocked(apid, "a" + f[2], cum, now, out urgent);
                            }
                        }
                    }

                    string mpai = LocalAi.Get(kv, "mpai");
                    if (mpai.Length > 0)
                    {
                        foreach (var seg in mpai.Split(','))
                        {
                            var f = seg.Split(':');
                            int apid, egen; double ax, ay, az, ayaw;
                            if (f.Length >= 7 && int.TryParse(f[0], out apid) && apid == Pid
                                && int.TryParse(f[2], out egen)
                                && double.TryParse(f[3], NumberStyles.Float, CultureInfo.InvariantCulture, out ax)
                                && double.TryParse(f[4], NumberStyles.Float, CultureInfo.InvariantCulture, out ay)
                                && double.TryParse(f[5], NumberStyles.Float, CultureInfo.InvariantCulture, out az)
                                && double.TryParse(f[6], NumberStyles.Float, CultureInfo.InvariantCulture, out ayaw))
                            {
                                string est = f[1];
                                benchedMid = 0;
                                hasHostSpot = true;
                                spotX = ax; spotY = ay; spotZ = az; spotYaw = ayaw;
                                if (egen != curSpawnGen)
                                {
                                    curSpawnGen = egen;
                                    core.fpos = new[] { ax, ay };
                                    core.holdZ = az;
                                    curYaw = ayaw;
                                    if (est == "cd" || est == "fight")
                                    {
                                        myDown = false; myOut = false;
                                        core.hp = lastHpm > 0 ? lastHpm : DefaultHpm;
                                        core.medLeft = core.Load.Potions;
                                        core.combo.Clear();
                                        core.events.Clear();
                                    }
                                    if (est == "cd")
                                    {
                                        myDeaths = 0; lastKiller = 0; hrN = 0; hrAnim = "-"; mtdSeen.Clear(); mtcSeen.Clear();
                                        lastAttackerPid = 0; lastAttackerAt = -999;
                                    }
                                }
                                if (est == "out") { myOut = true; myDown = true; }
                                else if (est == "down") { myDown = true; }
                                break;
                            }
                        }
                    }
                }

                // 处理伤害上报（仅认非同队真人玩家对我发来的 mtd= / mtc=；按 (攻击者, 招式号) 累计扣差值）
                if (!aiPids.Contains(pid) && !SameTeamLocked(pid, Pid))
                {
                    bool hadMtd = false;
                    string mtd = LocalAi.Get(kv, "mtd");
                    if (mtd.Length > 0)
                    {
                        foreach (var item in mtd.Split(','))
                        {
                            var f = item.Split(':');
                            int tpid; double cum;
                            if (f.Length >= 3 && int.TryParse(f[0], out tpid) && tpid == Pid && f[1].Length > 0
                                && double.TryParse(f[2], NumberStyles.Float, CultureInfo.InvariantCulture, out cum))
                            {
                                hadMtd = true;
                                ApplyCumulativeDamageLocked(pid, f[1], cum, now, out urgent);
                            }
                        }
                    }
                    string mtc = LocalAi.Get(kv, "mtc");
                    if (mtc.Length > 0)
                    {
                        foreach (var item in mtc.Split(','))
                        {
                            var f = item.Split(':');
                            int tpid, cnt;
                            if (f.Length >= 3 && int.TryParse(f[0], out tpid) && tpid == Pid && f[1].Length > 0 && int.TryParse(f[2], out cnt))
                            {
                                string k = pid + ":" + f[1];
                                if (hadMtd && mtdSeen.ContainsKey(k)) continue;
                                int prev = 0;
                                mtcSeen.TryGetValue(k, out prev);
                                if (cnt > prev)
                                {
                                    mtcSeen[k] = cnt;
                                    double prevDmg = 0;
                                    mtdSeen.TryGetValue(k, out prevDmg);
                                    if (prevDmg <= 0.001)
                                    {
                                        double estDmg = (cnt - prev) * FallbackDmg;
                                        ApplyDamageDeltaLocked(pid, estDmg, now, out urgent);
                                    }
                                }
                            }
                        }
                    }
                }
            }
            if (urgent) { try { wake.Set(); } catch (Exception) { } }
        }

        void ApplyCumulativeDamageLocked(int attackerPid, string moveId, double cumDmg, double now, out bool fatal)
        {
            fatal = false;
            string k = attackerPid + ":" + moveId;
            double prev = 0;
            mtdSeen.TryGetValue(k, out prev);
            double delta = cumDmg - prev;
            if (delta <= 0.001) return;
            mtdSeen[k] = cumDmg;
            ApplyDamageDeltaLocked(attackerPid, delta, now, out fatal);
        }

        static string PickHitMontage(string fam, int seqN, bool heavy)
        {
            string side = (seqN % 2 == 0) ? "L" : "R";
            if (heavy) return "Hun_LongBlade_Hit_Middle_F_" + side + "_Montage";
            string blade = (fam == "Long" || fam == "ChiRen") ? "Hun_LongBlade" : "Hun_TangBlade";
            return blade + "_Hit_Light_F_" + side + "_Montage";
        }

        void ApplyDamageDeltaLocked(int attackerPid, double delta, double now, out bool fatal)
        {
            fatal = false;
            if (delta <= 0.001) return;
            lastAttackerPid = attackerPid;
            lastAttackerAt = now;
            if (hostMatchSt != "fight" || myDown || myOut) return;
            double hpmRef = lastHpm > 0 ? lastHpm : DefaultHpm;
            if (core.hp < 0) core.hp = hpmRef;
            core.hp = (memberResourceMask & 1) != 0 ? hpmRef : Math.Max(0, core.hp - delta);
            if (core.hp <= 0)
            {
                fatal = true;
                myDown = true;
                myDeaths++;
                myOut = (hostMode != "score" && hostLives > 0 && myDeaths >= hostLives);
                int killer = (lastAttackerPid > 0 && (now - lastAttackerAt) <= KillerWindow && !SameTeamLocked(lastAttackerPid, Pid))
                    ? lastAttackerPid : 0;
                lastKiller = killer;
                core.combo.Clear();
                core.events.Clear();
                if (core.Log != null)
                    core.Log(AiHost.T("多人 AI #" + Pid + " 倒地（击倒者=" + killer + "，死亡=" + myDeaths + "）",
                                 "MP AI #" + Pid + " down (killer=" + killer + ", deaths=" + myDeaths + ")"));
            }
            else
            {
                hrN++;
                hrAnim = PickHitMontage(core.Load != null ? core.Load.Fam : "Double", hrN, delta >= hpmRef * 0.15);
                core.combo.Clear();
            }
        }

        static bool IsTargetAlive(Dictionary<string, string> kv)
        {
            if (kv == null) return false;
            if (LocalAi.Get(kv, "mwo") == "1") return false;
            var mpd = LocalAi.Get(kv, "mpd").Split(':');
            if (mpd.Length >= 3 && mpd[2] == "1") return false;
            double hp = LocalAi.Num(kv, "hp", -1);
            if (kv.ContainsKey("hp") && hp <= 0) return false;
            return kv.ContainsKey("x") && kv.ContainsKey("y");
        }

        // §335 离 (x, y) 最近、还在发包的真人的高度；没有就用房主的；都没有就用 fallback
        double HumanZLocked(double x, double y, double now, PeerSnapshot hostSnap, double fallback)
        {
            double best = double.NaN, bestD2 = double.MaxValue;
            foreach (var c in peers.Values)
            {
                if (c.Pid == Pid || aiPids.Contains(c.Pid) || c.Kv == null || now - c.LastRx > AliveTimeout) continue;
                if (!c.Kv.ContainsKey("z") || !c.Kv.ContainsKey("x")) continue;
                double cx = LocalAi.Num(c.Kv, "x", 0), cy = LocalAi.Num(c.Kv, "y", 0);
                double d2 = (cx - x) * (cx - x) + (cy - y) * (cy - y);
                if (d2 < bestD2) { bestD2 = d2; best = LocalAi.Num(c.Kv, "z", fallback); }
            }
            if (!double.IsNaN(best)) return best;
            if (hostSnap != null && hostSnap.Kv != null && hostSnap.Kv.ContainsKey("z")) return LocalAi.Num(hostSnap.Kv, "z", fallback);
            return fallback;
        }

        PeerSnapshot PickTargetLocked(double now)
        {
            if (hostMatchSt != "fight" || myDown || myOut) { stickyTargetPid = 0; return null; }
            double myX = core.fpos != null ? core.fpos[0] : spotX;
            double myY = core.fpos != null ? core.fpos[1] : spotY;
            PeerSnapshot sticky = null;
            PeerSnapshot best = null;
            double bestD2 = double.MaxValue;
            foreach (var c in peers.Values)
            {
                // §335 别的队的 AI 也算目标（以前只打真人：只有一个真人时队友 AI 站着不动、两个不同队的敌方 AI 都只打真人）
                if (c.Pid == Pid) continue;
                if (now - c.LastRx > AliveTimeout) continue;
                if (parts.Count > 0 && !parts.Contains(c.Pid)) continue;
                if (SameTeamLocked(c.Pid, Pid)) continue;
                if (!IsTargetAlive(c.Kv)) continue;
                if (c.Pid == stickyTargetPid && now < stickyUntil) sticky = c;
                double cx = LocalAi.Num(c.Kv, "x", 0), cy = LocalAi.Num(c.Kv, "y", 0);
                double d2 = (cx - myX) * (cx - myX) + (cy - myY) * (cy - myY);
                if (d2 < bestD2) { bestD2 = d2; best = c; }
            }
            if (sticky != null) return sticky;
            if (best != null) { stickyTargetPid = best.Pid; stickyUntil = now + StickySec; }
            else stickyTargetPid = 0;
            return best;
        }

        string StepOnce(string abilText)
        {
            double tnow = LocalAi.Now();
            double dt = Math.Min(Math.Max(0.001, tnow - lastT), 0.2);
            lastT = tnow;
            lock (mpLock)
            {
                PeerSnapshot hostSnap;
                peers.TryGetValue(hostPid, out hostSnap);
                if (hostSnap == null || tnow - hostSnap.LastRx > AliveTimeout) memberResourceMask = 0;
                var tgt = PickTargetLocked(tnow);
                var refKv = tgt != null ? tgt.Kv : (hostSnap != null && hostSnap.Kv != null ? hostSnap.Kv : new Dictionary<string, string>());

                double px = LocalAi.Num(refKv, "x", spotX);
                double py = LocalAi.Num(refKv, "y", spotY);
                double pz = LocalAi.Num(refKv, "z", spotZ);
                // §335 目标是别的 AI 时，它的高度也是抄来的（不是真地面）：AI 互相抄会一直停在出生点高度，客机替身落地又被拉回、上下跳
                //（优化会话 20:10 实测"差太远直接放过去"一秒几十次）。改用离目标最近的真人的高度（真人报的是游戏里真的地面），没有就用房主的
                if (tgt != null && aiPids.Contains(tgt.Pid)) pz = HumanZLocked(px, py, tnow, hostSnap, pz);
                double yaw = LocalAi.Num(refKv, "yaw", spotYaw);

                bool benched = (hostMatchSt != "idle" && ((parts.Count > 0 && !parts.Contains(Pid)) || (benchedMid > 0 && benchedMid == curMid)));
                bool hold = (hostMatchSt == "cd") || myDown || myOut || benched || (hostMatchSt == "fight" && tgt == null);
                double[] spot = null;
                if (hasHostSpot && (hostMatchSt == "cd" || core.fpos == null))
                    spot = new[] { spotX, spotY, spotZ };
                else if (core.fpos == null && !refKv.ContainsKey("x"))
                    spot = new[] { spotX, spotY, spotZ };

                double vx, vy, holdZ;
                if (hold && core.fpos != null)
                {
                    // 站着不动：用站点高度；没有站点高度时定在上一次发出去的高度（别跟着目标上下）
                    vx = 0; vy = 0;
                    holdZ = !double.IsNaN(core.holdZ) ? core.holdZ : (!double.IsNaN(lastZOut) ? lastZOut : pz);
                }
                else
                {
                    core.StepApproach(dt, px, py, yaw, spot, hold, out vx, out vy, out holdZ);
                    // §326.4 复测：以前站点高度设上以后一直沿用（这里还会把它补回 holdZ），AI 走到地势低的地方发出去的高度还是出生点的，
                    // 客机替身落到地面又被"跟网络位置"拉回去，上下跳（优化会话 14:43 双开实测，z 20 ↔ -335）。
                    // 改成照 1v1：只有站在站点上（StepApproach 给了站点高度）才用它，一走动就跟目标的高度，站点高度作废
                    if (!double.IsNaN(holdZ)) core.holdZ = holdZ;
                    else core.holdZ = double.NaN;
                    if (spot != null && hostMatchSt == "cd") curYaw = spotYaw;
                }
                double x = core.fpos[0], y = core.fpos[1];
                double face = (tgt != null) ? (Math.Atan2(py - y, px - x) * 180 / Math.PI)
                    : (hostMatchSt == "cd" && hasHostSpot ? spotYaw : curYaw);
                curYaw = face;

                core.seq++;
                double hpm = LocalAi.Num(refKv, "hpm", lastHpm > 0 ? lastHpm : DefaultHpm);
                if (hpm <= 0) hpm = DefaultHpm;
                lastHpm = hpm;
                double shm = LocalAi.Num(refKv, "shm", DefaultShm);
                if (shm <= 0) shm = DefaultShm;
                core.sh = (memberResourceMask & 2) != 0 || core.sh < 0 ? shm : Math.Min(shm, core.sh + 150 * dt);
                var ld = core.Load;
                if ((memberResourceMask & 1) != 0 && !myDown && !myOut) core.hp = hpm;
                if (core.hp < 0 || hostMatchSt == "idle" || hostMatchSt == "cd")
                {
                    core.hp = hpm;
                    core.medLeft = ld.Potions;
                }

                string wcs;
                core.SyncWeaponAndEdge(ld, refKv, abilText, out wcs);
                bool hasTgt = (hostMatchSt == "fight" && tgt != null && !myDown && !myOut && !benched);
                bool near = hasTgt && Math.Sqrt((px - x) * (px - x) + (py - y) * (py - y)) <= LocalAi.Reach;
                double hopH, hopV;
                // §538 和 1v1 同一套节奏：等替身上一招放完（§507）、按木桩的出招项一套一套出（§509）
                if (hold || !hasTgt) core.actSince = -1;     // 没在打：上次等到一半的时间作废
                string evStr = core.AdvanceCombat(tnow, hold, near, hasTgt, hasTgt, hostMatchSt, LocalAi.Get(refKv, "medok"), hpm, ld, out hopH, out hopV, ActingLocked(tnow), abilText);
                NoteFiredLocked(tnow);

                double zOut = (double.IsNaN(holdZ) ? pz : holdZ) + hopH;
                lastZOut = zOut - hopH;
                int mpdSt = myOut ? 2 : (myDown ? 1 : 0);
                string body = core.BuildPacketBody(refKv, x, y, zOut, face, vx, vy, ld, evStr, hpm, "", (myDown || myOut) ? 1 : 0, shm, hopV, wcs);
                var sb = new StringBuilder(body);
                sb.Append("nm=").Append(Name).Append('\n');
                sb.Append("mt3=1\n");
                sb.Append("trainAiHp=").Append((memberResourceMask & 1) != 0 ? 1 : 0).Append('\n');
                sb.Append("trainAiChi=").Append((memberResourceMask & 2) != 0 ? 1 : 0).Append('\n');
                // §335 我在打谁（游戏里替身照它对准出招；以前游戏猜，猜的时候不算 AI，队友 AI 没候选就对着真人砍）
                sb.Append("atg=").Append(hasTgt && tgt != null ? tgt.Pid : 0).Append('\n');
                sb.Append("hr=").Append(hrN).Append(':').Append(hrAnim).Append('\n');
                if (benched) sb.Append("mwo=1\n");
                sb.Append("mpd=").Append(curMid).Append(':').Append(myDeaths).Append(':').Append(mpdSt).Append('\n');
                sb.Append("mpk=").Append(curMid).Append(':').Append(myDeaths).Append(':').Append(lastKiller).Append('\n');
                return sb.ToString();
            }
        }

        void Run()
        {
            string abilText = LocalAi.ReadAbilText(abilFile, core.Log);
            while (!stop)
            {
                try
                {
                    string body = StepOnce(abilText);
                    var cb = OnState;
                    if (cb != null && !string.IsNullOrEmpty(body)) cb(Pid, body);
                }
                catch (Exception ex)
                {
                    if (core.Log != null) core.Log("MP AI #" + Pid + ": " + ex.Message);
                }
                wake.WaitOne((int)(1000.0 / Hz));
            }
        }
    }

    // F5：编进联机程序时把影之刃零的本地 AI 登记给基底（fornet/lobby/LocalAiApi.cs）
    // 4net 0.5：AI 插件把自己登记给插件 SDK（fornet/lobby/aiplugin/AiPluginSdk.cs），SDK 的导出再交给联机程序
    static partial class AiPluginEntry
    {
        static partial void Register(ref ILocalAiImpl impl) { impl = new PbzLocalAi(); }
    }

    sealed class PbzLocalAi : ILocalAiImpl
    {
        // 技能表：插件和它放在同一个适配目录（games\pbz\）；在仓库里跑测试时退回 mod\PBZ_MP\Scripts\
        static string FindAbilitiesPath()
        {
            var abil = Path.Combine(AiHost.PluginDir, "pbz_abilities.lua");
            if (!File.Exists(abil)) abil = Path.Combine(AiHost.PluginDir, "..", "..", "Scripts", "pbz_abilities.lua");     // 开发仓库：插件在 mod\PBZ_MP\games\pbz，源文件在 mod\PBZ_MP\Scripts
            if (!File.Exists(abil)) abil = Path.Combine(AiHost.BaseDir, "games", "pbz", "pbz_abilities.lua");
            if (!File.Exists(abil)) abil = Path.Combine(AiHost.BaseDir, "Scripts", "pbz_abilities.lua");
            if (!File.Exists(abil)) abil = Path.Combine(AiHost.BaseDir, "..", "..", "mod", "PBZ_MP", "Scripts", "pbz_abilities.lua");
            if (!File.Exists(abil)) abil = Path.Combine(AiHost.BaseDir, "..", "mod", "PBZ_MP", "Scripts", "pbz_abilities.lua");
            return abil;
        }
        public int LevelCount { get { return LocalAi.Levels.Length; } }
        public string LevelName(int i) { return LocalAi.LevelName(i); }
        public IAiLoad NewLoad() { return new LocalAi.Loadout(); }
        public ILocalAi Create(string aiDir, int level, IAiLoad load, string backFrom)
        {
            return new LocalAi(aiDir, FindAbilitiesPath()) { Level = level, Load = (LocalAi.Loadout)load.Clone(), BackFrom = backFrom };
        }
        public IMpAiBot CreateMp(int pid, string name, int level, IAiLoad load)
        {
            return new MpLocalAi(pid, name, FindAbilitiesPath()) { Level = level, Load = load != null ? load.Clone() : NewLoad() };
        }
        public string[] SetupLogPrefixes() { return new[] { AiHost.T("AI：武器 ", "AI: weapon "), AiHost.T("AI：影之武装 ", "AI: Phantom Edge "), AiHost.T("AI：读不到 ", "AI: can't read ") }; }
    }
}
