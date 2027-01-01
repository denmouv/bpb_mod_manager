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

        // 老版已经校验并启动下载的程序。新版等游戏明确交还控制权。
        internal static bool AfterExit(string[] args)
        {
            bool legacy = args.Length == 5 && args[0] == "--manager-update";
            Pck.Check((legacy || (args.Length == 6 && args[0] == "--manager-restart" &&
                Regex.IsMatch(args[5], @"\A[a-f0-9]{32}\z"))) &&
                args[4] == Maintenance.Version && Maintenance.Digest(args[3]), "无效的管理器更新参数。");
            var exe = Assembly.GetExecutingAssembly().Location;
            for (var dir = new DirectoryInfo(Path.GetDirectoryName(exe)); dir != null; dir = dir.Parent)
                Installer.Plain(dir.FullName);
            Installer.Plain(exe);
            Pck.Check(Path.GetFileName(exe) == "manager-" + args[3] + ".exe" &&
                Pck.Sha(exe) == args[3], "管理器安装文件校验失败。");
            string game = Path.GetFullPath(args[2]);
            return WaitAndApply(game, Int32.Parse(args[1]), Installer.Game, GameSha,
                process => legacy ? ConfirmLegacy(process) :
                    HandOff(process, Path.GetDirectoryName(exe), args[5], 30000));
        }

        internal static bool HandOff(Process game, string folder, string token, int timeout)
        {
            int pid;
            using (var child = Process.GetCurrentProcess()) pid = child.Id;
            string stem = Path.Combine(folder, "restart-" + token + "-" + pid);
            string ready = stem + ".ready", apply = stem + ".apply", temp = stem + ".tmp";
            foreach (string path in new [] { ready, apply, temp })
            {
                Installer.Plain(path);
                Pck.Check(!File.Exists(path) && !Directory.Exists(path), "更新会话文件已存在。");
            }
            // 只有游戏确认仍无未保存更改，并把这个一次性凭据改名后才能写入。
            var bytes = Pck.Utf8.GetBytes(token);
            using (var file = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                file.Write(bytes, 0, bytes.Length);
            try
            {
                File.Move(temp, ready);
                var watch = Stopwatch.StartNew();
                while (watch.ElapsedMilliseconds < timeout)
                {
                    if (!File.Exists(ready) || game.HasExited)
                    {
                        if (!File.Exists(apply)) return false;
                        Installer.Plain(apply);
                        return new FileInfo(apply).Length == bytes.Length && File.ReadAllBytes(apply).SequenceEqual(bytes);
                    }
                    System.Threading.Thread.Sleep(50);
                }
                return false;
            }
            finally
            {
                foreach (var path in new[] {temp, ready, apply})
                {
                    Installer.Plain(path);
                    if (File.Exists(path) && new FileInfo(path).Length == bytes.Length &&
                        File.ReadAllBytes(path).SequenceEqual(bytes)) File.Delete(path);
                }
            }
        }

        static bool ConfirmLegacy(Process game)
        {
            // 1.2.2 及更早客户端的下载流程没有游戏内重启按钮。
            using (var box = new Form())
            using (var apply = new Button())
            using (var later = new Button())
            using (var monitor = new Timer { Interval = 500 })
            {
                box.Text = "背包乱斗 Mod 管理器";
                box.StartPosition = FormStartPosition.CenterScreen;
                box.FormBorderStyle = FormBorderStyle.FixedDialog;
                box.MaximizeBox = box.MinimizeBox = false;
                box.ClientSize = new System.Drawing.Size(464, 168);
                box.Font = new System.Drawing.Font("Microsoft YaHei UI", 10f);
                box.Controls.Add(new Label { Left = 24, Top = 22, Width = 420, Height = 76,
                    Text = "管理器 " + Maintenance.Version + " 已下载。请先确认修改已保存。\n重启后自动应用更新，并保留插件选择和回退备份。" });
                apply.SetBounds(96, 105, 130, 40);
                later.SetBounds(249, 105, 120, 40);
                apply.Text = "重启并应用";
                later.Text = "稍后再说";
                apply.DialogResult = DialogResult.OK;
                later.DialogResult = DialogResult.Cancel;
                box.CancelButton = later;
                box.Controls.AddRange(new Control[] { later, apply });
                monitor.Tick += delegate { if (game.HasExited) box.Close(); };
                monitor.Start();
                if (box.ShowDialog() != DialogResult.OK || game.HasExited) return false;
            }
            if (!game.HasExited)
                Pck.Check(game.CloseMainWindow(), "游戏未接受正常退出请求，未更新。");
            return true;
        }

        internal static bool WaitAndApply(string game, int pid, string name, string expectedSha,
            Func<Process, bool> consent = null, int exitTimeout = 120000)
        {
            string directory = Path.GetDirectoryName(game);
            var manager = new Maintenance(directory, name);
            Maintenance.State before;
            using (var process = Process.GetProcessById(pid))
            {
                // 对外部启动的进程须在它存活时持有句柄，退出后才能核对退出码。
                Pck.Check(process.Handle != IntPtr.Zero, "无法确认游戏进程。");
                Pck.Check(String.Equals(process.ProcessName, name, StringComparison.OrdinalIgnoreCase) &&
                    String.Equals(process.MainModule.FileName, game, StringComparison.OrdinalIgnoreCase) &&
                    Pck.Sha(game) == expectedSha, "启动更新的游戏版本或路径不符。");
                before = manager.Inspect();
                Pck.Check(!before.Original, "未检测到登记过的管理器。");
                if (consent != null && !consent(process)) return false;
                Pck.Check(process.WaitForExit(exitTimeout), "等待退出游戏超时，未更新。");
                Pck.Check(process.ExitCode == 0, "游戏未正常退出，未更新。");
            }
            Pck.Check(Pck.Sha(game) == expectedSha, "等待退出期间游戏版本已改变。");
            manager.ChangeMarket(before, false);
            return true;
        }

        // Steam 版沿用当前启动环境，不向尚未完全退出的会话再次提交启动请求。
        // 只运行校验过的原游戏，离线版同样从安装目录以空参数启动。
        internal static ProcessStartInfo LaunchInfo(string game, string expectedSha)
        {
            Installer.Plain(game);
            Pck.Check(Pck.Sha(game) == expectedSha, "游戏程序已变化。");
            return new ProcessStartInfo(game) { WorkingDirectory = Path.GetDirectoryName(game),
                Arguments = "", UseShellExecute = false };
        }

        internal static void Run(string[] args)
        {
            try
            {
                if (!AfterExit(args)) return;
            }
            catch (Exception e)
            {
                MessageBox.Show(e.Message + "\n如需重试，请打开工坊的 BPB-Mods.exe 检查安装或回退。",
                    "未完成管理器更新", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            try
            {
                Installer.Closed(Installer.Game);
                // 不等待新游戏退出，不持有 Steam 的旧游戏进程链。
                using (Process.Start(LaunchInfo(Path.GetFullPath(args[2]), GameSha))) { }
            }
            catch (Exception e)
            {
                MessageBox.Show("管理器已更新，无法自动打开游戏。\n" + e.Message + "\n请手动启动游戏。",
                    "Mod 管理器", MessageBoxButtons.OK, MessageBoxIcon.Warning);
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
