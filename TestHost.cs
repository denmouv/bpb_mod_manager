using System;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Web.Script.Serialization;
using System.Diagnostics;
using System.Threading;

namespace BackpackMods
{
    internal static class TestHost
    {
        const string TestName = "BPBFixture";
        static int tests = 0;
        static void Verify(bool pass, string label)
        {
            if (!pass) throw new Exception("FAIL " + label);
            Console.WriteLine("OK " + label);
            tests++;
        }

        static InvalidDataException Reject(Action attempt, string label)
        {
            try { attempt(); }
            catch (InvalidDataException error) { Verify(true, label); return error; }
            throw new Exception("expected refusal: " + label);
        }

        static void Write(ZipArchive z, string path, byte[] data)
        {
            var entry = z.CreateEntry(path);
            using (var stream = entry.Open()) stream.Write(data, 0, data.Length);
        }

        static string Fixture(string dir, string variant)
        {
            string path = Path.Combine(dir, "test-" + variant + ".zip");
            const string resource = "res://mods/hello/main.gd";
            const string src = "files/mods/hello/main.gd";
            byte[] data = Pck.Utf8.GetBytes("extends Node\n");
            var spec = new {
                schema = "bpb.modpack.v1", id = "hello", label = "Hello", version = "1.0.0",
                entrypoint = resource, base_game_version = "1.1.10",
                files = new[] { new { src = src, kind = "add", res_path = resource,
                    bytes = data.Length, sha256 = variant == "hash" ? "broken" : Pck.Sha(data) } }
            };
            string manifest = new JavaScriptSerializer().Serialize(spec);
            if (variant == "key") manifest = "{\"id\":\"other\"," + manifest.Substring(1);
            using (var file = File.Create(path))
            using (var zip = new ZipArchive(file, ZipArchiveMode.Create))
            {
                Write(zip, "mod.json", Pck.Utf8.GetBytes(manifest));
                Write(zip, src, data);
                if (variant == "escape") Write(zip, "../readme.txt", data);
                if (variant == "extra") Write(zip, "other.txt", data);
                if (variant == "duplicate") Write(zip, src.ToUpperInvariant(), data);
            }
            return path;
        }

        static void CheckScene(string path, bool addon)
        {
            using (var file = File.OpenRead(path))
            {
                var entries = Pck.Index(file);
                Verify(entries.Count == (addon ? 9381 : 9380), "entry count " + entries.Count);
                Verify(entries.Count(e => e.Name == Pck.Market + "market_dialog.gd") == 1, "save dialog");
                Verify(entries.Count(e => e.Name == Pck.Market + "market_widgets.gd") == 1, "widget script");
                string text = Pck.Utf8.GetString(entries.Single(e => e.Name == Pck.Scene).Get(file));
                Verify(text.Contains("[gd_scene load_steps=616 format=2]") &&
                    text.Contains("[node name=\"Mod_bpb_market_manager\" type=\"Node\" parent=\".\"]") &&
                    text.Contains("path=\"res://mods/bpb_market_manager/market_runtime.gd\" type=\"Script\" id=313]"),
                    "scene injection");
                string embedded = Pck.Utf8.GetString(entries.Single(e => e.Name == Pck.Market + "embedded.json").Get(file));
                Verify(addon ? embedded.Contains("\"id\":\"hello\"") : embedded == "[]", "embedded metadata");
                Verify(entries.Any(e => e.Name == "res://mods/hello/main.gd") == addon, "addon payload");
            }
        }

        // 测试宿主无游戏目录参数，只在新建的随机目录中操作自己的假文件。
        [STAThread]
        static int Main(string[] args)
        {
            try { Run(args); return 0; }
            catch (Exception error)
            {
                Console.WriteLine("FAIL " + error.GetType().FullName + " " + error.Message);
                Console.WriteLine(error.StackTrace);
                return 1;
            }
        }

