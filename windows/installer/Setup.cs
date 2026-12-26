using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

class Setup {
    const string Name = "号外";
    const string Key = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\Yyn123.Haowai";
    static readonly string Support = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Programs\Yyn123.Haowai");
    static readonly string Uninstaller = Path.Combine(Support, "uninstall.exe");
    static readonly Version Version = Assembly.GetExecutingAssembly().GetName().Version;
    static readonly string Previous = ReadLocation();

    static string ReadLocation() {
        using (var key = Registry.CurrentUser.OpenSubKey(Key)) {
            string path = key == null ? null : key.GetValue("InstallLocation") as string;
            return path != null && File.Exists(Path.Combine(path, "haowai.exe")) ? path : null;
        }
    }

    static string DefaultPath() {
        return Previous ?? (Directory.Exists(@"D:\") ? @"D:\board" : @"C:\Program Files\board");
    }

    static string Validate(string input) {
        string raw = input.Trim();
        if (raw.Length < 4 || raw[1] != ':' || raw[2] != '\\' || raw.IndexOf(':', 2) >= 0)
            throw new IOException("请选择本地安装目录");
        string dir = Path.GetFullPath(raw).TrimEnd('\\');
        if (dir.Length <= 3 || Same(dir, Support) || dir.EndsWith("."))
            throw new IOException("请选择独立的安装目录");
        for (var parent = new DirectoryInfo(dir); parent != null; parent = parent.Parent)
            if (parent.Exists && (parent.Attributes & FileAttributes.ReparsePoint) != 0)
                throw new IOException("请选择实际目录");
        return dir;
    }

    static bool Same(string a, string b) {
        return string.Equals(a, b, StringComparison.OrdinalIgnoreCase);
    }

    static Stream Resource(string name) {
        return Assembly.GetExecutingAssembly().GetManifestResourceStream(name);
    }

    static void Extract(string dir) {
        using (var stream = Resource("payload"))
        using (var zip = new ZipArchive(stream, ZipArchiveMode.Read)) zip.ExtractToDirectory(dir);
        if (!File.Exists(Path.Combine(dir, "haowai.exe")) ||
            !File.Exists(Path.Combine(dir, @"data\app.so"))) throw new InvalidDataException();
    }

    static string[] Manifest() {
        using (var reader = new StreamReader(Resource("manifest")))
            return reader.ReadToEnd().Split(new[] {'\r','\n'}, StringSplitOptions.RemoveEmptyEntries);
    }

    static void CheckRunning(bool wait) {
        for (int i = 0; i < (wait ? 120 : 1); i++) {
            Mutex running;
            if (!Mutex.TryOpenExisting(@"Local\com.yyn123.haowai", out running)) return;
            running.Dispose();
            if (!wait) throw new IOException("请先退出号外");
            Thread.Sleep(250);
        }
        throw new IOException("号外仍在运行，请稍后重试");
    }

    static void CheckDestination(string dir, string previous) {
        if (Directory.Exists(dir) && !Same(dir, previous) && Directory.EnumerateFileSystemEntries(dir).Any())
            throw new IOException("请选择空目录");
        if (previous != null && dir.StartsWith(previous + "\\", StringComparison.OrdinalIgnoreCase))
            throw new IOException("请选择原安装目录以外的位置");
    }

    static void PlaceFiles(string dir, string previous) {
        CheckDestination(dir, previous);
        Directory.CreateDirectory(dir);
        string stage = Path.Combine(dir, ".install-" + Guid.NewGuid().ToString("N"));
        string backup = Path.Combine(stage, "previous");
        var moved = new System.Collections.Generic.Stack<string>();
        var placed = new System.Collections.Generic.Stack<string>();
        bool cleanup = true;
        try {
            Extract(stage);
            foreach (string name in Manifest()) {
                string target = Path.Combine(dir, name);
                Validate(target);
                Directory.CreateDirectory(Path.GetDirectoryName(target));
                if (File.Exists(target)) {
                    if (!Same(dir, previous)) throw new IOException("安装目录已被占用");
                    string saved = Path.Combine(backup, name);
                    Directory.CreateDirectory(Path.GetDirectoryName(saved));
                    File.Move(target, saved);
                    moved.Push(name);
                }
                File.Move(Path.Combine(stage, name), target);
                placed.Push(name);
            }
        } catch {
            cleanup = false;
            while (placed.Count > 0) File.Delete(Path.Combine(dir, placed.Pop()));
            while (moved.Count > 0) {
                string name = moved.Pop();
                File.Move(Path.Combine(backup, name), Path.Combine(dir, name));
            }
            cleanup = true;
            throw;
        } finally {
            if (cleanup && Directory.Exists(stage)) Directory.Delete(stage, true);
        }
    }

    static void RemoveFiles(string dir) {
        if (!Same(dir, Previous)) throw new IOException("安装路径已更改");
        var paths = Manifest().Select(name => Validate(Path.Combine(dir, name))).ToArray();
        foreach (string file in paths.OrderBy(p => Same(Path.GetFileName(p), "haowai.exe"))) File.Delete(file);
        foreach (string file in paths) {
            string folder = Path.GetDirectoryName(file);
            while (folder.Length >= dir.Length && Directory.Exists(folder) && !Directory.EnumerateFileSystemEntries(folder).Any()) {
                Directory.Delete(folder);
                if (Same(folder, dir)) break;
                folder = Path.GetDirectoryName(folder);
            }
        }
    }

    static void Files(string dir, bool remove, bool elevated, bool waitRunning = false) {
        dir = Validate(dir);
        CheckRunning(waitRunning);
        try {
            if (remove) RemoveFiles(dir);
            else PlaceFiles(dir, Previous);
        } catch (UnauthorizedAccessException) {
            if (elevated) throw;
            var request = new ProcessStartInfo(Forms.Application.ExecutablePath) {
                Arguments = (remove ? "/remove " : "/write ") + "\"" + dir + "\"",
                UseShellExecute = true, Verb = "runas"
            };
            using (var child = Process.Start(request)) {
                child.WaitForExit();
                if (child.ExitCode != 0) throw new IOException("无法写入安装目录");
            }
        }
    }

    static void Link(Environment.SpecialFolder folder, string dir, bool enabled) {
        string path = Path.Combine(Environment.GetFolderPath(folder), Name + ".lnk");
        WriteLink(path, dir, enabled);
    }

    static void WriteLink(string path, string dir, bool enabled) {
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
        dynamic link = shell.CreateShortcut(path);
        if (File.Exists(path) && !Same(link.TargetPath, Path.Combine(dir, "haowai.exe")) &&
            (Previous == null || !Same(link.TargetPath, Path.Combine(Previous, "haowai.exe")))) {
            if (enabled) throw new IOException("快捷方式已被其他程序占用");
            return;
        }
        if (enabled) {
            link.TargetPath = Path.Combine(dir, "haowai.exe");
            link.WorkingDirectory = dir;
            link.Save();
        } else if (File.Exists(path)) File.Delete(path);
    }

    static void Install(string dir, bool updateMode) {
        Files(dir, false, false, updateMode);
        Directory.CreateDirectory(Support);
        using (var input = Resource("uninstaller"))
        using (var output = File.Create(Uninstaller)) input.CopyTo(output);
        if (!updateMode) {
            Link(Environment.SpecialFolder.DesktopDirectory, dir, true);
            Link(Environment.SpecialFolder.Programs, dir, false);
        }
        if (Previous != null && !Same(dir, Previous)) Files(Previous, true, false);
        using (var key = Registry.CurrentUser.CreateSubKey(Key)) {
            key.SetValue("DisplayName", Name);
            key.SetValue("DisplayVersion", Version.ToString(3));
            key.SetValue("DisplayIcon", Path.Combine(dir, "haowai.exe"));
            key.SetValue("InstallLocation", dir);
            key.SetValue("UninstallString", "\"" + Uninstaller + "\" /uninstall");
        }
    }

    static void Uninstall() {
        if (Previous == null || MessageBox.Show("卸载号外并保留用户数据？", Name, MessageBoxButton.OKCancel) != MessageBoxResult.OK) return;
        Files(Previous, true, false);
        Link(Environment.SpecialFolder.DesktopDirectory, Previous, false);
        Link(Environment.SpecialFolder.Programs, Previous, false);
        Registry.CurrentUser.DeleteSubKeyTree(Key, false);
        Registry.CurrentUser.DeleteSubKeyTree(@"Software\Classes\AppUserModelId\com.yyn123.haowai", false);
        MessageBox.Show("已卸载", Name);
    }

    [STAThread]
    static int Main(string[] args) {
        try {
#if UNINSTALL
            if (args.Length == 2 && args[0] == "/remove") { Files(args[1], true, true); return 0; }
#else
            if (args.Length == 2 && args[0] == "/verify") {
                string testDir = Validate(args[1]);
                PlaceFiles(testDir, null);
                string shortcut = Path.Combine(testDir, Name + ".lnk");
                WriteLink(shortcut, testDir, true);
                PlaceFiles(testDir, testDir);
                if (!File.Exists(shortcut)) return 1;
                WriteLink(shortcut, testDir, false);
                return File.Exists(shortcut) ? 1 : 0;
            }
            if (args.Length == 2 && args[0] == "/write") { Files(args[1], false, true); return 0; }
            if (args.Length == 1 && args[0] == "/update") {
                new Wizard(true).Show();
                return 0;
            }
#endif
            using (var mutex = new Mutex(false, @"Local\com.yyn123.haowai.setup")) {
                if (!mutex.WaitOne(0)) return 1;
#if UNINSTALL
                Uninstall();
#else
                new Wizard().Show();
#endif
            }
            return 0;
        } catch (Exception ex) {
            if (args.Length != 2) MessageBox.Show(ex.Message, Name);
            return 1;
        }
    }

#if !UNINSTALL
    class Wizard {
        readonly Window window;
        readonly TextBox folder;
        readonly Button next, cancel;
        readonly TextBlock status;
        bool busy, done;
        string location;

        T Find<T>(string name) where T: FrameworkElement { return (T)window.FindName(name); }

        readonly bool updateMode;

        public Wizard(bool updateMode = false) {
            this.updateMode = updateMode;
            using (var xaml = Resource("wizard")) window = (Window)XamlReader.Load(xaml);
            using (var stream = Resource("logo")) {
                var image = new BitmapImage();
                image.BeginInit();
                image.CacheOption = BitmapCacheOption.OnLoad;
                image.StreamSource = stream;
                image.EndInit();
                Find<Image>("Logo").Source = image;
                window.Icon = image;
            }
            Find<TextBlock>("Version").Text = Version.ToString(3);
            folder = Find<TextBox>("Folder");
            folder.Text = DefaultPath();
            next = Find<Button>("Continue");
            cancel = Find<Button>("Cancel");
            status = Find<TextBlock>("Status");
            next.Content = Previous == null ? "安装" : "更新";
            if (updateMode) {
                Find<StackPanel>("Options").Visibility = Visibility.Collapsed;
                Find<Button>("Browse").Visibility = Visibility.Collapsed;
                Find<TextBlock>("Version").Text = Version.ToString(3) + " · 自动更新";
            }
            Find<Border>("Header").MouseLeftButtonDown += (s,e) => window.DragMove();
            window.Closing += (s,e) => e.Cancel = busy;
            Find<Button>("Exit").Click += (s,e) => window.Close();
            cancel.Click += (s,e) => window.Close();
            Find<Button>("Browse").Click += (s,e) => {
                using (var picker = new Forms.FolderBrowserDialog()) {
                    picker.SelectedPath = folder.Text;
                    if (picker.ShowDialog() == Forms.DialogResult.OK) folder.Text = picker.SelectedPath;
                }
            };
            next.Click += Run;
        }

        public void Show() { window.ShowDialog(); }

        async void Run(object sender, RoutedEventArgs e) {
            if (busy) return;
            if (done) {
                try {
                    Process.Start(new ProcessStartInfo(Path.Combine(location,"haowai.exe")) { WorkingDirectory = location });
                    window.Close();
                } catch (Exception ex) { status.Text = ex.Message; }
                return;
            }
            busy = true;
            try {
                location = Validate(folder.Text);
                status.Foreground = Brushes.SlateGray;
                status.Text = "正在安装…";
                status.Visibility = Visibility.Visible;
                Find<StackPanel>("Options").Visibility = Visibility.Collapsed;
                Find<ProgressBar>("Progress").Visibility = Visibility.Visible;
                cancel.IsEnabled = next.IsEnabled = false;
                await Task.Run(() => Install(location, updateMode));
                done = true;
                status.Text = "安装完成";
                next.Content = "打开";
                cancel.Content = "完成";
            } catch (Exception ex) {
                Find<StackPanel>("Options").Visibility = Visibility.Visible;
                status.Visibility = Visibility.Visible;
                status.Foreground = Brushes.Firebrick;
                status.Text = ex.Message;
            } finally {
                busy = false;
                cancel.IsEnabled = next.IsEnabled = true;
                Find<ProgressBar>("Progress").Visibility = Visibility.Collapsed;
            }
        }
    }
#endif
}
