using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using System.Collections.Generic;
using System.Windows.Forms;

namespace BackpackMods
{
    internal static class ManagerUpdate
    {
        const string GameSha = "4522a5f2b71fe2aa5f7f730a2bd71f66f4f8112609164bcef39c110f047ad577";

        // 版本清单和 EXE 已由运行中的游戏管理器验证；重新核实本进程、调用者及目标。
        internal static void AfterExit(string[] args)
        {
            Pck.Check(args.Length == 5 && args[0] == "--manager-update" &&
                args[4] == Maintenance.Version && Maintenance.Digest(args[3]), "无效的管理器更新参数。");
            var exe = Assembly.GetExecutingAssembly().Location;
            Installer.Plain(exe);
            Pck.Check(Path.GetFileName(exe) == "manager-" + args[3] + ".exe" &&
                Pck.Sha(exe) == args[3], "管理器安装文件校验失败。");
            WaitAndApply(Path.GetFullPath(args[2]), Int32.Parse(args[1]), Installer.Game, GameSha);
        }

        internal static void WaitAndApply(string game, int pid, string name, string expectedSha)
        {
            string directory = Path.GetDirectoryName(game);
            var manager = new Maintenance(directory, name);
            Maintenance.State before;
            using (var process = Process.GetProcessById(pid))
            {
                Pck.Check(String.Equals(process.ProcessName, name, StringComparison.OrdinalIgnoreCase) &&
                    String.Equals(process.MainModule.FileName, game, StringComparison.OrdinalIgnoreCase) &&
                    Pck.Sha(game) == expectedSha, "启动更新的游戏版本或路径不符。");
                before = manager.Inspect();
                Pck.Check(!before.Original, "未检测到登记过的管理器。");
                Pck.Check(process.WaitForExit(7200000), "等待退出游戏超时，未更新。");
            }
            Pck.Check(Pck.Sha(game) == expectedSha, "等待退出期间游戏版本已改变。");
            manager.ChangeMarket(before, false);
        }

        internal static void Run(string[] args)
        {
            try
            {
                AfterExit(args);
                MessageBox.Show("管理器已更新至 " + Maintenance.Version +
                    "，已保留其他 Mod 的选择。现在可以重新启动游戏。", "Mod 管理器");
            }
            catch (Exception e)
            {
                MessageBox.Show(e.Message + "\n请关闭游戏，使用工坊的 BPB-Mods.exe 检查安装或回退。",
                    "未完成管理器更新", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
        }

        // 只替换本管理器的脚本。保留所有既有目录项、主场景、预装清单和其他资源字节。
        internal static string Rebuild(string current, string build, Maintenance.State seen)
        {
            var update = Pck.Resources(new Mod[0]);
            update.Remove(Pck.Market + "embedded.json");
            using (var input = File.OpenRead(current))
            {
                var entries = Pck.Index(input);
                var main = entries.SingleOrDefault(e => e.Name == Pck.Market + "market_runtime.gd");
                var scene = entries.SingleOrDefault(e => e.Name == Pck.Scene);
                Pck.Check(main != null && main.Size < 1048576 && scene != null &&
                    entries.Any(e => e.Name == Pck.Market + "embedded.json") &&
                    Pck.Utf8.GetString(scene.Get(input)).Contains(main.Name), "组合中缺少管理器入口。");
                var index = entries.Single(e => e.Name == Pck.Market + "embedded.json");
                Pck.Check(index.Size <= 2097152, "预装清单过大。");
                var embedded = new JavaScriptSerializer().Deserialize<Dictionary<string,object>[]>(
                    Pck.Utf8.GetString(index.Get(input)));
                Pck.Check(embedded != null && embedded.Length == seen.Archives.Length + seen.Enabled.Length &&
                    embedded.Where(row => (bool)row["builtin"]).Select(row => (string)row["id"])
                        .OrderBy(x => x, StringComparer.Ordinal)
                        .SequenceEqual(seen.Enabled.OrderBy(x => x, StringComparer.Ordinal)),
                    "预装清单与安装记录不符，未更新。");
                var installed = Regex.Match(Pck.Utf8.GetString(main.Get(input)),
                    @"User-Agent: BPB-Mods/(\d+\.\d+\.\d+)");
                Pck.Check(installed.Success &&
                    new Version(installed.Groups[1].Value) <= new Version(Maintenance.Version),
                    "无法确认当前版本，或当前管理器版本更高。");
                var scripts = entries.Where(e => update.ContainsKey(e.Name)).ToList();
                if (scripts.Count == update.Count && scripts.All(e => e.Get(input).SequenceEqual(update[e.Name])))
                    return Pck.Sha(current);

                using (var output = new FileStream(build, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None))
                using (var md5 = MD5.Create())
                {
                    // 重写索引和有效数据区，避免每次升级都保留上版失去引用的脚本。
                    input.Position = 0;
                    byte[] header = new byte[84];
                    Pck.Check(input.Read(header, 0, header.Length) == header.Length, "PCK 头不完整。");
                    output.Write(header, 0, header.Length);
                    foreach (var key in update.Keys.Where(k => !scripts.Any(e => e.Name == k)))
                        entries.Add(new Pck.Entry { Name = key });
                    long end = 88 + entries.Sum(e => 36 + ((Pck.Utf8.GetByteCount(e.Name) + 3) & ~3));
                    output.SetLength((end + 15) & ~15L);
                    foreach (var entry in entries)
                    {
                        byte[] bytes;
                        if (!update.TryGetValue(entry.Name, out bytes))
                        {
                            bytes = entry.Get(input);
                            Pck.Check(md5.ComputeHash(bytes).SequenceEqual(entry.Digest),
                                "原有资源校验失败：" + entry.Name);
                        }
                        entry.Append(output, bytes);
                        output.SetLength((output.Length + 15) & ~15L);
                    }
                    output.Position = 84;
                    using (var writer = new BinaryWriter(output, Pck.Utf8, true))
                    {
                        writer.Write(entries.Count);
                        foreach (var entry in entries) entry.Write(writer);
                    }
                    Pck.Check(output.Position == end, "管理器索引长度异常。");
                    output.Flush(true);
                    var verify = Pck.Index(output);
                    Pck.Check(verify.Count == entries.Count, "管理器资源数不符。");
                    for (int i = 0; i < entries.Count; ++i)
                    {
                        var row = verify[i];
                        Pck.Check(row.Name == entries[i].Name && row.Digest.SequenceEqual(entries[i].Digest)
                            && md5.ComputeHash(row.Get(output)).SequenceEqual(row.Digest),
                            "更新资源校验失败：" + row.Name);
                    }
                    output.Position = 0;
                    using (var sha = new SHA256CryptoServiceProvider()) return Pck.Hex(sha.ComputeHash(output));
                }
            }
        }
    }
}
