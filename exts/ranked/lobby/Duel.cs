// Duel.cs —— 武林盟主在新版 1v1 对决房（多人房）里的记分（docs/RANKED_DUEL.md 4.3）。
// 旧版两人房靠 Ranked.cs 的 Track 从 mt= 里猜开局 / 打完；新房间由模组在事件发生时直接报（req=duel），这里只管发给服务器和兜底：
//   start  第 1 回合倒计时，我是选手 → RSTART + RFP，之后每 2 秒 RALIVE
//   score  比分变了（我:对方），只用来在两边都说自己赢时判谁领先
//   res    对手那边回报的命中统计（同旧版 res= 的格式），一段一段来
//   end    打完 / 认输 / 对手走了 → RRES2 + RSTAT；why = void 表示这一场不计
// 兜底：start 之后没等到 end，联机没了 / 换了房间 → 自动报负（退出、断开）。游戏直接没了时这里也没了，由对手报赢、服务器等 3 分钟结算。
// 对局的 sid 用房间号：两位选手可能都不是房主，房间号换房主也不变。
using System;

namespace ForNet
{
    partial class RankClient
    {
        RankSnap last;                       // 最近一次快照：模组的事件不带房间号

        public void Forget(string pid) { who.Remove(pid); whoAsked.Remove(pid); }      // 打完一场分数变了：重新问

        static bool DuelMid(string s) { int n; return int.TryParse(s, out n) && n > 0; }

        public void DuelEvent(string ev, string mid, string opp, string me, string op, string win, string why, string res)
        {
            if (!DuelMid(mid)) return;
            if (ev == "start") { DuelStart(mid, Clean(opp)); return; }
            if (cur == null || !cur.Duel || cur.Ended || cur.Mid != mid) return;
            int a, b;
            if (int.TryParse(me, out a) && int.TryParse(op, out b)) { cur.Me = a; cur.Op = b; }
            if (!string.IsNullOrEmpty(res)) Stats.Peer(res);
            if (ev != "end") return;
            why = Clean(why);
            Report(win == "1" && why != "void", why.Length == 0 || why.Length > 8 ? "end" : why);
            Host.Reply("duel", mid + ":done");
        }

        void DuelStart(string mid, string opp)
        {
            if (!last.Has || !last.MpRank || string.IsNullOrEmpty(last.RoomId))
            {
                Log(L.T("排位对局 #" + mid + "：现在不在排位房间里，这局不计分", "Ranked match #" + mid + ": not in a ranked room, not rated"));
                return;
            }
            if (opp.Length == 0 || opp == Pid) return;
            if (cur != null && cur.Duel && cur.Mid == mid && cur.Serial == last.Serial) return;      // 换地图后模组会再报一次同一场
            if (cur != null && !cur.Ended) Report(false, "quit");
            cur = new Match { Duel = true, Sid = last.RoomId, Mid = mid, Opp = opp, Serial = last.Serial };
            Stats.Start();
            ratingBefore = rating;
            Queue("start", cur.Sid, cur.Mid, "RSTART", Pid, "", cur.Sid, cur.Mid, opp);
            Host.Reply("duel", mid + ":live");
            Log(L.T("排位对局 #" + mid + " 开始", "Ranked match #" + mid + " started"));
        }

        void DuelTrack(RankSnap s, DateTime now)
        {
            // 还是同一次联机就是同一场：换房主时房间号会空一阵、服务器没接上时甚至会换一个，不能当成走了
            if (!s.Has || s.Serial != cur.Serial) { Report(false, "quit"); Host.Reply("duel", cur.Mid + ":done"); return; }
            if (!cur.FpSent)      // §210 规则指纹，同旧版：第 1 回合倒计时定下，写在状态包 rfp=<局号>:<指纹>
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
                Raw(Signed("RALIVE", Pid, cur.Sid, cur.Mid, Ts()));
            }
        }
    }
}