        static void UpgradeCopy(string source)
        {
            string folder = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "BPB-Upgrade-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(folder);
            var manager = new Maintenance(folder, TestName);
            string path = manager.Desktop.Target;
            File.Copy(typeof(TestHost).Assembly.Location, Path.Combine(folder, TestName + ".exe"));
            string live = Path.Combine(source, "BackpackBattles.pck");
            string original = Pck.Sha(live);
            File.Copy(live, path);
            string kit = Path.Combine(".bpb-private", "local-v1");
            bool local = Directory.Exists(Path.Combine(source, kit));
            if (!local) kit = ".bpb-win-v1";
            string dest = Path.Combine(folder, kit);
            Directory.CreateDirectory(dest);
            string official = local ? "official.bin" : "official-1.1.10.bin";
            string record = original + (local ? ".json" : ".state");
            foreach (var file in new[]{official, record})
                File.Copy(Path.Combine(source, kit, file), Path.Combine(dest, file));
            File.WriteAllText(Path.Combine(dest, "unknown.zip"), "user");
            var previous = manager.Inspect();
            Verify(previous.Hash == original && previous.Private == local, "recognized installation");
            if (local)
            {
                Reject(() => manager.Apply(previous, null, true), "private restore requires original manager");
                Reject(() => manager.Apply(previous, Mod.Load(Fixture(folder, "ok")), false), "private import protected");
            }
            string stub = Path.Combine(folder, TestName + ".exe");
            using (var child = Process.Start(new ProcessStartInfo(stub, "wait") {
                UseShellExecute = false, CreateNoWindow = true }))
            {
                Reject(() => ManagerUpdate.WaitAndApply(stub, child.Id, TestName, new string('0',64)), "wrong caller refused");
                ManagerUpdate.WaitAndApply(stub, child.Id, TestName, Pck.Sha(stub));
                Verify(child.HasExited, "only applied after child exited");
            }
            var updated = manager.Inspect();
            Verify(updated.Hash != original && updated.Private == local && manager.CanRollback(updated), "manager upgrade");
            using (var a = File.OpenRead(live))
            using (var b = File.OpenRead(path))
            {
                var before = Pck.Index(a);
                var after = Pck.Index(b).ToDictionary(e => e.Name);
                foreach (var e in before)
                    if (!e.Name.StartsWith(Pck.Market, StringComparison.Ordinal) || e.Name.EndsWith("embedded.json"))
                        if (!e.Get(a).SequenceEqual(after[e.Name].Get(b))) throw new Exception("Changed " + e.Name);
                Verify(after.ContainsKey(Pck.Market + "market_maintenance.gd") &&
                    after.ContainsKey(Pck.Market + "market_transfer.gd") &&
                    after.ContainsKey(Pck.Market + "market_order.gd"), "all non-manager bytes preserved");
            }
            Verify(manager.Apply(updated, null, false).Hash == updated.Hash, "idempotent upgrade");
            Verify(manager.ChangeMarket(updated, true).Hash == original, "rollback to exact prior PCK");
            Verify(Pck.Sha(live) == original && Pck.Sha(Path.Combine(dest, official)) == Pck.Original &&
                File.ReadAllText(Path.Combine(dest, "unknown.zip")) == "user", "backups and user files retained");
            Console.WriteLine("UPGRADE_FIXTURE=" + folder);
        }

        static void TestHandoff(string folder, string game)
        {
            string sha = Pck.Sha(game);
            var launch = ManagerUpdate.LaunchInfo(game, sha);
            Verify(launch.FileName == game && !launch.UseShellExecute && launch.WorkingDirectory == folder &&
                launch.Arguments == "", "restart with original game and no session or Steam arguments");
            Reject(() => ManagerUpdate.LaunchInfo(game, new string('0',64)), "changed executable not started");
            Reject(() => ManagerUpdate.AfterExit(new string[] { "--manager-restart", "1", game,
                sha, Maintenance.Version, "../other" }), "invalid restart token");
            Reject(() => ManagerUpdate.AfterExit(new string[] { "--manager-update", "1", game,
                sha, Maintenance.Version }), "legacy updater still requires pinned EXE");

            using (var self = Process.GetCurrentProcess())
            {
                string token = Guid.NewGuid().ToString("N");
                Verify(!ManagerUpdate.HandOff(self, folder, token, 10), "no approval means no restart");
                foreach (var confirm in new[] { false, true })
                {
                    string stem = Path.Combine(folder, "restart-" + token + "-" + self.Id);
                    var handshake = System.Threading.Tasks.Task.Run(() => ManagerUpdate.HandOff(self, folder, token, 4000));
                    Verify(SpinWait.SpinUntil(() => File.Exists(stem + ".ready"), 2000), "helper prepared");
                    if (confirm) File.Move(stem + ".ready", stem + ".apply");
                    else File.Delete(stem + ".ready");
                    Verify(handshake.Result == confirm, "explicit decision " + confirm);
                    Verify(!Directory.EnumerateFiles(folder, "restart-*").Any(), "helper files reclaimed");
                }
            }
            string original = Pck.Sha(Path.Combine(folder, TestName + ".pck"));
            using (var proc = Process.Start(new ProcessStartInfo(game, "wait-for-timeout") {
                UseShellExecute = false, CreateNoWindow = true }))
            {
                Verify(!ManagerUpdate.WaitAndApply(game, proc.Id, TestName, sha, p => false), "cancel keeps game open");
                Reject(() => ManagerUpdate.WaitAndApply(game, proc.Id, TestName, sha, p => true, 1), "busy game not replaced");
                Verify(Pck.Sha(Path.Combine(folder, TestName + ".pck")) == original, "no write after timeout");
                proc.WaitForExit();
            }
        }

