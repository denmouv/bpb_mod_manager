using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("背包乱斗 Mod 管理器")]
[assembly: AssemblyDescription("安装、更新或移除游戏内 Mod 市场")]
[assembly: AssemblyProduct("BPB Mods")]
[assembly: AssemblyVersion("1.2.2.0")]
[assembly: AssemblyFileVersion("1.2.2.0")]

namespace BackpackMods
{
    internal sealed class Window : Form
    {
        internal const string ModNotice = "Mod 由玩家自行发布，未经人工审核。请核对来源和权限，自行判断是否安全。";
        static readonly Color Ink = Color.FromArgb(53, 39, 29);
        static readonly Color Moss = Color.FromArgb(37, 89, 70);
        static readonly Color Ivory = Color.FromArgb(251, 247, 237);
        readonly TextBox gamePath = new TextBox();
        readonly Label note = new Label();
        readonly Button install, restore, import, browse;
        readonly ProgressBar progress = new ProgressBar();
        Maintenance manager;
        Maintenance.State state;
        readonly LinkLabel rollback = new LinkLabel();
        bool working;

        [STAThread]
        static void Main(string[] args)
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            if (args.Length != 0) { ManagerUpdate.Run(args); return; }
            Application.Run(new Window());
        }

        static string GuessDirectory()
        {
            string suffix = @"steamapps\common\Backpack Battles";
            var paths = new System.Collections.Generic.List<string> { AppDomain.CurrentDomain.BaseDirectory };
            try
            {
                string steam = (string)Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam", "SteamPath", null);
                if (!String.IsNullOrEmpty(steam))
                {
                    paths.Add(Path.Combine(steam, suffix));
                    var index = Path.Combine(steam, @"steamapps\libraryfolders.vdf");
                    if (File.Exists(index) && new FileInfo(index).Length < 1024 * 1024)
                    {
                        foreach (string line in File.ReadLines(index))
                        {
                            Match item = Regex.Match(line, "\"path\"\\s+\"([A-Za-z]:[^\"]+)\"");
                            if (item.Success) paths.Add(Path.Combine(item.Groups[1].Value.Replace(@"\\", @"\"), suffix));
                        }
                    }
                }
            }
            catch (Exception e) { Trace.WriteLine("未能读取 Steam 库：" + e.Message); }
            foreach (var drive in DriveInfo.GetDrives().Where(d => d.DriveType == DriveType.Fixed))
                paths.Add(Path.Combine(drive.Name, "SteamLibrary", suffix));
            return paths.FirstOrDefault(p => File.Exists(Path.Combine(p, Installer.Game + ".exe"))
                && File.Exists(Path.Combine(p, Installer.Game + ".pck")));
        }

        void Caption(string text, int x, int y, int width, int height, float size, bool bold, Color color)
        {
            Controls.Add(new Label {
                Text = text, AutoSize = false, ForeColor = color, Font = new Font(Font.FontFamily, size,
                    bold ? FontStyle.Bold : FontStyle.Regular), Bounds = new Rectangle(x, y, width, height),
                TextAlign = ContentAlignment.MiddleLeft
            });
        }

        Button ActionButton(string label, int x, int y, int width, int height, bool primary, EventHandler handler)
        {
            var button = new Button {
                Text = label, FlatStyle = FlatStyle.Flat, Cursor = Cursors.Hand, BackColor = primary ? Moss : Ivory,
                ForeColor = primary ? Color.White : Ink, Bounds = new Rectangle(x, y, width, height),
                Font = new Font(Font.FontFamily, 10.5f, FontStyle.Bold)
            };
            button.FlatAppearance.BorderColor = primary ? Moss : Color.FromArgb(179, 161, 131);
            button.FlatAppearance.MouseOverBackColor = primary ? Color.FromArgb(29, 73, 58) : Color.FromArgb(237, 228, 205);
            button.Click += handler;
            Controls.Add(button);
            return button;
        }

        internal Window(bool autoLocate = true)
        {
            Text = "背包乱斗 Mod 管理器";
            Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            StartPosition = FormStartPosition.CenterScreen;
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            AutoScaleDimensions = new SizeF(96, 96);
            AutoScaleMode = AutoScaleMode.Dpi;
            Font = new Font("Microsoft YaHei UI", 10f);
            BackColor = Ivory;
            ForeColor = Ink;
            ClientSize = new Size(684, 470);
            Controls.Add(new PictureBox { Image = Icon.ToBitmap(), SizeMode = PictureBoxSizeMode.Zoom,
                Bounds = new Rectangle(31, 30, 52, 52) });
            Caption(Text, 98, 22, 470, 44, 19, true, Ink);
            Caption("适用原版 1.1.10    ·    安装前请退出游戏", 101, 65, 485, 24, 10, false, Moss);
            Caption("游戏目录", 31, 112, 260, 29, 11, true, Ink);
            gamePath.Bounds = new Rectangle(34, 151, 500, 33);
            gamePath.ReadOnly = true;
            gamePath.BackColor = Color.White;
            gamePath.Font = new Font(Font.FontFamily, 10.5f);
            gamePath.AccessibleName = "游戏目录";
            Controls.Add(gamePath);
            browse = ActionButton("选择目录", 546, 145, 104, 38, false, Browse);
            install = ActionButton("安装游戏内市场", 34, 207, 231, 51, true, delegate { Change(false, null); });
            import = ActionButton("导入 Mod ZIP", 279, 207, 185, 51, false, Import);
            restore = ActionButton("恢复原版", 478, 207, 172, 51, false, delegate { Change(true, null); });
            progress.Bounds = new Rectangle(34, 274, 616, 5);
            progress.Style = ProgressBarStyle.Marquee;
            progress.Visible = false;
            Controls.Add(progress);
            note.Bounds = new Rectangle(32, 294, 620, 84);
            note.AutoEllipsis = true;
            note.UseMnemonic = false;
            note.ForeColor = Moss;
            note.Text = "选择包含 BackpackBattles.exe 和 BackpackBattles.pck 的文件夹。";
            Controls.Add(note);
            Caption("安装后，在游戏设置的「制作名单」旁打开「Mod 管理器」。", 32, 386, 445, 31, 10, false, Ink);
            var site = new LinkLabel {
                Text = "浏览 Mod 工坊", LinkColor = Moss, ActiveLinkColor = Ink,
                Bounds = new Rectangle(34, 425, 205, 31)
            };
            site.LinkClicked += delegate {
                try { Process.Start("https://bpb.iotun.com/mods"); }
                catch (Exception e) { Report(e); }
            };
            Controls.Add(site);
            var about = new LinkLabel {
                Text = "关于 · 背包乱斗补给站", LinkColor = Moss, ActiveLinkColor = Ink,
                Bounds = new Rectangle(248, 425, 260, 31)
            };
            about.LinkClicked += delegate {
                try { Process.Start("https://bpb.iotun.com/"); }
                catch (Exception e) { Report(e); }
            };
            Controls.Add(about);
            rollback.Text = "回退管理器";
            rollback.Bounds = new Rectangle(494, 383, 148, 31);
            rollback.LinkColor = Moss;
            rollback.LinkClicked += delegate { Rollback(); };
            Controls.Add(rollback);
            Caption("管理器 1.2.2", 544, 418, 125, 31, 9, false, Color.FromArgb(106, 89, 70));
            SetBusy(false);
            if (autoLocate) Shown += delegate {
                try
                {
                    var guess = GuessDirectory();
                    if (guess != null) Inspect(guess);
                }
                catch (Exception e) { Report(e); }
            };
            FormClosing += delegate(object sender, FormClosingEventArgs e) {
                if (working && e.CloseReason == CloseReason.UserClosing) e.Cancel = true;
            };
        }

        void SetBusy(bool busy)
        {
            working = busy;
            progress.Visible = busy;
            browse.Enabled = !busy;
            install.Enabled = !busy && state != null;
            import.Enabled = install.Enabled && !state.Private;
            rollback.Enabled = install.Enabled && manager.CanRollback(state);
            install.BackColor = install.Enabled ? Moss : Color.FromArgb(224, 231, 214);
            restore.Enabled = import.Enabled && !state.Original;
            install.Text = state == null || state.Original ? "安装游戏内管理器" : "更新游戏内管理器";
        }

        void Report(Exception e)
        {
            note.ForeColor = Color.FromArgb(143, 45, 29);
            note.Text = e.Message;
        }

        void Browse(object sender, EventArgs args)
        {
            using (var picker = new FolderBrowserDialog())
            {
                picker.Description = "选择包含 BackpackBattles.exe 的游戏目录";
                picker.ShowNewFolderButton = false;
                picker.SelectedPath = gamePath.Text;
                if (picker.ShowDialog(this) == DialogResult.OK) Inspect(picker.SelectedPath);
            }
        }

        async void Inspect(string path)
        {
            state = null;
            gamePath.Text = path;
            note.ForeColor = Moss;
            note.Text = "正在核对游戏文件和原版备份…";
            SetBusy(true);
            try
            {
                manager = new Maintenance(path, Installer.Game);
                state = await Task.Run(() => manager.Inspect());
                note.Text = state.Original ? "已识别原版 1.1.10。安装时会先建立可验证的原版备份。"
                    : state.Private ? "已识别本机专用组合。仅更新管理器，保留其他扩展、启停选择和原有备份。恢复请使用原管理器。"
                    : "已安装市场，本地导入 " + state.Archives.Length + " 个 Mod。原版备份校验通过。";
            }
            catch (Exception e) { Report(e); }
            finally { SetBusy(false); }
        }

        async void Rollback()
        {
            if (working || state == null || !manager.CanRollback(state)) return;
            if (MessageBox.Show(this, "回退上一次管理器更新？不更改游戏内的插件选择。",
                    "回退管理器", MessageBoxButtons.YesNo, MessageBoxIcon.Question,
                    MessageBoxDefaultButton.Button2) != DialogResult.Yes) return;
            SetBusy(true);
            try
            {
                state = await Task.Run(() => manager.ChangeMarket(state, true));
                note.Text = "已回退管理器。可以重新启动游戏。";
            }
            catch (Exception e) { Report(e); }
            finally { SetBusy(false); }
        }

        void Import(object sender, EventArgs args)
        {
            using (var picker = new OpenFileDialog { Title = "选择可信来源的 Mod 包", Filter = "标准 Mod ZIP|*.zip" })
                if (picker.ShowDialog(this) == DialogResult.OK) Change(false, picker.FileName);
        }

        async void Change(bool undo, string archive)
        {
            if (working || state == null) return;
            SetBusy(true);
            note.ForeColor = Moss;
            string previous = note.Text;
            try
            {
                Mod mod = null;
                if (archive != null)
                {
                    note.Text = "正在校验 ZIP 清单与资源…";
                    mod = await Task.Run(() => Mod.Load(archive));
                    string warning = mod.Label + "  v" + mod.Version + "    (" + mod.Id + ")\n\n" +
                        ModNotice + "\nMod 脚本会在游戏进程中运行。\n将安装市场并添加此包，同一 ID 的本地包会更新。\n\n" +
                        "SHA-256\n" + mod.ArchiveHash + "\n\n确认导入？";
                    if (MessageBox.Show(this, warning, "核对来源", MessageBoxButtons.YesNo,
                        MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2) != DialogResult.Yes)
                    { note.Text = previous; return; }
                }
                if (undo && MessageBox.Show(this, "恢复原版会移除管理器与导入的 Mod，保留个人设置和原版备份。\n共享 AI 运行环境需先在游戏内 AI 辅助设置中清理。继续吗？",
                    "恢复原版", MessageBoxButtons.YesNo, MessageBoxIcon.Question,
                    MessageBoxDefaultButton.Button2) != DialogResult.Yes) return;
                note.Text = undo ? "正在校验备份并恢复原版…" : "正在本机生成游戏包，逐项核对资源…";
                bool updating = !state.Original && mod == null && !undo;
                state = await Task.Run(() => manager.Apply(state, mod, undo));
                note.Text = undo ? "已恢复原版 1.1.10，完整文件校验通过。"
                    : updating ? "游戏内管理器 1.2.2 已就绪。重新打开游戏后生效，Mod 选择已保留。"
                    : "市场已安装，本地导入 " + state.Archives.Length + " 个 Mod。\n原版备份保存在游戏目录的 .bpb-win-v1 文件夹。";
            }
            catch (Exception e) { Report(e); }
            finally { SetBusy(false); }
        }
    }
}
