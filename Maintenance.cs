using System;
using System.Collections;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

namespace BackpackMods
{
    // 更新入口与原版安装分开。已登记的组合不重新枚举、导入或选择插件。
    internal sealed class Maintenance
    {
        internal const string Version = "1.2.3";
        readonly string directory, name, local, kit;
        internal readonly Installer Desktop;
        readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = 16384, RecursionLimit = 8 };

        internal Maintenance(string folder, string executable)
        {
            directory = Path.GetFullPath(folder);
            name = executable;
            local = Path.Combine(directory, ".bpb-private");
            kit = Path.Combine(local, "local-v1");
            Desktop = new Installer(directory, executable);
        }

        internal sealed class State
        {
            internal string Hash, Folder, Record;
            internal string[] Archives, Enabled;
            internal Installer.State Public;
            internal bool Private { get { return Public == null; } }
            internal bool Original { get { return Hash == Pck.Original; } }
        }

        internal static bool Digest(string text)
        {
            return text != null && Regex.IsMatch(text, @"\A[a-f0-9]{64}\z");
        }

        static string[] Strings(object value, bool hashes)
        {
            var items = value as ArrayList;
            Pck.Check(items != null && items.Count <= 32, "安装记录中的项目无效。");
            var values = items.Cast<object>().Select(x => x as string).ToArray();
            Pck.Check(values.All(x => x != null && (hashes ? Digest(x) :
                Regex.IsMatch(x, @"\A[a-z][a-z0-9_]{0,47}\z"))) &&
                values.Distinct().Count() == values.Length, "安装项目编号或摘要不符。");
            return values;
        }

        internal State Inspect()
        {
            for (var d = new DirectoryInfo(directory); d != null; d = d.Parent) Installer.Plain(d.FullName);
            foreach (string p in new[] { Desktop.Target, Path.Combine(directory, name + ".exe"), local, kit })
                Installer.Plain(p);
            if (!Directory.Exists(kit))
            {
                var seen = Desktop.Inspect();
                return new State { Hash = seen.Hash, Public = seen, Archives = seen.Archives,
                    Folder = Desktop.Folder, Enabled = new string[0] };
            }
            Pck.Check(File.Exists(Path.Combine(directory, name + ".exe")) && File.Exists(Desktop.Target),
                "缺少游戏文件。");
            string hash = Pck.Sha(Desktop.Target);
            string record = Path.Combine(kit, hash + ".json"), backup = Path.Combine(kit, "official.bin");
            Installer.Plain(record);
            Installer.Plain(backup);
            Pck.Check(File.Exists(record) && new FileInfo(record).Length <= 16384 &&
                File.Exists(backup) && Pck.Sha(backup) == Pck.Original,
                "本机组合或原版备份未通过校验，请使用原管理器维护。");
            var doc = json.Deserialize<Dictionary<string,object>>(File.ReadAllText(record, Pck.Utf8));
            Pck.Check(doc != null && doc.ContainsKey("market") && doc.ContainsKey("sha256") &&
                (string)doc["sha256"] == hash && (string)doc["market"] == "1.0.0" &&
                doc.ContainsKey("archives") && doc.ContainsKey("enabled"), "不支持此本机安装记录。");
            var state = new State { Hash = hash, Folder = kit, Record = Pck.Sha(record),
                Archives = Strings(doc["archives"], true), Enabled = Strings(doc["enabled"], false) };
            Pck.Check(state.Archives.Length + state.Enabled.Length <= 32, "本机项目过多。");
            return state;
        }

        static void Same(State a, State b)
        {
            Pck.Check(a.Hash == b.Hash && a.Private == b.Private && a.Record == b.Record &&
                a.Archives.SequenceEqual(b.Archives) && a.Enabled.SequenceEqual(b.Enabled),
                "游戏或安装记录已变化，请重新选择目录。");
        }

        static string Previous(State state)
        {
            return Path.Combine(state.Folder, state.Hash + ".previous");
        }

        static string Snapshot(State state, string digest)
        {
            Pck.Check(Digest(digest), "回退记录错误。");
            return Path.Combine(state.Folder, "market-rollback-" + digest + ".bin");
        }