        static void Run(string[] args)
        {
            if (args.Length == 1 && args[0] == "wait-for-timeout") { Thread.Sleep(8000); return; }
            if (args.Length == 1 && args[0] == "wait") { Thread.Sleep(2000); return; }
            if (args.Length == 2 && args[0] == "--upgrade-copy") { UpgradeCopy(args[1]); return; }
            var embedded = Pck.Resources(new Mod[0]);
            Verify(Pck.Utf8.GetString(embedded[Pck.Market + "market_dialog.gd"]).Contains(Window.ModNotice),
                "market and local ZIP share the player notice");
            Verify(typeof(Window).Assembly.GetName().Version.ToString(3) == Maintenance.Version &&
                Pck.Utf8.GetString(embedded[Pck.Market + "market_maintenance.gd"]).Contains(
                    "const VERSION = \"" + Maintenance.Version + "\"") &&
                Pck.Utf8.GetString(embedded[Pck.Market + "market_runtime.gd"]).Contains(
                    "BPB-Mods/" + Maintenance.Version + "\""), "Windows and in-game versions match");
            string source = Path.GetFullPath(args[0]);
            Verify(Pck.Sha(source) == Pck.Original, "read-only baseline");
            string folder = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "BPB-Test-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(folder);
            System.Windows.Forms.Application.EnableVisualStyles();
            using (var window = new Window(false))
            using (var preview = new System.Drawing.Bitmap(window.Width, window.Height))
            {
                window.ShowInTaskbar = false;
                window.Opacity = 0;
                window.Show();
                window.Update();
                window.DrawToBitmap(preview, new System.Drawing.Rectangle(0, 0, window.Width, window.Height));
                Verify(window.Controls.OfType<System.Windows.Forms.Button>().Count() == 4, "window controls");
                preview.Save(Path.Combine(folder, "window.png"), System.Drawing.Imaging.ImageFormat.Png);
            }
            string exe = Path.Combine(folder, TestName + ".exe");
            File.Copy(typeof(TestHost).Assembly.Location, exe);
            var installer = new Installer(folder, TestName);
            string target = installer.Target;
            File.WriteAllText(target, "unknown");
            var error = Reject(() => installer.Inspect(), "unknown file");
            Verify(error.Message == "未识别到原版游戏，如果修改过游戏请用steam检查文件完整性", "unknown PCK exact message");
            Verify(File.ReadAllText(target) == "unknown" && !Directory.Exists(installer.Folder), "no writes");
            File.Copy(source, target, true);
            var pure = installer.Inspect();
            Verify(pure.Original, "pure file");
            using (var child = Process.Start(new ProcessStartInfo(exe, "wait") {
                CreateNoWindow = true, UseShellExecute = false }))
            {
                Reject(() => installer.Apply(pure, null, false), "running process");
                Verify(!Directory.Exists(installer.Folder), "no backup while running");
                child.WaitForExit();
            }
            foreach (string bad in new[] { "escape", "extra", "duplicate", "hash", "key" })
                Reject(() => Mod.Load(Fixture(folder, bad)), "bad ZIP " + bad);
            if (args.Length > 1) Console.WriteLine("external ZIP: " + Mod.Load(args[1]).Label);
            var market = installer.Apply(pure, null, false);
            Verify(!market.Original && market.Archives.Length == 0, "market install " + market.Hash);
            CheckScene(target, false);
            TestHandoff(folder, exe);
            // 留下一份只含市场的 PCK 供隔离启动测试。
            string keep = Path.Combine(folder, "market-only.pck");
            File.Copy(target, keep);
            Console.WriteLine("MARKET_PCK=" + keep);
            Reject(() => installer.Apply(pure, null, false), "stale selection");
            var addon = installer.Apply(market, Mod.Load(Fixture(folder, "ok")), false);
            Verify(addon.Archives.Length == 1 && installer.Cached(addon).Single().Id == "hello", "import and cache");
            CheckScene(target, true);
            string saved = installer.Backup + ".test";
            File.Move(installer.Backup, saved);
            File.WriteAllText(installer.Backup, "corrupt");
            Reject(() => installer.Apply(addon, null, true), "corrupt backup");
            Verify(Pck.Sha(target) == addon.Hash, "unchanged after refusal");
            File.Delete(installer.Backup);
            File.Move(saved, installer.Backup);
            var restored = installer.Apply(addon, null, true);
            Verify(restored.Original && Pck.Sha(target) == Pck.Original && Pck.Sha(source) == Pck.Original,
                "restore byte-identical, input unchanged");
            File.Delete(target);
            File.Delete(installer.Backup);
            Console.WriteLine("BPB_WIN_CHECKS=" + tests);
        }
    }
}
