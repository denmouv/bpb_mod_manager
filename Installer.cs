using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;

namespace BackpackMods
{
    internal sealed class Installer
    {
        internal const string Game = "BackpackBattles";
        internal readonly string Target, Backup, Folder;
        readonly string gameDir, gameName;
        internal Installer(string directory, string executableName)
        {
            Pck.Check(!String.IsNullOrWhiteSpace(directory), "请先选择游戏目录。");
            gameDir = Path.GetFullPath(directory);
            gameName = executableName;
            Target = Path.Combine(gameDir, gameName + ".pck");
            Folder = Path.Combine(gameDir, ".bpb-win-v1");
            Backup = Path.Combine(Folder, "official-1.1.10.bin");
        }

        internal static void Closed(string processName)
        {
            Process[] games = Process.GetProcessesByName(processName);
            foreach (var p in games) p.Dispose();
            Pck.Check(games.Length == 0, "请先关闭所有背包乱斗窗口，再重试。");
        }

        internal sealed class State
        {
            internal string Hash;
            internal string[] Archives;
            internal bool Original { get { return Hash == Pck.Original; } }
        }

        internal static void Plain(string path)
        {
            try
            {
                Pck.Check((File.GetAttributes(path) & FileAttributes.ReparsePoint) == 0,
                    "不支持符号链接或目录联接：" + Path.GetFileName(path));
            }
            catch (FileNotFoundException) { }
            catch (DirectoryNotFoundException) { }
        }

        internal State Inspect()
        {
            for (var d = new DirectoryInfo(gameDir); d != null; d = d.Parent) Plain(d.FullName);
            var executable = Path.Combine(gameDir, gameName + ".exe");
            Plain(executable);
            Plain(Target);
            Plain(Folder);
            Plain(Backup);
            Pck.Check(File.Exists(executable) && File.Exists(Target), "请选择包含游戏 EXE 和 PCK 的目录。");
            var result = new State { Hash = Pck.Sha(Target), Archives = new string[0] };
            if (result.Original) return result;
            string record = Path.Combine(Folder, result.Hash + ".state");
            Plain(record);
            Pck.Check(File.Exists(record) && new FileInfo(record).Length <= 4096,
                "无法识别当前 PCK。若使用过其他管理器，请先用原工具恢复 1.1.10 原版。");
            var lines = File.ReadAllLines(record, Pck.Utf8);
            Pck.Check(lines.Length >= 1 && lines.Length <= 33 && lines[0] == "bpb.win.v1 " + result.Hash,
                "安装记录无效，未改动游戏。");
            result.Archives = lines.Skip(1).ToArray();
            Pck.Check(result.Archives.All(h => Regex.IsMatch(h, @"\A[a-f0-9]{64}\z")) &&
                result.Archives.Distinct().Count() == result.Archives.Length, "安装记录损坏，未改动游戏。");
            Pck.Check(File.Exists(Backup) && Pck.Sha(Backup) == Pck.Original,
                "原版备份丢失或损坏，未改动游戏。");
            return result;
        }

        internal List<Mod> Cached(State state)
        {
            var mods = new List<Mod>();
            long total = 0;
            foreach (string digest in state.Archives)
            {
                string path = Path.Combine(Folder, digest + ".zip");
                Plain(path);
                Pck.Check(File.Exists(path) && (total += new FileInfo(path).Length) <= 64 * 1024 * 1024,
                    "本地 Mod 缓存缺失或过大，仍可恢复原版。");
                Mod mod = Mod.Load(path);
                Pck.Check(mod.ArchiveHash == digest, "本地 Mod 缓存校验失败，仍可恢复原版。");
                mods.Add(mod);
            }
            return mods;
        }

        string Temporary()
        {
            return Path.Combine(Folder, Guid.NewGuid().ToString("N") + ".tmp");
        }

        void Publish(string filename, byte[] data)
        {
            string path = Path.Combine(Folder, filename);
            Plain(path);
            if (File.Exists(path))
            {
                Pck.Check(Pck.Sha(path) == Pck.Sha(data), "缓存文件与当前校验值不符：" + filename);
                return;
            }
            string temp = Temporary();
            try
            {
                using (var stream = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    stream.Write(data, 0, data.Length);
                    stream.Flush(true);
                }
                File.Move(temp, path);
            }
            finally { if (File.Exists(temp)) File.Delete(temp); }
        }

        void PrepareBackup()
        {
            if (!File.Exists(Backup))
            {
                string temp = Temporary();
                try
                {
                    File.Copy(Target, temp, false);
                    Pck.Check(Pck.Sha(temp) == Pck.Original, "生成原版备份时校验不一致。");
                    File.Move(temp, Backup);
                }
                finally { if (File.Exists(temp)) File.Delete(temp); }
            }
            Pck.Check(Pck.Sha(Backup) == Pck.Original, "当前备份与原版校验值不一致。");
        }

        internal State Apply(State seen, Mod imported, bool restore)
        {
            Closed(gameName);
            Pck.Check(Inspect().Hash == seen.Hash, "游戏文件已变化，请重新检测。");
            Pck.Check(!restore || !seen.Original, "当前游戏已经是原版。");
            Directory.CreateDirectory(Folder);
            Plain(Folder);
            string mutex = Path.Combine(Folder, "manager.lock");
            Plain(mutex);
            using (File.Open(mutex, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
            {
                PrepareBackup();
                string build = Temporary();
                try
                {
                    string expected;
                    if (restore)
                    {
                        File.Copy(Backup, build, false);
                        expected = Pck.Original;
                    }
                    else
                    {
                        var packages = Cached(seen);
                        if (imported != null)
                        {
                            packages.RemoveAll(m => m.Id == imported.Id);
                            packages.Add(imported);
                        }
                        Pck.Check(packages.Count <= 32 && packages.Sum(m => (long)m.Archive.Length) <= 64 * 1024 * 1024,
                            "同时安装的本地 ZIP 最多 32 个，合计最多 64 MiB。");
                        packages = packages.OrderBy(m => m.Id, StringComparer.Ordinal).ToList();
                        expected = Pck.Compose(Backup, build, packages);
                        foreach (var mod in packages) Publish(mod.ArchiveHash + ".zip", mod.Archive);
                        string record = "bpb.win.v1 " + expected + "\n"
                            + String.Concat(packages.Select(m => m.ArchiveHash + "\n"));
                        Publish(expected + ".state", Pck.Utf8.GetBytes(record));
                    }
                    Pck.Check(Pck.Sha(build) == expected && Pck.Sha(Target) == seen.Hash,
                        "替换前核验失败，保留当前游戏。");
                    Plain(Target);
                    Closed(gameName);
                    if (seen.Hash != expected) File.Replace(build, Target, null);
                    var result = Inspect();
                    Pck.Check(result.Hash == expected, "替换后的 PCK 与预期不符，请检查备份。");
                    return result;
                }
                finally { if (File.Exists(build)) File.Delete(build); }
            }
        }
    }
}
