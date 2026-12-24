// Levels.cs —— 登楼的自定义关卡（12-23）：看列表 / 下载 / 上传 / 撤下 / 报最高进度。协议见 exts/ranked/server/pbz-levels.mjs 文件头。
// 签名、重发、收包都用 Ranked.cs 里 RankClient 那套（Signed / Queue / Raw）。
// 关卡内容（最多 6 KB）不进状态文件：下载好写 net\tower_dl.txt（第一行 编号\t指纹\t名字\t作者，第二行内容），上传前由模组写 net\tower_up.txt（第一行名字，第二行内容）。
// 回话键（lobby.txt 的 x.ranked.*，字段用 ~ 分开，基底会把 | 换掉）：
//   vl=<第几次>~<页>~<总页数>~<总数>~<我的编号>~<排序>~<几行>；vl1..vl8=<一行 12 项>；vlerr=<第几次>（一直没回）
//   vg=<第几次>~<编号>~<指纹>~ok / none / fail；vp=<第几次>~ok / same / del / bad / full / fail~<编号>~<指纹>
using System;
using System.Collections.Generic;
using System.IO;

namespace ForNet
{
    partial class RankClient
    {
        const double AskEvery = 1.2;
        const int AskTimes = 6;
        string dirNet = "";

        int vlSeq, vlTry, vlPage = 1; string vlSort = "new"; bool vlWait; DateTime vlAt;
        string[][] vlParts; string vlHead = "";
        int vgSeq, vgTry; string vgId = "", vgRev = "", vgName = "", vgAuthor = ""; string[] vgParts; DateTime vgAt; bool vgWait;
        int vpSeq; string vpRev = ""; bool vpWait; DateTime vpUntil;

        static string Seg(string s) { return (s ?? "").Replace("~", " ").Replace("|", " ").Replace("\t", " ").Replace("\r", " ").Replace("\n", " "); }

        public void LevelList(int page, string sort)
        {
            vlPage = Math.Max(1, page); vlSort = sort == "hot" ? "hot" : "new";
            vlParts = null; vlHead = ""; vlWait = true; vlTry = 0; vlAt = DateTime.MinValue;
        }
        public void LevelGet(string id)
        {
            vgId = Seg(id); vgRev = ""; vgParts = null; vgWait = true; vgTry = 0; vgAt = DateTime.MinValue;
        }
        void GotDone(string how)
        {
            vgWait = false;
            Host.Reply("vg", (++vgSeq) + "~" + vgId + "~" + vgRev + "~" + how);
        }
        void PutDone(string how, string id)
        {
            vpWait = false;
            pend.RemoveAll(p => p.Kind == "vput" || p.Kind == "vdel");
            Host.Reply("vp", (++vpSeq) + "~" + how + "~" + Seg(id) + "~" + vpRev);
        }
        public void LevelPut(string rev)
        {
            try
            {
                var t = File.ReadAllText(Path.Combine(dirNet, "tower_up.txt"), Kv.Utf8).Replace("\r", "").Split('\n');
                string name = Clean(t[0]).Replace("~", " "), data = t.Length > 1 ? t[1] : "";
                if (data.Length == 0 || data.Length > 6000 || name.Length == 0) { vpRev = rev; PutDone("bad", ""); return; }
                pend.RemoveAll(p => p.Kind == "vput" || p.Kind == "vdel");
                vpRev = rev; vpWait = true; vpUntil = DateTime.UtcNow.AddSeconds(30);
                const int size = 800;
                int n = (data.Length + size - 1) / size;
                for (int i = 0; i < n; i++)
                    Queue("vput", rev, i.ToString(), "RVPUT", Pid, "", rev, i.ToString(), n.ToString(), name, data.Substring(i * size, Math.Min(size, data.Length - i * size)));
            }
            catch (Exception ex) { Log(L.T("读不了要上传的关卡：", "Can't read the level to upload: ") + ex.Message); PutDone("fail", ""); }
        }
        public void LevelDel()
        {
            pend.RemoveAll(p => p.Kind == "vput" || p.Kind == "vdel");
            vpRev = "-"; vpWait = true; vpUntil = DateTime.UtcNow.AddSeconds(30);
            Queue("vdel", "-", "del", "RVDEL", Pid, "");
        }
        static bool IsHex(string s) { return System.Text.RegularExpressions.Regex.IsMatch(s ?? "", "^[0-9a-fA-F]{1,16}$"); }
        static string Num(string x) { long v; return long.TryParse((x ?? "").Trim(), out v) && v >= 0 ? v.ToString() : "0"; }
        string RunId() { var b = new byte[6]; System.Security.Cryptography.RandomNumberGenerator.Fill(b); return Hex(b); }
        // 这个关卡打到第几层（服务器只留最高的一条）
        public void LevelRec(string id, string rev, string floor, string sec, string mate, string mateNick)
        {
            if (!IsHex(id) || !IsHex(rev)) return;
            var mn = Seg(mateNick).Trim(); if (mn.Length > 24) mn = mn.Substring(0, 24);
            var run = RunId();
            Queue("vrec", run, "v", "RVREC", Pid, "", run, id, rev, Num(floor), Num(sec), mn.Length > 0 ? (IsHex(mate) ? mate : "") + "~" + mn : "");
            Log(L.T("自定义关卡的进度已提交：", "Custom level progress submitted: ") + Num(floor));
        }