        internal bool CanRollback(State state)
        {
            return !state.Original && File.Exists(Previous(state));
        }

        static void Publish(string path, string text)
        {
            Installer.Plain(path);
            var data = Pck.Utf8.GetBytes(text);
            if (File.Exists(path))
            {
                Pck.Check(Pck.Sha(path) == Pck.Sha(data), "已有的安装记录与更新内容不符。");
                return;
            }
            string temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                using (var file = File.Open(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    file.Write(data, 0, data.Length);
                    file.Flush(true);
                }
                File.Move(temp, path);
            }
            finally { if (File.Exists(temp)) File.Delete(temp); }
        }

        void Register(State seen, string digest)
        {
            if (seen.Private)
            {
                var path = Path.Combine(kit, seen.Hash + ".json");
                var doc = json.Deserialize<Dictionary<string,object>>(File.ReadAllText(path, Pck.Utf8));
                Pck.Check(Pck.Sha(path) == seen.Record, "本机组合记录发生变化。");
                doc["sha256"] = digest;
                doc["manager_version"] = Version;
                Publish(Path.Combine(kit, digest + ".json"), json.Serialize(doc));
            }
            else
            {
                Publish(Path.Combine(seen.Folder, digest + ".state"), "bpb.win.v1 " + digest + "\n" +
                    String.Concat(seen.Archives.Select(x => x + "\n")));
            }
        }

        internal State Apply(State seen, Mod mod, bool restore)
        {
            if (seen.Original || mod != null || restore)
            {
                Pck.Check(!seen.Private, "本机组合仅允许更新或回退管理器。");
                Same(seen, Inspect());
                Desktop.Apply(seen.Public, mod, restore);
                return Inspect();
            }
            return ChangeMarket(seen, false);
        }

        internal State ChangeMarket(State seen, bool rollback)
        {
            Installer.Closed(name);
            Pck.Check(!seen.Original, "未安装游戏内管理器。");
            Same(seen, Inspect());
            string mutex = Path.Combine(seen.Private ? local : seen.Folder, "manager.lock");
            Installer.Plain(mutex);
            using (File.Open(mutex, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
            {
                Same(seen, Inspect());
                var build = Path.Combine(seen.Folder, Guid.NewGuid().ToString("N") + ".tmp");
                string previous = Snapshot(seen, seen.Hash);
                try
                {
                    string expected;
                    if (rollback)
                    {
                        var record = Previous(seen);
                        Installer.Plain(record);
                        Pck.Check(new FileInfo(record).Length == 64, "管理器回退记录不完整。");
                        expected = File.ReadAllText(record, Pck.Utf8);
                        string copy = Snapshot(seen, expected);
                        Installer.Plain(copy);
                        Pck.Check(Pck.Sha(copy) == expected, "管理器回退文件校验失败。");
                        File.Copy(copy, build);
                    }
                    else
                    {
                        expected = ManagerUpdate.Rebuild(Desktop.Target, build, seen);
                        if (expected == seen.Hash) return seen;
                        Register(seen, expected);
                        Publish(Path.Combine(seen.Folder, expected + ".previous"), seen.Hash);
                    }
                    Installer.Plain(previous);
                    bool existing = File.Exists(previous);
                    if (existing) Pck.Check(Pck.Sha(previous) == seen.Hash, "回退副本校验失败。");
                    Pck.Check(Pck.Sha(build) == expected, "更新副本校验失败。");
                    Same(seen, Inspect());
                    Installer.Closed(name);
                    File.Replace(build, Desktop.Target, existing ? null : previous);
                    try
                    {
                        var after = Inspect();
                        Pck.Check(after.Hash == expected && seen.Private == after.Private &&
                            seen.Enabled.SequenceEqual(after.Enabled) && seen.Archives.SequenceEqual(after.Archives),
                            "管理器更新改变了本地组合。");
                        return after;
                    }
                    catch
                    {
                        if (Pck.Sha(previous) == seen.Hash && Pck.Sha(Desktop.Target) == expected)
                            File.Replace(previous, Desktop.Target, null);
                        throw;
                    }
                }
                finally { if (File.Exists(build)) File.Delete(build); }
            }
        }
    }
}
