// LocalAi.cs 拆出来的部分（拆分大文件，docs/SPLIT_FILES.md）：代码原样搬过来，没改。
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace ForNet
{
    class LocalAi : ILocalAi
    {
        const string D = "GA_Hun_Double_";
        // 替身靠 wc= 换上双刃（绝影）；不发的话替身拿的是复制你的武器，双刃的招放不出（v0.23.4）
        const string WC = "/PBZCombatAsset/ActorData/Players/Hun/Weapon/Double/Weapon_Hun_JueYing.Weapon_Hun_JueYing";
        // §335.1 停在目标前 1.8 米、3 米内才出招（以前 4 米停、6 米内就出招：替身关了根运动不往前冲，用户 11-15 "隔着很远就在打、没走到面前"）
        internal const double Dist = 180, Reach = 300;
        const double Walk = 500, JumpDist = 3000, Hz = 30;
        const double ResDmg = 400, ResDelay = 0.4;                        // 你砍中它一刀扣 400；回报晚 0.4 秒（刀落下才判定）
        const double TouchWait = 1.5, TouchDelay = 0.1;                   // §107 等你的刀碰到它最多 1.5 秒，没碰到 = 落空；碰到后 0.1 秒回报
        const double DmgWait = 0.5;                                       // §115 中招后等模组 td= 报伤害最多 0.5 秒，还没有就按 400
        // §350 你的召唤（绝影分身 / 召唤类影之武装）：召出来的东西过一两秒才开打、断断续续打十几秒。召唤招最多等 SummonTouchWait 秒碰到，
        // 碰到过以后 SummonKeep 秒内还有 td= 就一直接着记（普通招 3 秒没动静就丢）
        const double SummonTouchWait = 8.0, SummonKeep = 20.0;
        // §382 召唤招 8 秒没碰到先报落空，但不算完：之后 SummonKeep 秒内碰到照样改判中招（同 §351）。
        // 放完分身我接着连砍，分身前几秒打的都记在我那几刀上（模组 TOUCH.srcId：我刚出的刀优先），分身这一招 8 秒里一下没碰到；
        // 以前判了落空 3 秒就丢，我停手后分身再打的那些（记回分身这一招）找不到结果 = 没伤害（玩家日志 mp_probe (30).log 16:21:00–16:21:20）
        // §351 起手长的招（紫冥剑大招 C_C 放出后 2–4 秒才开始打到，用户 11-16"紫冥剑大招没伤害"）：TouchWait 一过先报落空，
        // 之后 LateTouch 秒内这招又碰到 / 报了伤害 → 同一个结果号改判（模组那边走"追加命中"，0.34.1 起的模组不用改）。以前判了落空就再也不看
        const double LateTouch = 6.0;
        // §388 紫冥剑收尾招（ABB / BBB / AAAAA / AABB / AAABB）：收尾刀放完 0.3–2 秒，肩上的飞剑才射出去打到替身。
        // 以前和普通招一样 1.5 秒（或 act= 放完）就判落空，落空和飞剑到同一秒 —— 玩家日志 10:59:40 #1652 / 10:59:49 #1657 的 BBB
        // 先报"落空"再"追加命中"；这就是"重攻击大多数打不中"看到的那些行。收尾招等 SwordTouchWait 秒再判，
        // 判了落空也留 SummonKeep 秒，飞剑晚到照样改判中招（模组那边 tc= 记回收尾招，§388）
        const double SwordTouchWait = 3.0;
        static readonly HashSet<string> SwordCast = new HashSet<string> {
            "GA_Hun_ZiMingJian_New_ABB_C", "GA_Hun_ZiMingJian_New_BBB_C", "GA_Hun_ZiMingJian_New_AAAAA_C",
            "GA_Hun_ZiMingJian_New_AABB_C", "GA_Hun_ZiMingJian_New_AAABB_C" };
        // §352 模组发了 act=（你还在放的攻击招）：这招放完还没碰到才判落空（同真人那边替身还在播就接着等），最多 ActMax 秒；
        // 没有 act= 的旧版模组照旧 TouchWait。pst=1（替身在你游戏里挨打 / 倒地 / 冻住）：AI 停手、不喝药、放下架势、这段时间防不了
        const double ActMax = 8.0;
        // §353 模组发了 psq=（替身在你游戏里的实际杀气）：AI 的杀气就用它（挨打掉、放技能花、打中涨，都是游戏自己算的），
        // 不再自己每秒回 150、不再按格挡扣；杀气不到 SkillSh 不放技能（武器技 / 招式技能，影之武装花的是暗源不受影响）。
        // 包里带 sqp=1 告诉模组"交手中别再把替身杀气补满"，杀气打空了替身在你游戏里真的破防（AI 那段时间停手，§352 pst=）
        const double SkillSh = 120;
        const double AiAir = 0.15, HopVz = 750, HopG = 1800, HopLead = 0.25;

        static readonly string[][] Combos = {
            new[] { D + "A_C", D + "AA_C", D + "AAA_C" }, new[] { D + "A_C", D + "AA_C", D + "AAA_C", D + "AAAA_C" },
            new[] { D + "B_C", D + "BB_C" }, new[] { D + "A_C", D + "AB_C" }, new[] { D + "B_Dash_C" }, new[] { D + "SWT_C" },
            new[] { D + "A_C", D + "AA_C" } };
        static readonly string[][] Skills = {
            new[] { D + "JueYing_C_C" }, new[] { D + "Buff_C" }, new[] { D + "C_C" },
            new[] { D + "A_Draw_C" }, new[] { D + "B_Draw_C" }, new[] { D + "ATB_C", D + "ATBB_C", D + "ATBBB_C" },
            new[] { D + "BTA_C" }, new[] { D + "A_DashDraw_Short_C" }, new[] { D + "B_DashDraw_C" },
            new[] { D + "A_Snap_C" }, new[] { D + "B_Snap_C" } };
        static readonly string[][] AirCombos = {
            new[] { D + "Air_A_C" }, new[] { D + "Air_B_C" }, new[] { D + "Air_A_Draw_C" }, new[] { D + "Air_A_C", "GA_Hun_Air_Double_AA_C" } };

        // 和 main.lua 的 isAttackAbility 一样（v0.23.4 排除法）
        static readonly string[] NotAttackFam = { "AdvancedDash", "SpecialDash", "StanceDash", "SEx", "SEd", "AEx", "AEd", "BEx", "BEd", "BDEx", "BDEd" };
        static readonly string[] NotAttackPart = { "Passive", "Stance", "Buff", "Drink", "Jump", "Sprint", "Run", "Walk", "ChangeArmed", "BreakEscape",
            "Execution", "UnArmed", "ToZui", "OutZui", "Summon", "Clone", "Reborn", "Deflect", "Dodge", "Switch", "Tutorial", "_UI", "GEd", "GEx", "_Base" };
        static readonly string[] EdgeSkip = { "Passive", "Execution", "Base", "Tutorial", "_UI_", "UpRun" };
        static readonly Regex HunRe = new Regex(@"^GA_Hun_([A-Za-z0-9]+)_(.+)_C$");

        // 难度（用户 2026-11-05："AI 模式分难度三档，通过攻击频率、精防频率之类的参数调整"）。普通 = fake_remote.py 的默认值
        public class Lv
        {
            public string Zh, En;
            public double Gap, Chain;              // 两套招之间停顿的倍率；一套里每一下间隔的倍率（越小越凶）
            public int Hit, Parry, Block;          // 你的刀的结果权重（中招 / 精防 / 普通防御）
            public double StanceP, GuardParry;     // 打完一套举架势的概率；举着架势时精防（其余普防）的概率
            public double StunEscape;              // §508 替身受击硬直里（AI 自己回报过中招）这一刀照常按难度掷的概率（高难度连招不会一路吃满）
            public bool Dummy;                     // §342 测伤木桩：不动、不出招、不防、不喝药、不死（空血回满），默认不带饰品
        }
        public static readonly Lv[] Levels = {
            new Lv { Zh = "简单", En = "Easy",   Gap = 1.7,  Chain = 1.3,  Hit = 80, Parry = 5,  Block = 15, StanceP = 0.1,  GuardParry = 0.3, StunEscape = 0 },
            new Lv { Zh = "普通", En = "Normal", Gap = 1.0,  Chain = 1.0,  Hit = 60, Parry = 20, Block = 20, StanceP = 0.3,  GuardParry = 0.5, StunEscape = 0.1 },
            new Lv { Zh = "困难", En = "Hard",   Gap = 0.55, Chain = 0.85, Hit = 35, Parry = 40, Block = 25, StanceP = 0.45, GuardParry = 0.7, StunEscape = 0.3 },
            // §342 测伤木桩（用户 11-16，0.34.1）：只在 1v1 本地 AI 用；多人房的 AI 选到它按普通（MpLocalAi.Level）
            new Lv { Zh = "木桩", En = "Dummy",  Gap = 1.0,  Chain = 1.0,  Hit = 100, Parry = 0, Block = 0, StanceP = 0,  GuardParry = 0, Dummy = true },
            new Lv { Zh = "4级难度", En = "Level 4", Gap = 0.40, Chain = 0.75, Hit = 18, Parry = 52, Block = 30, StanceP = 0.60, GuardParry = 0.82, StunEscape = 0.5 },
            new Lv { Zh = "5级难度", En = "Level 5", Gap = 0.25, Chain = 0.65, Hit = 3, Parry = 65, Block = 32, StanceP = 0.75, GuardParry = 0.92, StunEscape = 0.7 } };
        public const int DummyLevel = 3;
        internal static Lv LevelOf(int i) { return Levels[Math.Max(0, Math.Min(Levels.Length - 1, i))]; }
        public static string LevelName(int i) { var l = LevelOf(i); return AiHost.T(l.Zh, l.En); }

        // §114 AI 装备（面板"AI 装备…"，netcfg.txt 的 aiw= / aie= / aio= / aimed= / aiacc=）。整个对象一起换（Load = new …），Run 线程下一帧用新的
        public class Loadout : IAiLoad
        {
            public string Fam = "Double", Wc = WC;   // 武器：招式族（GA_Hun_<族>_*）+ 武器配置路径（状态包 w= / wc=）
            public string Edge = "";                 // 影之武装配置路径（wcs=）；空 = 照抄你装的
            public string Outfit = "";               // 皮肤行名（of=）；空 = 不发（替身穿本机的外观）
            public int Potions = 0;                  // 一回合能喝几次药（自己回血 + 发 med= 播喝药动作）；0 = 不喝
            public string Acc = null;                // 饰品被动（逗号分隔的 GA 名）；null = 不发 pas=（替身带的是本机的天赋 / 饰品），"" = 不带饰品
            // §354 AI 跟随你（玩家反馈 11-16："AI 会自动瞬移到我脸上"，木桩测攻击距离 / 对战练习拉开身位打远程都要能关）：
            // 开（默认）= 照旧走到你面前、离你超过 30 米瞬移到你面前；关 = 原地不动、不瞬移（第一次出现 / 换图 / 回合开战点照旧摆）。存 netcfg aifol=
            public bool Follow = true;
            public Dictionary<string, string> Training = TrainingDefaults();
            static Dictionary<string, string> TrainingDefaults()
            {
                // §456 木桩新增：trainUlt = 精纯杀气（inf / 3 / 2 / 1），trainSp = 暗源（inf / 6 / 3 / 2 / 1）；模组按它给替身补 / 每回合定数
                // §462（用户 11-29）：每项默认 = 面板上的第一档：杀气 脱战回杀气、精纯杀气 清空（0）、暗源 3 个
                // 12-06（用户）：自动归位默认改 开、连续执行默认改 关（面板 base_training_ui.lua U.DEFAULTS 同步）
                return new Dictionary<string, string> { { "trainAction", "none" }, { "trainGuard", "none" }, { "trainDodge", "0" }, { "trainInterval", "2" }, { "trainRepeat", "0" }, { "trainReturn", "1" }, { "trainHpRegen", "1" }, { "trainChi", "refill" }, { "trainAiHp", "0" }, { "trainAiChi", "0" }, { "trainUlt", "0" }, { "trainSp", "3" },
                    // §475（用户 11-30）按键时长（每一下按住多久再松，0.2–5 秒）+ 每个轻重连段的按键间隔（松开上一下到按下一下，0.2–1.5 秒）
                    { "trainHold", HoldDefault }, { "trainGapLH", GapDefault }, { "trainGapLLH", GapDefault }, { "trainGapLLLH", GapDefault }, { "trainGapLLLLH", GapDefault },
                    { "trainGapLHH", GapDefault }, { "trainGapHL", GapDefault }, { "trainGapHLL", GapDefault }, { "trainGapHLLL", GapDefault }, { "trainGapHLLLL", GapDefault } };
            }
            // §475 默认：按键时长 0.2 秒（最短，和以前"点一下"最接近）；按键间隔 0.7 秒（+ 0.2 秒按键时长 = 两下按键相隔 0.9 秒，和以前写死的一样）
            public const string HoldDefault = "0.2", GapDefault = "0.7";
            public const double HoldMin = 0.2, HoldMax = 5.0, GapMin = 0.2, GapMax = 1.5;
            // §475 旧存档 / 旧面板的"按住"出招项：换成对应的出招项 + 按键时长 1.5 秒（以前按住写死 1.5 秒）
            public static readonly Dictionary<string, string> LegacyHold = new Dictionary<string, string> {
                { "light_hold", "light" }, { "heavy_hold", "heavy" }, { "special_hold", "special" },
                { "edge_hold", "edge" }, { "edge_sp_hold", "edge_sp" }, { "ult_hold", "ult" } };
            static bool Tenth(string v, double lo, double hi, out string norm)
            {
                double n; norm = null;
                if (!double.TryParse(v, NumberStyles.Float, CultureInfo.InvariantCulture, out n) || double.IsNaN(n) || double.IsInfinity(n)) return false;
                n = Math.Round(Math.Max(lo, Math.Min(hi, n)), 1);
                norm = n.ToString("0.#", CultureInfo.InvariantCulture);
                return true;
            }
            // 连段出招项 → 它的按键间隔键（trainGapLH …）；不是这 9 个连段返回 null
            public static string GapKey(string action)
            {
                switch (action)
                {
                    case "lh": case "llh": case "lllh": case "llllh": case "lhh": case "hl": case "hll": case "hlll": case "hllll": return "trainGap" + action.ToUpperInvariant();
                }
                return null;
            }
            public double Num(string key) { return double.Parse(Training[key], CultureInfo.InvariantCulture); }
            public string Train(string key) { return Training[key]; }
            // §456 重复间隔 0.2–8 秒（以前 0.1–30 的档位表撤了）；旧存档里超出范围的值按边界收，不再整条拒掉
            public const double IntervalMin = 0.2, IntervalMax = 8.0;
            public bool SetTraining(string k, string v)
            {
                if (!Training.ContainsKey(k)) return false;
                double n;
                string legacy;
                if (k == "trainAction" && v != null && LegacyHold.TryGetValue(v, out legacy)) { Training["trainHold"] = "1.5"; v = legacy; }
                if (k == "trainAction") { if (Array.IndexOf(TrainingActions, v) < 0) return false; }
                else if (k == "trainHold") { if (!Tenth(v, HoldMin, HoldMax, out v)) return false; }
                else if (k.StartsWith("trainGap", StringComparison.Ordinal)) { if (!Tenth(v, GapMin, GapMax, out v)) return false; }
                else if (k == "trainGuard") { if (v != "none" && v != "hold" && v != "perfect") return false; }
                else if (k == "trainChi") { if (v != "normal" && v != "empty" && v != "locked" && v != "refill") return false; }
                // §462：撤掉"通常"（normal），加"清空"（0）；旧存档里的 normal 读不进 = 用默认
                else if (k == "trainUlt") { if (v != "0" && v != "inf" && v != "1" && v != "2" && v != "3") return false; }
                else if (k == "trainSp") { if (v != "0" && v != "inf" && v != "1" && v != "2" && v != "3" && v != "6") return false; }
                else if (k == "trainInterval")
                {
                    if (!double.TryParse(v, NumberStyles.Float, CultureInfo.InvariantCulture, out n) || double.IsNaN(n) || double.IsInfinity(n)) return false;
                    n = Math.Round(Math.Max(IntervalMin, Math.Min(IntervalMax, n)), 1);
                    v = n.ToString("0.#", CultureInfo.InvariantCulture);     // 3 → "3"、2.34 → "2.3"（整数照旧存）
                }
                else if (v != "0" && v != "1") return false;
                Training[k] = v; return true;
            }

            static readonly Regex PathRe = new Regex(@"^/PBZCombatAsset/[A-Za-z0-9_/]+\.[A-Za-z0-9_]+$");
            static readonly Regex WordRe = new Regex(@"^[A-Za-z0-9_]+$");
            public const int MaxPotions = 10, MaxAcc = 4;

            public static bool ValidPath(string v) { return v != null && v.Length < 200 && PathRe.IsMatch(v); }
            public static bool ValidWord(string v) { return v != null && v.Length < 80 && WordRe.IsMatch(v); }

            // aiw= "<族>|<路径>"
            public bool SetWeapon(string v)
            {
                var p = (v ?? "").Split('|');
                if (p.Length != 2 || !ValidWord(p[0]) || !ValidPath(p[1])) return false;
                Fam = p[0]; Wc = p[1]; return true;
            }
            public bool SetEdge(string v) { v = (v ?? "").Trim(); if (v.Length > 0 && !ValidPath(v)) return false; Edge = v; return true; }
            public bool SetOutfit(string v) { v = (v ?? "").Trim(); if (v.Length > 0 && !ValidWord(v)) return false; Outfit = v; return true; }
            public bool SetPotions(string v)
            {
                int n;
                if (!int.TryParse((v ?? "").Trim(), out n) || n < 0 || n > MaxPotions) return false;
                Potions = n; return true;
            }
            // aiacc= "-"（照抄你的）/ "" / "GA_a,GA_b"
            public bool SetAcc(string v)
            {
                v = (v ?? "").Trim();
                if (v == "-") { Acc = null; return true; }
                var l = new List<string>();
                foreach (var a in v.Split(','))
                {
                    if (a.Length == 0) continue;
                    if (!ValidWord(a) || a.IndexOf("Accessory", StringComparison.Ordinal) < 0 || l.Count >= MaxAcc) return false;
                    if (!l.Contains(a)) l.Add(a);
                }
                Acc = string.Join(",", l); return true;
            }
            public bool SetFollow(string v) { v = (v ?? "").Trim(); if (v != "0" && v != "1") return false; Follow = v == "1"; return true; }
            public string AccWire() { return Acc ?? "-"; }
            public string WeaponWire() { return Fam + "|" + Wc; }
            public Loadout Clone() { var c = (Loadout)MemberwiseClone(); c.Training = new Dictionary<string, string>(Training); return c; }

            // F5：基底经 IAiLoad 存取，键名 / 顺序和以前写死在联机程序里的一字不差
            static readonly string[] Cmd = { "w", "e", "o", "med", "acc", "fol", "trainAction", "trainGuard", "trainDodge", "trainInterval", "trainRepeat", "trainReturn", "trainHpRegen", "trainChi", "trainAiHp", "trainAiChi", "trainUlt", "trainSp",
                "trainHold", "trainGapLH", "trainGapLLH", "trainGapLLLH", "trainGapLLLLH", "trainGapLHH", "trainGapHL", "trainGapHLL", "trainGapHLLL", "trainGapHLLLL" };
            string[] IAiLoad.CmdKeys { get { return Cmd; } }
            bool IAiLoad.Set(string k, string v)
            {
                switch (k) { case "w": return SetWeapon(v); case "e": return SetEdge(v); case "o": return SetOutfit(v); case "med": return SetPotions(v); case "acc": return SetAcc(v); case "fol": return SetFollow(v); }
                return SetTraining(k, v);
            }
            bool IAiLoad.LoadCfg(string k, string v)
            {
                switch (k) { case "aiw": return SetWeapon(v); case "aie": return SetEdge(v); case "aio": return SetOutfit(v); case "aimed": return SetPotions(v); case "aiacc": return SetAcc(v); case "aifol": return SetFollow(v); }
                return SetTraining(k, v);
            }
            void IAiLoad.SaveCfg(StringBuilder sb)
            {
                foreach (var kv in Training) sb.Append(kv.Key).Append('=').Append(kv.Value).Append('\n');
                sb.Append("aiw=").Append(WeaponWire()).Append('\n').Append("aie=").Append(Edge).Append('\n')
                  .Append("aio=").Append(Outfit).Append('\n').Append("aimed=").Append(Potions).Append('\n')
                  .Append("aiacc=").Append(AccWire()).Append('\n').Append("aifol=").Append(Follow ? 1 : 0).Append('\n');
            }
            void IAiLoad.LobbyKv(Action<string, string> kv)
            {
                foreach (var entry in Training) kv(entry.Key, entry.Value);
                kv("aiw", Wc);               // §114 AI 装备（面板按这些值标出当前选的是哪个）。Clean 会把 | 换掉，武器拆成路径 + 族两项
                kv("aiwf", Fam);
                kv("aie", Edge);
                kv("aio", Outfit);
                kv("aimed", Potions.ToString());
                kv("aiacc", AccWire());
                kv("aifol", Follow ? "1" : "0");     // §354
            }
            IAiLoad IAiLoad.Clone() { return Clone(); }
        }

        internal class Ev { public int Id; public double T, HoldSec; public string Name; }
        class Ans { public int Rid; public double Seen; public string Kind, Name; public double Dmg, Paid, Last = -1; public bool Summon, Late, Linger, Sword, Broke; }   // §115 Dmg 这招累计伤害，Paid 已扣的血，Last 最后一次在 td= 里；§388 Sword 紫冥剑收尾招（等飞剑）

        readonly string abilFile;
        readonly AiPipe mb;       // §84 和 AI 那个 Session 的内存交接（GamePipe.StartVirtual）
        Dictionary<string, string> lastMe;
        readonly Random rnd = new Random();
        public volatile int Level = 1;     // Levels 的下标；对战中也能换，下一帧生效
        public volatile Loadout Load = new Loadout();   // §114 AI 装备；对战中也能换，下一帧生效
        public volatile string BackFrom;   // §85 真人离开后重开的 AI：离开的人的昵称（包里 aiback=，模组据此提示"XXX 已离开房间"）
        public Action<string> Log = delegate { };
        volatile bool stop;
        Thread thread;

        // 对局里的状态（只在 Run 线程里动）
        internal int seq = 500000, evId, resId, dead, curRound = -1;
        internal double hp = -1, sh = -1, lastT, nextHit, guardUntil, hopT0 = -1, holdZ = double.NaN;
        internal bool pupBusy;
        internal string pupBusyKind = "";                // §508 包里 pstk=：hit 受击 / brk 破防挣脱 / ctrl 冻住；旧版模组不发 = 空（按受击算）
        internal double lastHitRoll = -100;              // §508 AI 最近一次判自己中招的时间
        public const double StunSec = 0.9;
        // §507 对战 AI 开新一套招前等替身把上一招放完（包里 trainBusy=1 = 替身身上还挂着攻击技能，木桩本来就在用）。
        // 以前只按固定秒数出下一招，斩马刀 B 放出 0.5 秒就被跳跃 / 下一套顶掉（用户 12-08"一个技能没用完就被切换到新的技能"）。
        // 连招里的下一段（A→AA）照旧按时间按，游戏自己的接招窗口管；同一招挂着超过 ActWaitMax 秒不再等（防技能卡住 AI 不出手）
        internal double actSince = -1;                   // 这次开始等的时间（-1 = 没在等）；出招就清
        internal int actWaitN;
        internal string lastMove;
        // §509 对战 AI 一套一套出（用户 12-08"ai 出招不是一套一套出的，木桩里不都有套招的数据么"）：以前把每条 A/B 串的所有前缀
        // （[A]、[A,AA]、[A,AA,AAA]、[B]…）都当一套均匀随机挑，大多一两下就停。现在按权重挑木桩的出招项（轻连段打满、轻重 / 重轻连段、
        // 重连段、冲刺、特攻、空中、影武点 / 连点 / 特攻、大招），用木桩的招式解析（TrainingMoves / TrainingEdgeMoves）和
        // 连段按键间隔（trainGap*，× 难度 Chain）。解析不出的项换一项，都不行退回旧挑法。多人房 AI 不传 text，照旧
        internal string comboAction;
        static readonly KeyValuePair<string, double>[] CombatActions = {
            new KeyValuePair<string, double>("light_full", 3), new KeyValuePair<string, double>("lllh", 2), new KeyValuePair<string, double>("llh", 2),
            new KeyValuePair<string, double>("lh", 1), new KeyValuePair<string, double>("lhh", 1), new KeyValuePair<string, double>("hl", 1),
            new KeyValuePair<string, double>("hll", 1), new KeyValuePair<string, double>("heavy_full", 1),
            new KeyValuePair<string, double>("sprint_lh", 0.5), new KeyValuePair<string, double>("sprint_hl", 0.5),
            new KeyValuePair<string, double>("special", 1), new KeyValuePair<string, double>("jump_l", 0.6), new KeyValuePair<string, double>("jump_h", 0.6),
            new KeyValuePair<string, double>("edge_tap", 1.5), new KeyValuePair<string, double>("edge_sp", 1), new KeyValuePair<string, double>("edge_sp_tap", 0.5),
            new KeyValuePair<string, double>("ult", 0.5) };
        // §509 木桩的地面连段 / 冲刺连段是实测过的接法（A_Dash → AB、B_Dash → BA 也算），一套里不等上一下放完
        public static bool ChainSet(string action)
        {
            return action != null && (IsGroundChain(action) || action.StartsWith("sprint", StringComparison.Ordinal));
        }
        public static bool IsGroundChain(string action)
        {
            return action == "light_full" || action == "heavy_full" || Loadout.GapKey(action) != null;
        }
        internal List<string> CombatSet(string text, Loadout ld, out string action)
        {
            action = null;
            var pool = new List<KeyValuePair<string, double>>();
            foreach (var kv in CombatActions)
            {
                if ((kv.Key == "special" || kv.Key == "ult") && shGate && sh < SkillSh) continue;      // §353 杀气不够不放技能
                if (kv.Key.StartsWith("jump", StringComparison.Ordinal) && hopT0 >= 0) continue;
                if (IsEdgeAction(kv.Key) && edgeName == null) continue;
                pool.Add(kv);
            }
            for (int tries = 0; tries < 4 && pool.Count > 0; tries++)
            {
                double total = 0; foreach (var kv in pool) total += kv.Value;
                double r = rnd.NextDouble() * total; int i = 0;
                for (; i < pool.Count - 1; i++) { r -= pool[i].Value; if (r < 0) break; }
                string a = pool[i].Key;
                List<string> l;
                if (a == "light_full" || a == "heavy_full") l = TrainingMoves(text, ld.Fam, a == "light_full" ? "light" : "heavy", true);
                else if (IsEdgeAction(a)) l = TrainingEdgeMoves(text, edgeName, a);
                else l = TrainingMoves(text, ld.Fam, a);
                if (l.Count > 0) { action = a; return l; }
                pool.RemoveAt(i);
            }
            return null;
        }
        // §509 一套里按下一下前等多久：连段用木桩的按键间隔（按键 0.2 秒 + 松开到下一下），打满的轻 / 重连段借 trainGapLLLLH；× 难度 Chain
        internal static double CombatGap(Loadout ld, Lv lv, string action, string move)
        {
            if (move == "GA_Hun_Jump_C") return HopLead;
            string gk = Loadout.GapKey(action);
            if (action == "light_full" || action == "heavy_full") gk = "trainGapLLLLH";
            if (gk != null) return (0.2 + ld.Num(gk)) * lv.Chain;
            if (IsTapAction(action)) return 0.35;
            return 0.9 * lv.Chain;
        }
        // §507.1 b 是不是 a 的接招（同一族、招式码在 a 后面接着按：A→AA / AB，AAA→AAAB，B→BB，CB→CBB；跳跃后面的空中招）。
        // 接招要在上一招还在放时按（游戏的接招窗口）；不是接招的（金瓜按住连击→旋转、影武→普攻）等上一招放完
        public static bool IsFollowUp(string a, string b)
        {
            if (a == null || b == null) return false;
            if (a == "GA_Hun_Jump_C") return true;
            var ma = Regex.Match(a, @"^(GA_.+_)([A-Z][A-Za-z]*)_C$");
            var mb = Regex.Match(b, @"^(GA_.+_)([A-Z][A-Za-z]*)_C$");
            if (!ma.Success || !mb.Success || ma.Groups[1].Value != mb.Groups[1].Value) return false;
            string ca = ma.Groups[2].Value, cb = mb.Groups[2].Value;
            return cb.Length > ca.Length && cb.StartsWith(ca, StringComparison.Ordinal) && Regex.IsMatch(cb, "^[ABCD]+$");
        }
        public const double ActWaitMax = 3.0;
        internal bool shGate;                            // §353 杀气以替身为准（psq=）：技能要看杀气够不够                           // §352 包里 pst=1：替身在你游戏里挨打 / 被控
        internal int busyN;                              // §352 停手过几次（测试 / 日志看）
        // 木桩"普通格挡（按住）"（用户 11-23"开了这个就无敌了，都不用完美"）：以前每一刀都回普防，替身在你游戏里杀气被打空、播了破防
        // （日志 13:23:22 杀气 800→27、AM_Hun_Break_H_F）也照样回普防、不掉血。现在：红光招（tred=）挡不住；替身破防的那一刀（tbrk=）
        // 和破防后 BreakStun 秒内（tbrkon=1 期间 / 之后）碰到的刀、杀气见底时碰到的刀都算中招。杀气锁满 / 无限杀气时不破防（那是开关本意）
        const double BreakStun = 1.5;
        internal double dummyBrokeAt = -1;
        internal readonly HashSet<int> dummyRedIds = new HashSet<int>(), dummyBrkIds = new HashSet<int>(), dummyUnblockIds = new HashSet<int>();
        readonly HashSet<int> dummyBrkSeen = new HashSet<int>();
        internal double[] fpos;
        double stayZ = double.NaN;                       // §354 不跟随时站着的高度（摆到你面前 / 开战点那一刻的）
        string stayMap;                                  // §354 不跟随时换了图要重新摆
        internal List<string> combo = new List<string>();
        internal List<Ev> events = new List<Ev>();
        Dictionary<int, Ans> answered = new Dictionary<int, Ans>();
        HashSet<int> counted = new HashSet<int>();
        string edgeName;
        List<string[]> edgeCombos = new List<string[]>();
        string movesFam;                                  // §114 当前招式表是哪个族的（换武器时重算）
        Moves mv = Moves.DoubleDefault();
        internal int medLeft, medN;                                // §114 这回合还能喝几次药；喝药动作计数（med=<次数>:<动作>）
        string medAnim = "-";
        double medNext;

        // dir = AI 那个 Session 的目录（net\ai\）；abilFile = pbz_abilities.lua（列影之武装的招用，找不到就不放影之武装）
        public LocalAi(string dir, string abilFile)
        {
            mb = string.IsNullOrEmpty(dir) ? null : AiPipe.For(dir);
            this.abilFile = abilFile;
        }

        public LocalAi Start()
        {
            thread = AiHost.Thread("local-ai", Run);
            thread.Start();
            return this;
        }

        int ILocalAi.Level { set { Level = value; } }
        IAiLoad ILocalAi.Load { set { Load = (Loadout)value; } }
        Action<string> ILocalAi.Log { set { Log = value; } }
        void ILocalAi.Start() { Start(); }

        public void Stop()
        {
            stop = true;
            if (thread != null) thread.Join(1000);
        }

        internal static double Now() { return AiHost.Now(); }

        internal static double Num(Dictionary<string, string> d, string k, double def)
        {
            string v;
            double r;
            return d.TryGetValue(k, out v) && double.TryParse(v, NumberStyles.Float, CultureInfo.InvariantCulture, out r) ? r : def;
        }

        internal static string Get(Dictionary<string, string> d, string k)
        {
            string v;
            return d.TryGetValue(k, out v) ? v : "";
        }

        static string F1(double v) { return AiKv.F(v, "0.0"); }

        // 你的一刀碰到 AI 时的结果：按难度权重 中招 / 精防 / 普防；它举着架势时只有精防 / 普防
        string Roll(Lv lv, double tnow, int atk = 0)
        {
            if (lv.Dummy)
            {
                if (Load.Train("trainChi") == "empty") return "hit";
                // §456 用户 11-26"完美招架对红光技、黑光技也能招架 = 彻底无敌"：不可防御的招（tred= 红光 / tunb= L1+B 特殊技等）
                // 照真人一样挡不住，算中招；可防御的才精防
                if (Load.Train("trainGuard") == "perfect") return DummyUnblockable(atk) ? "hit" : "parry";
                if (Load.Train("trainGuard") == "hold") return DummyHoldFails(atk, tnow) ? "hit" : "block";
                return "hit";
            }
            // §352 挨打硬直 / 冻住时防不了（真人一样）。§508：替身在你游戏里播受击，很多是模组先"预测"着播的（AI 还没回报），
            // 以前一律算中招 → 预测中招变成真中招、历史防住率越掉越低，5 级难度一刀不挡（12-08 日志防住率 30% → 6%）。
            // 现在受击动作（pstk=hit 或旧版没有 pstk）只在 AI 自己 StunSec 秒内真回报过中招时才算硬直，且高难度有 StunEscape 机会照常防；
            // 破防 / 冻住（pstk=brk / ctrl）照旧防不了
            if (pupBusy && (pupBusyKind == "brk" || pupBusyKind == "ctrl"
                || (tnow - lastHitRoll < StunSec && rnd.NextDouble() >= lv.StunEscape))) { lastHitRoll = tnow; return "hit"; }
            string r;
            if (tnow < guardUntil) r = rnd.NextDouble() < lv.GuardParry ? "parry" : "block";
            else
            {
                int w = rnd.Next(lv.Hit + lv.Parry + lv.Block);
                r = w < lv.Hit ? "hit" : w < lv.Hit + lv.Parry ? "parry" : "block";
            }
            if (r == "hit") lastHitRoll = tnow;
            return r;
        }

        // 木桩普通格挡挡不住这一刀：红光招；或替身破防了（破防的那一刀 / 破防后 BreakStun 秒内 / 杀气见底）。杀气锁满 / 无限杀气不破防
        internal bool DummyHoldFails(int atk, double tnow)
        {
            if (DummyUnblockable(atk)) return true;
            if (Load.Train("trainChi") == "locked") return false;
            if (atk > 0 && dummyBrkIds.Contains(atk)) return true;
            if (dummyBrokeAt >= 0 && tnow - dummyBrokeAt < BreakStun) return true;
            return shGate && sh < 1;
        }

        // §456 木桩自动归位只在第 1 回合倒计时（mt=cd:1；拿不到回合号的旧版模组 = 0 也算）
        internal static bool DummyReturnNow(bool dummy, string trainReturn, bool hold, int mround)
        {
            return dummy && trainReturn == "1" && hold && mround <= 1;
        }

        // §456 这一招挡不住（红光 tred= / 别的不可防御招 tunb=）
        internal bool DummyUnblockable(int atk)
        {
            return atk > 0 && (dummyRedIds.Contains(atk) || dummyUnblockIds.Contains(atk));
        }

        // 读包里的 tred= / tunb= / tbrk= / tbrkon=（木桩用）
        internal void ReadDummyGuard(Dictionary<string, string> me, double tnow)
        {
            dummyRedIds.Clear(); dummyBrkIds.Clear(); dummyUnblockIds.Clear();
            foreach (var t in Get(me, "tred").Split(',')) { int v; if (int.TryParse(t, out v)) dummyRedIds.Add(v); }
            foreach (var t in Get(me, "tunb").Split(',')) { int v; if (int.TryParse(t, out v)) dummyUnblockIds.Add(v); }
            foreach (var t in Get(me, "tbrk").Split(','))
            {
                int v;
                if (!int.TryParse(t, out v)) continue;
                dummyBrkIds.Add(v);
                if (dummyBrkSeen.Add(v)) dummyBrokeAt = tnow;
            }
            if (Get(me, "tbrkon") == "1") dummyBrokeAt = tnow;
            if (dummyBrkSeen.Count > 1000) dummyBrkSeen.Clear();
        }

        // Keep the extra attacks, including QuickCharge, aligned with Lua ATK_EXTRA.
        static readonly HashSet<string> AttackExtra = new HashSet<string> {
            "GA_Hun_ChiZheCanJian_C_ToZui_C", "GA_Hun_YanYueDao_Stance_C", "GA_TieKuangQuanTao_GuardPoint_C",
            "GA_TigerCannon_QuickCharge_C",
            "GA_XieShan_LightningIce_PerfectDeflect_C", "GA_XieShan_LightningIce_PerfectDeflect_FullCharge_C" };

        public static bool IsAttack(string n)
        {
            if (AttackExtra.Contains(n)) return true;
            var m = HunRe.Match(n);
            if (!m.Success)
            {
                // 影之武装（GA_<武装>_*）算攻击；被动类不算
                if (!n.StartsWith("GA_") || n.StartsWith("GA_Hun_") || n.StartsWith("GA_Talent_") || n.StartsWith("GA_Add") || n.StartsWith("GA_Accessory_")) return false;
                if (n.Split('_').Length - 1 < 2) return false;
                foreach (var k in new[] { "Passive", "Execution", "GuardPoint", "Stance" }) if (n.Contains(k)) return false;
                return true;
            }
            string fam = m.Groups[1].Value, rest = m.Groups[2].Value;
            if (Array.IndexOf(NotAttackFam, fam) >= 0) return false;
            if (rest.Contains("PerfectDodge") || rest.Contains("SWT") || rest.Contains("Counter")) return true;
            // §367 和 main.lua 的 §185 例外一样：L1+三角 里名字带 Switch / Buff 但真出刀的（混沌切形态斩 SwitchForm*、白影刀背敲击 BuffAtk、
            // 乱莺鸣剑 / 残钢血刃 *Buff）。以前这里漏了 → 本地 AI 不登记这几招：碰到了也不判、不扣血，招式统计里也没有名字（内测 11-17 残钢血刃）
            if (rest.StartsWith("SwitchForm") || rest == "BuffAtk" || ((fam == "LuanYing" || fam == "Iron") && rest.EndsWith("Buff"))) return true;
            var full = fam + "_" + rest;
            foreach (var k in NotAttackPart) if (full.Contains(k)) return false;
            return true;
        }

        // §350 你放的召唤招（和 main.lua 的 SUMMON.armName 一样）：名字带 Clone / Summon（被动除外），或 4 件召唤类影之武装。
        // 绝影分身 GA_Hun_Double_JueYing_Clone_C 不算攻击招（IsAttack 排除 Clone），以前 ev= 里看到也不登记 → 分身打木桩 / 本地 AI 的
        // td= 全被丢掉（用户 11-16 15:27 木桩 47 秒一点血没掉）
        static readonly string[] SummonEdge = { "JianKeZhaoJiLing", "CaoOuSiXian", "KuYeSiZhuChuan", "XuKongHuaShan" };
        public static bool IsSummonCast(string n)
        {
            if (string.IsNullOrEmpty(n) || n.Contains("Passive")) return false;
            if (n.Contains("Clone") || n.Contains("Summon")) return true;
            foreach (var k in SummonEdge) if (n.Contains(k)) return true;
            return false;
        }

        // §378 红妆鬼斩的招：撒下的石蒜花（留场子弹）可能放完好几秒才引爆（带"手动引爆"升级时要按键），
        // 模组把引爆那一下的 td= 记在最近那招红妆鬼斩上（main.lua TOUCH.srcId）。这些招的结果多留 SummonKeep 秒；
        // 判了落空之后又碰到 = 花炸到了，改判中招（不再按难度掷，花不按难度防）。判了格挡 / 精防的那招，之后花的伤害还是不算（没做）
        public static bool IsLingerCast(string n)
        {
            return !string.IsNullOrEmpty(n) && n.StartsWith("GA_Hun_GuiTouBlade_", StringComparison.Ordinal);
        }

        // §388 紫冥剑收尾招：放完还会从肩上射一把飞剑，飞剑 0.3–2 秒后才到
        public static bool IsSwordCast(string n)
        {
            return !string.IsNullOrEmpty(n) && SwordCast.Contains(n);
        }

        // 影之武装 folder 的招：pbz_abilities.lua 里路径在 ShachiAbility/<folder>/ 下的技能（去掉被动 / 处决 / 基类），
        // A → AA → AAA 同前缀连成一套，其余一招一套（同 fake_remote.py 的 edge_moves）
        public static List<string[]> EdgeMoves(string abilText, string folder)
        {
            var res = new List<string[]>();
            if (string.IsNullOrEmpty(abilText)) return res;
            var names = new SortedSet<string>(StringComparer.Ordinal);
            var pat = new Regex(@"^\s*(\w+)\s*=\s*\{\s*""[^""]*/ShachiAbility/" + Regex.Escape(folder) + "/", RegexOptions.Multiline);
            foreach (Match m in pat.Matches(abilText))
            {
                var n = m.Groups[1].Value;
                bool skip = false;
                foreach (var k in EdgeSkip) if (n.Contains(k)) skip = true;
                if (!skip) names.Add(n);
            }
            var chains = new Dictionary<string, List<string>>();
            var order = new List<string>();
            var singles = new List<string[]>();
            var chainRe = new Regex(@"^(.*_)(A+)_C$");
            foreach (var n in names)
            {
                var m = chainRe.Match(n);
                if (m.Success)
                {
                    var key = m.Groups[1].Value;
                    if (!chains.ContainsKey(key)) { chains[key] = new List<string>(); order.Add(key); }
                    chains[key].Add(n);
                }
                else singles.Add(new[] { n });
            }
            foreach (var key in order)
            {
                var l = chains[key];
                l.Sort((a, b) => a.Length.CompareTo(b.Length));
                res.Add(l.ToArray());
            }
            res.AddRange(singles);
            return res;
        }

        // §114 一个武器族的招式表：地面连招 / 技能（每套一招或几招）/ 空中招 / 架势。双刃用原来手写的那套（§75 起实测过）
        public class Moves
        {
            public string[][] Combos, Skills, Air;
            public string Stance;      // null = 这把武器没有架势：打完一套不举架势（防御概率照旧按难度）
            public static Moves DoubleDefault() { return new Moves { Combos = LocalAi.Combos, Skills = LocalAi.Skills, Air = AirCombos, Stance = D + "Stance_C" }; }
        }

        // 淬炼后的武器（炽刃 / 黑魔伤）自己的招里没有空中招和架势，借原武器的
        static readonly Dictionary<string, string> FamBase = new Dictionary<string, string> { { "ChiRen", "Long" }, { "HeiMoShang", "Tang" } };
        // 地面招里不让 AI 放的：剧情专用（马车战）、二阶段 / 变体、要按住蓄力的（§92）、反击 / 闪避反击（要对方先出招）、占位
        static readonly string[] FamSkip = { "HorseCartCombat", "P2_", "_Alt", "Reborn", "PerfectDodge", "Counter", "HoldDeflect", "Charge", "Placeholder", "SpecialAssault", "SpeicalAssault",
            "_UI", "_Hold", "Drunk_", "Tipsy_", "_Zui" };     // _Hold 要按住；痴者残剑醉态的招要先喝醉（AI 不进醉态）
        // 连招串：可带前缀（紫冥剑 New_、痴者残剑 Normal_）和后缀（刺骨混沌的 _Fire / _Ice / _Physics 分支、长形黑伤 BBB_New）
        static readonly Regex ChainRe = new Regex(@"^(?:(New|Normal)_)?([AB]+)(?:_(New|Fire|Ice|Physics))?$");

        public static Moves FamilyMoves(string abilText, string fam)
        {
            if (fam == "Double" || string.IsNullOrEmpty(abilText)) return Moves.DoubleDefault();
            var names = new SortedSet<string>(StringComparer.Ordinal);
            var pat = new Regex(@"^\s*(GA_Hun_" + Regex.Escape(fam) + @"_(\w+)_C)\s*=", RegexOptions.Multiline);
            foreach (Match m in pat.Matches(abilText)) names.Add(m.Groups[1].Value);
            var chain = new Dictionary<string, string>();     // "前缀|后缀|AAB" → 技能名
            var skills = new List<string[]>();
            var air = new List<string[]>();
            string stance = null;
            string pre = "GA_Hun_" + fam + "_";
            foreach (var n in names)
            {
                var rest = n.Substring(pre.Length, n.Length - pre.Length - 2);
                if (rest == "Stance") { stance = n; continue; }
                if (rest.StartsWith("Air_"))
                {
                    if (rest == "Air_A" || rest == "Air_B" || rest == "Air_A_Draw" || rest == "Air_B_Draw") air.Add(new[] { n });
                    continue;
                }
                bool skip = false;
                foreach (var k in FamSkip) if (rest.Contains(k)) skip = true;
                if (skip) continue;
                var cm = ChainRe.Match(rest);
                if (cm.Success)
                {
                    var suf = cm.Groups[3].Value == "New" ? "" : cm.Groups[3].Value;
                    chain[cm.Groups[1].Value + "|" + suf + "|" + cm.Groups[2].Value] = n;
                    continue;
                }
                if (IsAttack(n) || rest == "Buff") skills.Add(new[] { n });
            }
            // A → AA → AAB：每个 A/B 串连同它所有在表里的前缀成一套（缺了中间一段的不连）；
            // 每一段先找同分支的，没有用不带后缀的（刺骨混沌 A → AA → AAB_Fire）
            var combos = new List<string[]>();
            foreach (var kv in chain)
            {
                var k = kv.Key.Split('|');
                var l = new List<string>();
                bool ok = true;
                for (int i = 1; i <= k[2].Length && ok; i++)
                {
                    string v, s = k[2].Substring(0, i);
                    if (chain.TryGetValue(k[0] + "|" + k[1] + "|" + s, out v) || chain.TryGetValue(k[0] + "||" + s, out v)) l.Add(v); else ok = false;
                }
                if (ok) combos.Add(l.ToArray());
            }
            string bf;
            if (FamBase.TryGetValue(fam, out bf))
            {
                var b = FamilyMoves(abilText, bf);
                if (air.Count == 0) air.AddRange(b.Air);
                if (stance == null) stance = b.Stance;
            }
            if (combos.Count == 0 && skills.Count == 0) return Moves.DoubleDefault();    // 读不到这个族的招：退回双刃（日志会说）
            if (combos.Count == 0) combos.AddRange(skills);
            return new Moves { Combos = combos.ToArray(), Skills = skills.Count > 0 ? skills.ToArray() : combos.ToArray(), Air = air.ToArray(), Stance = stance };
        }

        // HANDOVER 185.1: [Stance]+[HeavyAttack] is weapon-specific, not the C ultimate.
        // §475 刺骨混沌这里固定写 SwitchFormFire 只是"特攻 = 切形态"的代表：游戏里按当前形态切到下一个（物理 → 寒冰 → 火 → 物理），
        //   联机程序不知道替身现在什么形态，模组收到本地 AI 的切形态招 / 形态招时按替身身上的形态标签换成对的那一招（base_air.lua CHR.aiPick）
        static readonly Dictionary<string, string> TrainingSpecial = new Dictionary<string, string> {
            { "Tang", "Buff" }, { "HeiMoShang", "Buff" }, { "Double", "Buff" },
            { "ChiZheCanJian", "DrinkBase" }, { "LuanYing", "Buff" }, { "Iron", "Buff" },
            { "Chaos", "SwitchFormFire" }, { "BaiYing", "BuffAtk" }, { "SlitheringSword", "DB4" },
            { "FengLeiJian", "FengLeiState_SpecailAttack_02" }, { "ZiMingJian", "DB" },
            { "Long", "BSup" }, { "ChiRen", "BSup" }, { "ZhanMa", "DB" }, { "PoJun", "DB" },
            { "Horizontal", "BladeWave" }, { "YanYueDao", "SpecialSkill" }, { "ShuangYue", "DB" },
            { "SnakeDual", "DB" }, { "DualHook", "DB" }, { "Jade", "DB" }, { "XieShan", "DB" }
        };
        public static string TrainingDodgeMove(string text, string fam)
        {
            if (string.IsNullOrEmpty(text)) return null;
            string generic = null, baseFam;
            if (FamBase.TryGetValue(fam, out baseFam)) fam = baseFam;
            if (Array.IndexOf(new[] { "Long", "ZhanMa", "GuiTouBlade", "Horizontal", "Jigsaw", "PoJun", "YanYueDao", "BaiYing" }, fam) >= 0) generic = "Long";
            else if (Array.IndexOf(new[] { "Tang", "Young", "WoodenSword", "ZiMingJian", "SlitheringSword", "Iron", "Chaos", "ChiZheCanJian", "BronzeSword", "LuanYing" }, fam) >= 0) generic = "Tang";
            else if (Array.IndexOf(new[] { "Double", "DualHook", "SnakeDual", "Jade", "ShuangYue", "XieShan", "FengLeiJian" }, fam) >= 0) generic = "Double";
            var candidates = new List<string>();
            if (fam == "Jade") candidates.Add("GA_Hun_AdvancedDash_Double_Jade_C");
            if (fam == "Young" || fam == "WoodenSword") candidates.Add("GA_Hun_Young_AdvancedDash_C");
            candidates.Add("GA_Hun_AdvancedDash_" + fam + "_C");
            if (generic != null) candidates.Add("GA_Hun_AdvancedDash_" + generic + "_C");
            foreach (var n in candidates)
                if (Regex.IsMatch(text, @"^\s*" + Regex.Escape(n) + @"\s*=", RegexOptions.Multiline)) return n;
            return null;
        }

        // §456 用户 11-26 加：影之武装（点 / 连点）、影之武装特攻（点 / 连点）、精纯杀气招式（点 / 连点）
        // §475（用户 11-30）：六个"按住"项（轻攻击按住 / 重攻击按住 / 防御按住+重攻击按住 / 影之武装 / 影之武装特攻 / 精纯杀气招式（按住））撤掉，
        //   改成"按键时长"（trainHold，每一下都按这么久再松）；新加连段 轻重重（lhh = A → AB → ABB）。冲刺后重攻击蓄力 用户没让撤，留着
        public static readonly string[] TrainingActions = { "none", "light", "heavy", "lh", "llh", "lllh", "llllh", "lhh", "hl", "hll", "hlll", "hllll", "sprint_l", "sprint_lh", "sprint_h", "sprint_h_hold", "sprint_hl", "special", "advanced", "chi", "jump", "jump_l", "jump_h",
            "edge", "edge_tap", "edge_sp", "edge_sp_tap", "ult", "ult_tap" };
        public static bool IsEdgeAction(string action) { return action != null && action.StartsWith("edge", StringComparison.Ordinal); }
        public static bool IsTapAction(string action) { return action != null && action.EndsWith("_tap", StringComparison.Ordinal); }
        // §475 按键时长到这么久（秒）就算"按住"：轻 / 重 / 防御+重 / 精纯杀气招式改放按住版的招（以前的"按住"项按 1.5 秒）
        public const double HoldVariantSec = 0.5;
        // 每一下按多久再松（rel=）：§475 起一律按"按键时长"（以前点一下 0 / 影武和大招 0.1 / 按住项 1.5）。
        // 模组那边按住影武键的招（INP.KEYS）、蓄力招收到 rel= 才松；不是蓄力的招收到 rel= 什么都不做
        public static double TrainingHoldSec(string action, double holdSec)
        {
            if (action == null || action == "none") return 0;
            if (action == "sprint_h_hold") return Math.Max(1.5, holdSec);      // 冲刺后重攻击蓄力：至少按以前的 1.5 秒
            return holdSec;
        }
        // §475 按键时长够长时，单键出招项按"按住"放（= 以前的 *_hold 项）
        public static string HoldVariant(string action, double holdSec)
        {
            if (holdSec < HoldVariantSec) return action;
            switch (action) { case "light": return "light_hold"; case "heavy": return "heavy_hold"; case "special": return "special_hold"; case "ult": return "ult_hold"; }
            return action;
        }

        // §456 影之武装 / 影之武装特攻：在装着的影之武装（folder = /ShaqiWeapon/<folder>/）的招里挑。各影武命名不统一，按常见写法依次找：
        //   普通：A 连段（_A_C → _AA_C …）/ _Normal_01_C（_02 / _03 连段）/ _Normal_C / GA_<影武>_C 本体 / _C_C / _Normal_02_C
        //   特攻：_DB_C（防御 + 影武）/ SpecialAttack / _Skill_C / _CB_C …；连点 = 特攻 + 它后面的派生段（CB → CBB），没有就连放 3 次
        public static List<string> TrainingEdgeMoves(string text, string folder, string action)
        {
            var res = new List<string>();
            if (string.IsNullOrEmpty(folder) || !IsEdgeAction(action)) return res;
            var all = new List<string>();
            foreach (var set in EdgeMoves(text, folder)) all.AddRange(set);
            if (all.Count == 0) return res;
            Func<Func<string, bool>, List<string>> where = f => { var l = new List<string>(); foreach (var n in all) if (f(n)) l.Add(n); l.Sort((a, b) => a.Length != b.Length ? a.Length.CompareTo(b.Length) : string.CompareOrdinal(a, b)); return l; };
            bool sp = action.StartsWith("edge_sp", StringComparison.Ordinal), tap = IsTapAction(action);
            if (!sp)
            {
                var chain = where(n => Regex.IsMatch(n, @"_A+_C$"));
                if (chain.Count > 0) { if (tap) res.AddRange(chain); else res.Add(chain[0]); return res; }
                var numbered = where(n => Regex.IsMatch(n, @"_Normal_0\d_C$"));
                if (numbered.Count > 0 && numbered[0].EndsWith("_Normal_01_C", StringComparison.Ordinal)) { if (tap) res.AddRange(numbered); else res.Add(numbered[0]); return res; }
                string one = null;
                foreach (var f in new Func<string, bool>[] {
                    n => n.EndsWith("_Normal_C", StringComparison.Ordinal),
                    n => n == "GA_" + folder + "_C" || n == "GA_Hun_" + folder + "_C",
                    n => n.EndsWith("_C_C", StringComparison.Ordinal),
                    n => n.EndsWith("_Normal_02_C", StringComparison.Ordinal),
                    n => n.EndsWith("_Normal_01_C", StringComparison.Ordinal) })
                {
                    var l = where(f); if (l.Count > 0) { one = l[0]; break; }
                }
                if (one == null) return res;
                res.Add(one);
                if (tap) { res.Add(one); res.Add(one); }
                return res;
            }
            string spn = null;
            foreach (var f in new Func<string, bool>[] {
                n => n.EndsWith("_DB_C", StringComparison.Ordinal),
                n => n.Contains("SpecialAttack") || n.Contains("SpeicalAttack"),
                n => Regex.IsMatch(n, @"_S[Kk]ill_C$"),
                n => n.EndsWith("_CB_C", StringComparison.Ordinal),
                n => n.Contains("WaterCannon") || n.Contains("DoubleFireBall") || n.Contains("_Laser_") || n.Contains("_Slide_") || n.Contains("_RoAttack_"),
                n => n.EndsWith("_Combo_C", StringComparison.Ordinal) || n.EndsWith("_EvolutionAttack_C", StringComparison.Ordinal) || n.EndsWith("_Ultimate_C", StringComparison.Ordinal) })
            {
                var l = where(f); if (l.Count > 0) { spn = l[0]; break; }
            }
            if (spn == null) return res;
            res.Add(spn);
            if (tap)
            {
                var m = Regex.Match(spn, @"^(.*_)([A-Z])([A-Z])_C$");     // CB → CBB / CD → CDD
                var more = m.Success ? where(n => n != spn && n.StartsWith(m.Groups[1].Value + m.Groups[2].Value + m.Groups[3].Value, StringComparison.Ordinal)
                                                  && Regex.IsMatch(n.Substring(m.Groups[1].Value.Length), "^" + m.Groups[2].Value + m.Groups[3].Value + "+_C$")) : new List<string>();
                if (more.Count > 0) res.AddRange(more); else { res.Add(spn); res.Add(spn); }
            }
            return res;
        }

        // Resolve only assets in the selected family. Missing derivatives truncate the chain,
        // never substitute another weapon's combo (notably B-start weapons).
        public static List<string> TrainingMoves(string text, string fam, string action, bool continuous = false, double holdSec = 0)
        {
            var result = new List<string>();
            action = HoldVariant(action, holdSec);
            if (action == "none" || string.IsNullOrEmpty(text)) return result;
            var names = new HashSet<string>();
            foreach (Match m in Regex.Matches(text, @"^\s*(GA_\w+_C)\s*=", RegexOptions.Multiline)) names.Add(m.Groups[1].Value);
            string pre = "GA_Hun_" + fam + "_";
            Func<string, string> find = rest => {
                foreach (var p in new[] { "", "New_", "Normal_" })
                    foreach (var s in new[] { "", "_New", "_Physics", "_Fire", "_Ice" })
                        if (names.Contains(pre + p + rest + s + "_C")) return pre + p + rest + s + "_C";
                return null;
            };
            Func<string[], string> first = options => { foreach (var r in options) { var n = find(r); if (n != null) return n; } return null; };
            string letters = null, single = null;
            switch (action)
            {
                case "light": letters = "A"; break;
                case "heavy": letters = "B"; break;
                case "lh": letters = "AB"; break; case "llh": letters = "AAB"; break;
                case "lllh": letters = "AAAB"; break; case "llllh": letters = "AAAAB"; break;
                case "lhh": letters = "ABB"; break;                  // §475 轻重重
                case "hl": letters = "BA"; break; case "hll": letters = "BAA"; break;
                case "hlll": letters = "BAAA"; break; case "hllll": letters = "BAAAA"; break;
                case "light_hold": single = first(new[] { "A_Draw", "A_Hold", "A" }); break;
                case "heavy_hold": single = first(new[] { "B_Hold", "B_Hold_Start", "BCharge", "B_Draw", "B" }); break;
                case "sprint_l": case "sprint_lh": single = first(new[] { "A_Dash", "A_Dash_Short", "DashA" }); break;
                case "sprint_h": case "sprint_hl": single = find("B_Dash"); break;
                case "sprint_h_hold": single = first(new[] { "B_DashDraw", "B_Dash_Hold" }); break;
                case "special": case "special_hold":
                    string special;
                    if (TrainingSpecial.TryGetValue(fam, out special))
                        single = action == "special_hold" ? first(new[] { special + "_Draw", special + "_Hold", special }) : find(special);
                    break;
                case "advanced": case "chi":
                    // HANDOVER 19.12 / 183 / 211: Stance+Execution is shared by weapon type.
                    string global = null;
                    if (Array.IndexOf(new[] { "Long", "ChiRen", "ZhanMa", "GuiTouBlade", "Horizontal", "Jigsaw", "PoJun", "YanYueDao", "BaiYing" }, fam) >= 0) global = "LieZhan";
                    else if (Array.IndexOf(new[] { "Tang", "HeiMoShang", "Young", "WoodenSword", "ZiMingJian", "SlitheringSword", "Iron", "Chaos", "ChiZheCanJian", "BronzeSword", "LuanYing" }, fam) >= 0) global = "ShunSha";
                    else if (Array.IndexOf(new[] { "Double", "DualHook", "SnakeDual", "Jade", "ShuangYue", "XieShan", "FengLeiJian" }, fam) >= 0) global = "YingSha";
                    if (global != null)
                    {
                        string start = (global == "YingSha" ? "GA_GlobalActionAbilities_" : "GA_GlobalActionAbility_") + global + "_C_C";
                        if (names.Contains(start))
                        {
                            result.Add(start);
                            string finish = "GA_GlobalActionAbility_" + global + "_CB_C";
                            if (action == "chi" && names.Contains(finish)) result.Add(finish);
                        }
                    }
                    break;
                case "ult": case "ult_hold": case "ult_tap":
                    // §456 精纯杀气招式（大招 C）：多数武器是 GA_Hun_<族>_C_C，个别是 C1 / CA / C_Range；按住先找蓄力版，没有就放同一招按住
                    string ult = first(new[] { "C", "C1", "CA", "C_Range", "C_Zui" });
                    if (ult == null) break;
                    if (action == "ult_hold") { result.Add(first(new[] { "C_Hold", "C_Draw", "C_Charge" }) ?? ult); break; }
                    result.Add(ult);
                    if (action == "ult_tap")
                    {
                        var follow = new List<string>();
                        foreach (var r in new[] { "C2", "C3", "CC", "CCC" }) { var n = find(r); if (n != null && n != ult) follow.Add(n); }
                        if (follow.Count > 0) result.AddRange(follow); else { result.Add(ult); result.Add(ult); }
                    }
                    break;
                case "jump": case "jump_l": case "jump_h":
                    result.Add("GA_Hun_Jump_C");
                    if (action != "jump") single = first(new[] { action == "jump_l" ? "Air_A" : "Air_B", action == "jump_l" ? "Air_A_Double" : "Air_B_Double" });
                    break;
            }
            if (continuous && (action == "light" || action == "heavy")) letters = new string(action == "light" ? 'A' : 'B', 12);
            if (letters != null)
                for (int i = 1; i <= letters.Length; i++) { var n = find(letters.Substring(0, i)); if (n == null) break; result.Add(n); }
            if (single != null) result.Add(single);
            if (action == "sprint_lh" || action == "sprint_hl")
            {
                var n = first(action == "sprint_lh" ? new[] { "ATB", "AB" } : new[] { "BTA", "BA" });
                if (result.Count > 0 && n != null) result.Add(n);
            }
            return result;
        }

        string trainingSignature, trainingUnsupported = "";
        bool gapPending;                                  // §456 一套招刚放完、重复间隔要从替身收招算
        bool? previousDummy;
        double lastHpLoss = -1, lastChiLoss = -1, previousChi = -1;
        int trainChiEpoch;
        internal string AdvanceTraining(double now, bool hold, bool busy, Loadout ld, string text, out double height, out double vz)
        {
            string action = ld.Train("trainAction");
            double holdSec = ld.Num("trainHold");
            string signature = ld.Fam + ":" + action + ":" + ld.Train("trainRepeat") + ":" + (IsEdgeAction(action) ? edgeName : "") + ":" + (holdSec >= HoldVariantSec ? "H" : "T");
            if (signature != trainingSignature || hold) { trainingSignature = signature; trainingUnsupported = ""; combo.Clear(); events.Clear(); nextHit = now + 0.3; gapPending = false; }
            // §456 重复间隔（0.2–8 秒，用户 11-26 撤了别的写死间隔）从这一套招放完算：替身还在出招（trainBusy=1）就一直往后推
            double interval = double.Parse(ld.Train("trainInterval"), CultureInfo.InvariantCulture);
            if (gapPending && combo.Count == 0 && busy) nextHit = Math.Max(nextHit, now + interval);
            if (!hold && !busy && dead == 0 && now >= nextHit)
            {
                if (combo.Count == 0)
                {
                    combo = IsEdgeAction(action) ? TrainingEdgeMoves(text, edgeName, action) : TrainingMoves(text, ld.Fam, action, ld.Train("trainRepeat") == "1", holdSec);
                    if (combo.Count == 0)
                    {
                        trainingUnsupported = action == "none" ? "" : action;
                        if (trainingUnsupported.Length > 0) Log("AI training: unsupported action " + trainingUnsupported + " for " + (IsEdgeAction(action) ? "edge " + (edgeName ?? "-") : ld.Fam));
                        nextHit = now + 30;
                    }
                }
                if (combo.Count > 0)
                {
                    var n = combo[0]; combo.RemoveAt(0);
                    double held = n == "GA_Hun_Jump_C" ? 0 : TrainingHoldSec(action, holdSec);      // 跳跃那一下不按住（只是起跳）
                    events.Add(new Ev { Id = ++evId, T = now, Name = n, HoldSec = held });
                    if (n == "GA_Hun_Jump_C") hopT0 = now;
                    double hold1 = held > 0.5 ? held : 0;
                    nextHit = now + (combo.Count > 0 ? NextPressGap(ld, action, n, held) : hold1 + interval);
                    gapPending = combo.Count == 0;
                }
            }
            height = 0; vz = 0;
            if (hopT0 >= 0) { double t = now - hopT0; height = HopVz * t - HopG * t * t / 2; vz = HopVz - HopG * t; if (height <= 0 && t > 0.05) { height = 0; vz = 0; hopT0 = -1; } }
            events.RemoveAll(e => now - e.T >= Math.Max(2, e.HoldSec + 2));
            // 按住格挡时举着架势（游戏自己挡、自己扣杀气）。
            // §456.2 完美招架不举：§456 曾让它也举，结果游戏先按普通格挡挡前几下、扣杀气直到破防，之后才轮到精防
            // （11-26 实测 800 → 426 → 51 → 1）。完美招架的动作由模组 DEFANIM 按武器播精防动作（§456.1），不靠架势。
            if (!hold && !busy && dead == 0 && ld.Train("trainChi") != "empty" && ld.Train("trainGuard") == "hold" && mv.Stance != null && combo.Count == 0 && events.Count == 0)
                events.Add(new Ev { Id = ++evId, T = now, Name = mv.Stance });
            var sb = new StringBuilder();
            foreach (var e in events) if (now - e.T < 2) sb.Append(sb.Length > 0 ? "," : "").Append(e.Id).Append(':').Append(e.Name);
            return sb.ToString();
        }

        // §475 连段里按下一下前等多久（从按下这一下算）：
        //   轻重连段（lh / llh / lllh / llllh / lhh / hl / hll / hlll / hllll）= 按键时长 + 这个连段的"按键间隔"（松开到按下一下）；
        //   跳跃 = 起跳提前量；连点 = 0.35 秒（按键时长长了就松开后 0.15 秒）；其余 = 0.9 秒（按键时长长了就松开后 0.2 秒）
        internal static double NextPressGap(Loadout ld, string action, string move, double held)
        {
            if (move == "GA_Hun_Jump_C") return HopLead;
            string gk = Loadout.GapKey(action);
            if (gk != null) return held + ld.Num(gk);
            if (IsTapAction(action)) return Math.Max(0.35, held + 0.15);
            return Math.Max(0.9, held + 0.2);
        }

        // §114 喝药动作按武器（§103 实测：双刃 / 长刀 / 唐刀各一个；白蟒赤练有自己的；其余用通用的）
        public static string MedAnim(string fam)
        {
            switch (fam)
            {
                case "Double": return "AM_Hun_Medicine_DoubleBlade";
                case "Long": case "ChiRen": return "AM_Hun_Medicine_LongBlade";
                case "Tang": case "HeiMoShang": return "AM_Hun_Medicine_TangBlade";
                case "SnakeDual": return "AM_Hun_Medicine_SnakeDual";
                default: return "AM_Hun_Medicine_Common";
            }
        }

        internal static string ReadAbilText(string abilFile, Action<string> log)
        {
            if (string.IsNullOrEmpty(abilFile)) return null;
            try { return File.ReadAllText(abilFile, AiKv.Utf8); }
            catch (Exception)
            {
                if (log != null) log(AiHost.T("AI：读不到 ", "AI: can't read ") + abilFile + AiHost.T("，不放影之武装", "; no Phantom Edge moves"));
                return null;
            }
        }

        internal void SyncWeaponAndEdge(Loadout ld, Dictionary<string, string> me, string abilText, out string wcs)
        {
            if (ld.Fam != movesFam)
            {
                movesFam = ld.Fam;
                mv = FamilyMoves(abilText, ld.Fam);
                combo.Clear();
                Log(AiHost.T("AI：武器 ", "AI: weapon ") + ld.Fam + AiHost.T("，", ", ") + mv.Combos.Length + AiHost.T(" 套连招 / ", " combos / ") + mv.Skills.Length
                    + AiHost.T(" 个技能 / ", " skills / ") + mv.Air.Length + AiHost.T(" 个空中招", " air moves") + (mv.Stance == null ? AiHost.T("，没有架势", ", no stance") : ""));
            }
            wcs = ld.Edge.Length > 0 ? ld.Edge : Get(me, "wcs");
            var mEdge = Regex.Match(wcs, @"/ShaqiWeapon/(\w+)/");
            if (mEdge.Success && mEdge.Groups[1].Value != edgeName)
            {
                edgeName = mEdge.Groups[1].Value;
                edgeCombos = EdgeMoves(abilText, edgeName);
                Log(AiHost.T("AI：影之武装 ", "AI: Phantom Edge ") + edgeName + AiHost.T("，", ", ") + edgeCombos.Count + AiHost.T(" 套招", " move sets"));
            }
        }

        internal string AdvanceCombat(double tnow, bool hold, bool near, bool allowAttack, bool allowPotion, string mstate, string medok, double hpm, Loadout ld, out double hopH, out double hopV, bool acting = false, string text = null)
        {
            var lv = LevelOf(Level);
            // §507.1 等多久从"这次开始等"算（12-08 第一版从替身开始挂技能算，5 级 AI 一直在出招、替身一直挂着，3 秒后就不等了）
            bool waitAct = acting && (actSince < 0 || tnow - actSince < ActWaitMax);
            if (allowPotion && mstate == "fight" && medLeft > 0 && combo.Count == 0 && hp < hpm * 0.4 && tnow >= medNext && medok != "0")
            {
                medLeft--; medN++; medAnim = MedAnim(ld.Fam);
                hp = Math.Min(hpm, hp + hpm * 0.4);
                nextHit = Math.Max(nextHit, tnow + 1.6); medNext = tnow + 3;
                Log(AiHost.T("AI：喝药，还剩 ", "AI: drinks a potion, ") + medLeft + AiHost.T(" 次", " left"));
            }
            if (hold || !allowAttack)
            {
                combo.Clear();
                events.Clear();
                nextHit = Math.Max(nextHit, tnow + 0.3);
            }
            else if (near && tnow >= nextHit && waitAct && (combo.Count == 0 || !(IsFollowUp(lastMove, combo[0]) || ChainSet(comboAction))))
            {
                if (actSince < 0) actSince = tnow;       // §507 替身上一招还没放完：等它放完再开新一套 / 放不是接招的下一招
                nextHit = tnow + 0.15;
                actWaitN++;
            }
            else if (near && tnow >= nextHit)
            {
                bool skill = false;
                double lead = 0;
                if (combo.Count == 0)
                {
                    comboAction = null;
                    var set = text == null ? null : CombatSet(text, ld, out comboAction);
                    if (set != null) { combo = set; skill = !IsGroundChain(comboAction); }
                }
                if (combo.Count == 0)
                {
                    double r = rnd.NextDouble();
                    if (mv.Air.Length > 0 && rnd.NextDouble() < AiAir && hopT0 < 0)
                    {
                        combo = new List<string>(Pick(mv.Air)); skill = true; hopT0 = tnow; lead = HopLead;
                        events.Add(new Ev { Id = ++evId, T = tnow, Name = "GA_Hun_Jump_C" });
                    }
                    else if (r < 0.2 && edgeCombos.Count > 0) { combo = new List<string>(edgeCombos[rnd.Next(edgeCombos.Count)]); skill = true; }
                    else if (r < 0.45 && (!shGate || sh >= SkillSh)) { combo = new List<string>(Pick(mv.Skills)); skill = true; }   // §353 杀气不够不放技能
                    else combo = new List<string>(Pick(mv.Combos));
                }
                events.Add(new Ev { Id = ++evId, T = tnow + lead, Name = combo[0] });
                lastMove = combo[0]; actSince = -1;
                if (comboAction != null && lastMove == "GA_Hun_Jump_C" && hopT0 < 0) hopT0 = tnow;      // §509 木桩那套的跳跃招：跳起来
                combo.RemoveAt(0);
                if (combo.Count > 0 && comboAction != null) nextHit = tnow + lead + CombatGap(ld, lv, comboAction, lastMove);
                else if (combo.Count > 0) nextHit = tnow + lead + (hopT0 >= 0 ? 0.4 : (skill ? 0.9 : 0.55) * lv.Chain);
                else
                {
                    nextHit = tnow + (1.2 + rnd.NextDouble() * ((skill ? 2.5 : 2.0) - 1.2)) * lv.Gap;
                    if (rnd.NextDouble() < lv.StanceP)
                    {
                        if (mv.Stance != null) events.Add(new Ev { Id = ++evId, T = tnow + 0.6, Name = mv.Stance });
                        guardUntil = tnow + 2.1;
                    }
                }
            }
            hopH = 0; hopV = 0;
            if (hopT0 >= 0)
            {
                double ht = tnow - hopT0;
                hopH = HopVz * ht - HopG * ht * ht / 2; hopV = HopVz - HopG * ht;
                if (hopH <= 0 && ht > 0.05) { hopT0 = -1; hopH = 0; hopV = 0; }
            }
            events.RemoveAll(e => tnow - e.T >= 2.0);
            var ev = new StringBuilder();
            foreach (var e in events)
                if (e.T <= tnow) ev.Append(ev.Length > 0 ? "," : "").Append(e.Id).Append(':').Append(e.Name);
            return ev.ToString();
        }

        // follow = false（§354 AI 不跟随）：已经摆好了就原地不动，离多远都不瞬移；第一次（fpos 还是 null）照旧摆到你面前
        internal void StepApproach(double dt, double px, double py, double yaw, double[] spot, bool hold, out double vx, out double vy, out double holdZ, bool follow = true)
        {
            vx = 0; vy = 0; holdZ = double.NaN;
            if (spot != null) { fpos = new[] { spot[0], spot[1] }; holdZ = spot[2]; }
            else if (!follow && fpos != null) { }
            else if (hold && fpos != null && Math.Sqrt((fpos[0] - px) * (fpos[0] - px) + (fpos[1] - py) * (fpos[1] - py)) <= JumpDist) { }
            else if (fpos == null || Math.Sqrt((fpos[0] - px) * (fpos[0] - px) + (fpos[1] - py) * (fpos[1] - py)) > JumpDist)
            {
                double r = yaw * Math.PI / 180;
                fpos = new[] { px + Dist * Math.Cos(r), py + Dist * Math.Sin(r) };
            }
            else
            {
                double ddx = px - fpos[0], ddy = py - fpos[1];
                double d = Math.Sqrt(ddx * ddx + ddy * ddy);
                if (d > Dist + 50)
                {
                    double step = Math.Min(Walk * dt, d - Dist);
                    vx = ddx / d * Walk; vy = ddy / d * Walk;
                    fpos[0] += ddx / d * step; fpos[1] += ddy / d * step;
                }
                else if (d > 0 && d < Dist * 0.4)
                {
                    double step = Walk * 0.5 * dt;
                    vx = -ddx / d * Walk * 0.5; vy = -ddy / d * Walk * 0.5;
                    fpos[0] -= ddx / d * step; fpos[1] -= ddy / d * step;
                }
            }
        }

        internal string BuildPacketBody(Dictionary<string, string> me, double x, double y, double z, double face, double vx, double vy, Loadout ld, string evStr, double hpm, string resStr, int deadVal, double shm, double hopV, string wcs)
        {
            var sb = new StringBuilder();
            sb.Append("v=2\nseq=").Append(seq).Append("\nmap=").Append(Get(me, "map"))
              .Append("\nx=").Append(F1(x)).Append("\ny=").Append(F1(y)).Append("\nz=").Append(F1(z))
              .Append("\nyaw=").Append(F1(face)).Append("\nvx=").Append(F1(vx)).Append("\nvy=").Append(F1(vy))
              .Append("\nw=").Append(ld.Fam).Append("\nev=").Append(evStr).Append("\nhp=").Append(F1(hp)).Append("\nhpm=").Append(F1(hpm))
              .Append("\nres=").Append(resStr).Append("\nmt=\narena=\ndead=").Append(deadVal).Append("\nrdy=1\nquit=0\natt=").Append(Get(me, "att"))
              .Append("\nwc=").Append(ld.Wc).Append("\narm=1\nlk=1\nsq=").Append(F1(sh))
              .Append("\nshm=").Append(F1(shm))
              .Append("\nai=1")
              .Append("\nair=").Append(hopT0 >= 0 ? 1 : 0).Append("\nvz=").Append(F1(hopV)).Append('\n');
            if (wcs.Length > 0) sb.Append("wcs=").Append(wcs).Append('\n');
            if (ld.Outfit.Length > 0) sb.Append("of=").Append(ld.Outfit).Append(":0:0\n");
            sb.Append("med=").Append(medN).Append(':').Append(medAnim).Append('\n');
            if (ld.Acc != null)
            {
                var pas = new List<string>();
                foreach (var n in Get(me, "pas").Split(',')) if (n.StartsWith("GA_Talent_")) pas.Add(n);
                foreach (var n in ld.Acc.Split(',')) if (n.Length > 0) pas.Add(n);
                sb.Append("pas=").Append(string.Join(",", pas)).Append('\n');
            }
            var back = BackFrom;
            if (back != null) sb.Append("aiback=").Append(back.Replace("\r", " ").Replace("\n", " ")).Append('\n');
            return sb.ToString();
        }

        void Run()
        {
            lastT = Now();
            nextHit = lastT + 3;
            string abilText = ReadAbilText(abilFile, Log);
            while (!stop)
            {
                var t = mb != null ? mb.TakeLatestRemote() : null;     // 没有新包就沿用上一个（以前文件也是一直在那里）
                if (t != null) lastMe = AiKv.Parse(t);
                var me = lastMe;
                double due;
                if (me != null && me.ContainsKey("x"))
                {
                    try { Step(me, abilText); } catch (Exception ex) { Log("AI: " + ex.Message); }
                    due = lastT + 1.0 / Hz;
                }
                else due = Now() + 1.0 / Hz;
                while (!stop)
                {
                    double left = due - Now();
                    if (left <= 0) break;
                    Thread.Sleep(Math.Max(1, Math.Min(5, (int)(left * 1000))));
                }
            }
        }

        T Pick<T>(T[] a) { return a[rnd.Next(a.Length)]; }

        // §238 主机状态包的 asp=（主机 x:y:z:地面z、客机 x:y:z:地面z、半距、朝向）→ 客机点 {x, y, z}；格式不对 = null
        static double[] AspGuest(string asp)
        {
            var p = (asp ?? "").Split(':');
            if (p.Length != 10) return null;
            var v = new double[10];
            for (int i = 0; i < 10; i++)
                if (!double.TryParse(p[i], NumberStyles.Float, CultureInfo.InvariantCulture, out v[i])) return null;
            return new[] { v[4], v[5], v[6] };
        }

        // 一帧：照 fake_remote.py main() 的循环体（--ai on、客机、跟着走、照抄你的攻击属性 / 影之武装 / 最大血量）
        void Step(Dictionary<string, string> me, string abilText)
        {
            double yaw = Num(me, "yaw", 0), px = Num(me, "x", 0), py = Num(me, "y", 0), pz = Num(me, "z", 0);
            double tnow = Now();
            double dt = Math.Min(tnow - lastT, 0.2);
            lastT = tnow;
            // 对局流程跟你（主机）的 mt=：倒计时 / 空闲时补满血，新回合重新算
            var mt = Get(me, "mt").Split(':');
            int mround;
            string mstate = "";
            if (mt.Length > 1 && int.TryParse(mt[1], out mround)) mstate = mt[0];
            else mround = 0;
            // §238 倒计时：站到主机发来的客机开战点（asp= 第 5–7 个数）不动、不出招；没有开战点（旧版模组 / 场地放不下）就原地不动
            bool hold = mstate == "cd";
            var lv = LevelOf(Level);
            bool dummy = lv.Dummy;                           // §342 木桩：一直按"倒计时站着不动"走（离你超过 30 米 / 换图才挪到你面前）
            if (previousDummy.HasValue && previousDummy.Value != dummy)
            {
                combo.Clear(); events.Clear(); nextHit = tnow + 0.3; trainingSignature = null;
            }
            previousDummy = dummy;
            // §456 木桩"自动归位"（用户 11-26）：准备后进入对局的那一下（第 1 回合倒计时）归位一次，之后不再归位、也不跟着你走
            bool dummyReturn = DummyReturnNow(dummy, Load.Train("trainReturn"), hold, mround);
            double[] spot = hold && (!dummy || dummyReturn) ? AspGuest(Get(me, "asp")) : null;
            double vx, vy, holdZ;
            bool follow = Load.Follow && !dummy;                                                              // §354
            string map = Get(me, "map");
            if (!follow && map.Length > 0 && map != stayMap) { if (stayMap != null) fpos = null; stayMap = map; }     // 换图：重新摆到你面前
            if (dummy && !follow && map.Length > 0 && fpos != null)
            {
                var actual = Get(me, "trainPos").Split(':');
                double ax, ay, az;
                if (actual.Length == 3 && double.TryParse(actual[0], NumberStyles.Float, CultureInfo.InvariantCulture, out ax)
                    && double.TryParse(actual[1], NumberStyles.Float, CultureInfo.InvariantCulture, out ay)
                    && double.TryParse(actual[2], NumberStyles.Float, CultureInfo.InvariantCulture, out az)
                    && !double.IsNaN(ax) && !double.IsNaN(ay) && !double.IsNaN(az)
                    && Math.Abs(ax) < 1e9 && Math.Abs(ay) < 1e9 && Math.Abs(az) < 1e9)
                {
                    fpos[0] = ax; fpos[1] = ay;
                    if (hopT0 < 0) stayZ = az; // Air feedback includes our hop; do not add it twice.
                }
            }
            var fpos0 = fpos;
            StepApproach(dt, px, py, yaw, spot, hold || dummy, out vx, out vy, out holdZ, follow);
            if (!follow)
            {
                // 站着不动时高度定住（以前跟你的高度走：你跳起来 / 上坡它跟着上下）；刚摆到你面前用你那时的高度，开战点用开战点的
                if (!double.IsNaN(holdZ)) stayZ = holdZ;
                else if (fpos != fpos0 || double.IsNaN(stayZ)) stayZ = pz;
                holdZ = stayZ;
            }
            else stayZ = double.NaN;
            double x = fpos[0], y = fpos[1];
            double face = Math.Atan2(py - y, px - x) * 180 / Math.PI;
            seq++;
            double hpm = Num(me, "hpm", 3085.5);
            if (hpm <= 0) hpm = 3085.5;
            double shm = Num(me, "shm", 800);
            if (shm <= 0) shm = 800;
            shGate = me.ContainsKey("psq");                                  // §353
            if (shGate) sh = Math.Max(0, Math.Min(shm, Num(me, "psq", sh < 0 ? shm : sh)));
            else sh = sh < 0 ? shm : Math.Min(shm, sh + 150 * dt);
            var ld = Load;
            // §342 木桩对局外也扣血（血条看得到掉了多少），只在倒计时 / 换回合时补满
            if (hp < 0 || (!dummy && (mstate == "" || mstate == "idle")) || mstate == "cd" || mround != curRound)
            {
                hp = hpm; dead = 0; curRound = mround; medLeft = dummy ? 0 : ld.Potions;
            }
            if (dummy)
            {
                if (previousChi >= 0 && sh < previousChi - 0.5) lastChiLoss = tnow;
                previousChi = sh;
                if (ld.Train("trainAiHp") == "1") { hp = hpm; dead = 0; }
                else if (ld.Train("trainHpRegen") == "1" && lastHpLoss >= 0 && tnow - lastHpLoss >= 5) { hp = hpm; dead = 0; }
                // §456 木桩的"无限杀气"只看杀气状态（locked）；以前另有一个"无限杀气"开关（trainAiChi），木桩里撤了、不再看它
                if (ld.Train("trainChi") == "locked") sh = shm;
                else if (ld.Train("trainChi") == "empty") sh = 0;
                else if (ld.Train("trainChi") == "refill" && lastChiLoss >= 0 && tnow - lastChiLoss >= 5) { sh = shm; trainChiEpoch++; lastChiLoss = -1; }
            }
            if (ld.Train("trainAiHp") == "1") { hp = hpm; dead = 0; }
            if (!dummy && ld.Train("trainAiChi") == "1") sh = shm;
            string wcs;
            SyncWeaponAndEdge(ld, me, abilText, out wcs);
            bool near = Math.Sqrt((px - x) * (px - x) + (py - y) * (py - y)) <= Reach;
            double hopH, hopV;
            if (dummy) guardUntil = 0;                       // 从别的难度换过来时可能还举着架势
            bool busyNow = !dummy && Get(me, "pst") == "1" && mstate == "fight";     // §352
            pupBusyKind = busyNow ? Get(me, "pstk") : "";
            if (busyNow != pupBusy)
            {
                pupBusy = busyNow;
                if (busyNow) { guardUntil = Math.Min(guardUntil, tnow); busyN++; }
            }
            string evStr = dummy
                ? AdvanceTraining(tnow, hold, Get(me, "pst") == "1" || Get(me, "trainBusy") == "1" || (dummyBrokeAt >= 0 && tnow - dummyBrokeAt < BreakStun), ld, abilText, out hopH, out hopV)
                : AdvanceCombat(tnow, hold, near, dead == 0 && !pupBusy, dead == 0 && !pupBusy, mstate, Get(me, "medok"), hpm, ld, out hopH, out hopV, Get(me, "trainBusy") == "1", abilText);
            if (dummy && ld.Train("trainGuard") != "none" && dead == 0 && ld.Train("trainChi") != "empty") guardUntil = tnow + 0.2;

            // 你的每一刀：按难度的权重随机回报 中招 / 精防 / 普防（举着架势时只有精防 / 普防），晚 ResDelay 秒。
            // §107 模组发了 tc=（你哪几招在游戏里真的碰到了 AI 的身体）：只有碰到的招才掷结果，TouchWait 秒内没碰到 = 落空；
            // 旧版模组没有 tc= → 照旧每招都掷（以前对着空气砍 AI 也掉血就是这个）
            if (dummy) ReadDummyGuard(me, tnow);
            bool dummyHold = dummy && ld.Train("trainGuard") == "hold";
            bool dummyPerfect = dummy && ld.Train("trainGuard") == "perfect";
            bool touchInfo = me.ContainsKey("tc");
            var touched = new HashSet<int>();
            foreach (var tid in Get(me, "tc").Split(',')) { int v; if (int.TryParse(tid, out v)) touched.Add(v); }
            bool actInfo = me.ContainsKey("act");             // §352 你还在放的攻击招
            var acting = new HashSet<int>();
            foreach (var tid in Get(me, "act").Split(',')) { int v; if (int.TryParse(tid, out v)) acting.Add(v); }
            foreach (var part in Get(me, "ev").Split(','))
            {
                int i = part.IndexOf(':'), atk;
                if (i <= 0 || !int.TryParse(part.Substring(0, i), out atk) || answered.ContainsKey(atk)) continue;
                string evn = part.Substring(i + 1);
                bool summon = IsSummonCast(evn);                 // §350
                if (!summon && !IsAttack(evn)) continue;
                // §350 召唤招：没有 tc= 的旧版模组照旧不掷（召唤招本身不出刀）；碰到了一律算中招（召出来的东西不按难度防）
                if (summon && !touchInfo) continue;
                answered[atk] = new Ans { Rid = ++resId, Name = evn, Seen = tnow, Kind = touchInfo ? null : Roll(lv, tnow, atk), Summon = summon, Linger = IsLingerCast(evn), Sword = IsSwordCast(evn) };
            }
            var redAttacks = new HashSet<string>(Get(me, "tred").Split(','));
            foreach (var kv in answered)
            {
                var a = kv.Value;
                if (dummy && ld.Train("trainDodge") == "1" && redAttacks.Contains(kv.Key.ToString(CultureInfo.InvariantCulture)))
                {
                    if (a.Kind == null && touched.Contains(kv.Key))
                    {
                        var dodge = TrainingDodgeMove(abilText, ld.Fam);
                        if (dodge != null)
                        {
                            a.Kind = "miss"; a.Seen = tnow - ResDelay; a.Late = false;
                            events.Add(new Ev { Id = ++evId, T = tnow, Name = dodge });
                        }
                    }
                    if (a.Kind == "miss") continue;
                }
                if (a.Kind == "miss" && a.Late && touched.Contains(kv.Key))     // §351 落空后又碰到：改判，结果号不变
                {
                    a.Late = false; a.Kind = a.Summon || a.Linger || a.Sword ? "hit" : Roll(lv, tnow, kv.Key); a.Seen = tnow - ResDelay + TouchDelay;   // §378 石蒜花晚炸 = 中招；§388 飞剑晚到 = 中招
                    Log(AiHost.T("AI：你的第 " + kv.Key + " 招先判落空、后来碰到了，改判 " + a.Kind, "AI: your move #" + kv.Key + " hit late, now " + a.Kind));
                    continue;
                }
                if (a.Kind != null) continue;
                if (touched.Contains(kv.Key)) { a.Kind = a.Summon ? "hit" : Roll(lv, tnow, kv.Key); a.Seen = tnow - ResDelay + TouchDelay; }
                else if (a.Summon ? tnow - a.Seen >= SummonTouchWait
                         : a.Sword ? ((tnow - a.Seen >= SwordTouchWait && (!actInfo || !acting.Contains(kv.Key))) || tnow - a.Seen >= ActMax)   // §388 等飞剑
                         : actInfo ? (tnow - a.Seen >= TouchWait && !acting.Contains(kv.Key)) || tnow - a.Seen >= ActMax     // §352
                         : tnow - a.Seen >= TouchWait) { a.Kind = "miss"; a.Seen = tnow - ResDelay; a.Late = touchInfo; }      // §382 召唤招也能改判
            }
            // §115 模组发了 td=<招式号:累计伤害>（你这招在游戏里打在替身身上的真实伤害，已乘伤害倍率 / 武器平衡）：中招按它扣，
            // 多段招后几段累计变大 → 同一条结果的数变大（模组报"追加命中"）、AI 补扣差值。旧版模组没有 td= → 照旧每招 400
            bool dmgInfo = me.ContainsKey("td");
            foreach (var part in Get(me, "td").Split(','))
            {
                int i = part.IndexOf(':'), atk; double d; Ans a;
                if (i <= 0 || !int.TryParse(part.Substring(0, i), out atk) || !answered.TryGetValue(atk, out a)) continue;
                if (!double.TryParse(part.Substring(i + 1), NumberStyles.Float, CultureInfo.InvariantCulture, out d)) continue;
                a.Dmg = Math.Max(a.Dmg, d); a.Last = tnow;
            }
            // 要比 main.lua 的 EV_KEEP（1.5 秒）长，否则还在 ev 里的招式过期后会被当成新招再报一次中招；
            // §115 还在 td= 里的（大招打了好几秒）不过期，不然后几段没处记
            var old = new List<int>();
            // §363 判完了、招还在 act= 里放（偃月刀大招：第一下拉人判中招 400，被拉开 3–4 秒后才砍下那一刀）别丢：
            // 以前判完 3 秒就丢，后面那刀的 td= 找不到这条结果、整招只剩 400（用户 11-16"第一下打到，第二下砍刀没伤害"）
            foreach (var kv in answered)
                if (tnow - Math.Max(kv.Value.Seen, kv.Value.Last) >= (kv.Value.Kind == null ? ActMax + 1.0 : kv.Value.Summon || kv.Value.Linger || kv.Value.Sword ? SummonKeep : kv.Value.Late ? LateTouch : 3.0)   // §378 Linger；§388 飞剑
                    && !(kv.Value.Kind != null && actInfo && acting.Contains(kv.Key) && tnow - kv.Value.Seen < ActMax + 1.0)) old.Add(kv.Key);   // §350 / §351 / §352 还没判的（act= 里还在放）别先丢了
            foreach (var k in old) answered.Remove(k);
            // §86 伤害倍率：游戏是主机，按它包里的 dm= 缩放你砍中 AI 的那 400（旧版 / 坏值 = 100%）
            // §366 按范围认（同 main.lua §213 / 武林盟主 10–1000），不按档位表：盟主 dm=35 以前不在表里 → 退回值按 100% 扣 400
            double dm = Num(me, "dm", 100), dmg = ResDmg * (dm >= 10 && dm <= 1000 ? dm : 100) / 100;
            var res = new StringBuilder();
            foreach (var kv in answered)
            {
                var a = kv.Value;
                if (a.Kind == null || tnow - a.Seen < ResDelay) continue;
                // 木桩普通格挡：判了普防、还没回报的，回报前再看一眼（破防动作 / 杀气常比碰到晚一两帧到）
                if (dummyHold && a.Kind == "block" && !counted.Contains(a.Rid) && DummyHoldFails(kv.Key, tnow)) a.Kind = "hit";
                if (dummyPerfect && a.Kind == "parry" && !counted.Contains(a.Rid) && DummyUnblockable(kv.Key)) a.Kind = "hit";     // §456 tred= / tunb= 常比碰到晚一两帧
                if (dummyHold && a.Kind == "hit" && dummyBrkIds.Contains(kv.Key) && !dummyRedIds.Contains(kv.Key)) a.Broke = true;   // 记住：之后 tbrk= 里没了也不退回 400
                bool brkHit = a.Broke;
                if (a.Kind == "hit" && a.Dmg <= 0)
                {
                    if (a.Summon) continue;                                           // §350 召唤物只按 td= 报的真实掉血，不退回 400
                    if (brkHit)                                                       // 破防的那一刀：游戏掉多少算多少，没掉 = 中招 -0（同 §347），不退回 400
                    {
                        if (dmgInfo && tnow - a.Seen < ResDelay + DmgWait) continue;
                        goto Emit;
                    }
                    if (dmgInfo && tnow - a.Seen < ResDelay + DmgWait) continue;     // §115 等 td= 报伤害
                    a.Dmg = dmg;                                                      // 旧版模组 / 等不到：400
                }
                Emit:
                res.Append(res.Length > 0 ? "," : "").Append(a.Rid).Append(':').Append(kv.Key).Append(':').Append(a.Kind).Append(':')
                   .Append(a.Kind == "hit" ? AiKv.F(a.Dmg, "0") : "0");
                if (counted.Add(a.Rid) && !shGate && (a.Kind == "block" || a.Kind == "parry")) sh = Math.Max(0, sh - (a.Kind == "block" ? 300 : 100));   // §353 杀气以替身为准时不自己扣
                if (a.Kind == "hit" && a.Dmg > a.Paid + 0.5)
                {
                    if (dummy && mstate != "cd")
                    {
                        lastHpLoss = tnow;
                        if (ld.Train("trainAiHp") != "1") hp = Math.Max(0, hp - (a.Dmg - a.Paid));
                        if (hp <= 0)
                        {
                            if (ld.Train("trainHpRegen") != "1") dead = Math.Max(1, mround);
                        }
                    }
                    else if (mstate == "fight" && dead == 0 && ld.Train("trainAiHp") != "1")
                    {
                        hp = Math.Max(0, hp - (a.Dmg - a.Paid));
                        if (hp <= 0) { dead = mround; Log(AiHost.T("AI：第 " + mround + " 回合被打倒", "AI: knocked down in round " + mround)); }
                    }
                    a.Paid = a.Dmg;
                }
            }
            if (counted.Count > 5000) counted.Clear();     // 结果号只增不减，旧的早就不在 answered 里了

            if (dummy && ld.Acc == null) { ld = ld.Clone(); ld.Acc = ""; }      // §342 木桩默认不带饰品（AI 装备里自选了饰品就用自选的）
            var body = BuildPacketBody(me, x, y, (double.IsNaN(holdZ) ? pz : holdZ) + hopH, face, vx, vy, ld, evStr, hpm, res.ToString(), dead, shm, hopV, wcs);
            if (dummy)
            {
                body += "dummy=1\nsqp=1\ntrainChiEpoch=" + trainChiEpoch + "\ntrainUnsupported=" + trainingUnsupported + "\n";
                foreach (var entry in ld.Training)
                {
                    if (entry.Key == "trainHold" || entry.Key.StartsWith("trainGap", StringComparison.Ordinal)) continue;     // §475 出招节奏只在联机程序里用，不进状态包
                    body += entry.Key + "=" + (entry.Key == "trainAiChi" ? "0" : entry.Value) + "\n";     // §456 木桩不看"无限杀气"开关
                }
                var releases = new List<string>();
                foreach (var e in events) if (e.HoldSec > 0 && tnow >= e.T + e.HoldSec) releases.Add(e.Id + ":" + AiKv.F(e.HoldSec, "0.0"));
                body += "rel=" + string.Join(",", releases) + "\n";
            }
            else body += "sqp=1\ntrainAiHp=" + ld.Train("trainAiHp") + "\ntrainAiChi=" + ld.Train("trainAiChi") + "\n";                         // §353 交手中替身杀气按游戏自己的（模组别补满）                 // §342 游戏据此：不按回合时限判负、替身本机一直留伤害余量、面板写木桩
            if (mb != null) mb.SetLocal(body);
        }
    }
}