        void LevelTick(DateTime now)
        {
            if (vlWait && (now - vlAt).TotalSeconds > AskEvery)
            {
                if (vlTry++ >= AskTimes) { vlWait = false; Host.Reply("vlerr", (++vlSeq).ToString()); }
                else { vlAt = now; Raw("PBZS|RVLIST|" + vlPage + "|" + Pid + "|" + vlSort); }
            }
            if (vgWait && (now - vgAt).TotalSeconds > AskEvery)
            {
                if (vgTry++ >= AskTimes * 2) GotDone("fail");
                else
                {
                    vgAt = now;
                    if (vgParts == null) Raw("PBZS|RVGET|" + vgId + "|0");
                    else for (int i = 0; i < vgParts.Length; i++) if (vgParts[i] == null) Raw("PBZS|RVGET|" + vgId + "|" + i);
                }
            }
            if (vpWait && now > vpUntil) { PutDone("fail", ""); Log(L.T("上传关卡：服务器没回应（版本旧？）", "Level upload: no reply from the server (old version?)")); }
        }

        // 返回 true = 是关卡的包
        bool LevelReceive(string[] f, string[] lines, string text)
        {
            switch (f[1])
            {
                case "RVLISTS":      // 页|总页数|总数|我的编号|第几段|几段
                    {
                        int part, parts;
                        if (!vlWait || f.Length < 8 || !int.TryParse(f[6], out part) || !int.TryParse(f[7], out parts) || parts < 1 || parts > 8 || part < 1 || part > parts) return true;
                        if (f[2] != vlPage.ToString() && f[2] != f[3]) return true;      // 上一次翻页迟到的
                        var head = f[2] + "~" + f[3] + "~" + f[4] + "~" + f[5];
                        if (vlParts == null || vlParts.Length != parts || vlHead != head) { vlParts = new string[parts][]; vlHead = head; }
                        var rows = new List<string>();
                        for (int i = 1; i < lines.Length; i++)
                        {
                            var c = lines[i].Split('\t');
                            if (c.Length < 12) continue;
                            for (int k = 0; k < c.Length; k++) c[k] = Seg(c[k]);
                            rows.Add(string.Join("~", c, 0, 12));
                        }
                        vlParts[part - 1] = rows.ToArray();
                        foreach (var x in vlParts) if (x == null) return true;
                        vlWait = false;
                        int n = 0;
                        foreach (var x in vlParts) foreach (var row in x) if (n < 8) Host.Reply("vl" + (++n), row);
                        Host.Reply("vl", (++vlSeq) + "~" + head + "~" + vlSort + "~" + n);
                        return true;
                    }
                case "RVNONE":
                    if (vgWait && f.Length > 2 && f[2] == vgId) GotDone("none");
                    return true;
                case "RVDATA":       // 编号|指纹|第几片|几片|名字|作者|内容
                    {
                        int i, n;
                        if (!vgWait || f.Length < 9 || f[2] != vgId || !int.TryParse(f[4], out i) || !int.TryParse(f[5], out n) || n < 1 || n > 20 || i < 0 || i >= n) return true;
                        if (vgParts == null || vgRev != f[3] || vgParts.Length != n) { vgParts = new string[n]; vgRev = f[3]; vgAt = DateTime.MinValue; }      // 下到一半作者换了新的：从头来
                        vgName = Seg(f[6]); vgAuthor = Seg(f[7]);
                        vgParts[i] = f[8];
                        foreach (var x in vgParts) if (x == null) return true;
                        try
                        {
                            File.WriteAllText(Path.Combine(dirNet, "tower_dl.txt"), vgId + "\t" + vgRev + "\t" + vgName + "\t" + vgAuthor + "\n" + string.Concat(vgParts) + "\n", Kv.Utf8);
                            var run = RunId();
                            Queue("vgot", run, "v", "RVGOT", Pid, "", run, vgId, vgRev);
                            GotDone("ok");
                        }
                        catch (Exception ex) { Log(L.T("存不了下载的关卡：", "Can't save the level: ") + ex.Message); GotDone("fail"); }
                        return true;
                    }
                case "RVOK":         // 指纹|ok / same / bad / full / del|编号
                    if (vpWait && f.Length >= 5 && f[2] == vpRev) PutDone(f[3], f[4]);
                    return true;
            }
            return false;
        }
    }
}
