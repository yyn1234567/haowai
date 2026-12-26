using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

class Setup {
    const string Name = "号外";
    const string Key = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\Yyn123.Haowai";
    static readonly string Root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Programs\Yyn123.Haowai");
    static readonly string App = Path.Combine(Root, "app");
    static readonly string Shortcut = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), Name + ".lnk");

    static void InstallFiles(string dir) {
        using (Stream stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload"))
        using (ZipArchive zip = new ZipArchive(stream, ZipArchiveMode.Read)) {
            zip.ExtractToDirectory(dir);
        }
        if (!File.Exists(Path.Combine(dir, "haowai.exe")) ||
            !File.Exists(Path.Combine(dir, @"data\app.so"))) throw new InvalidDataException();
    }

    static void RemoveApp() {
        if (!Directory.Exists(App)) return;
        if (!File.Exists(Path.Combine(App, "haowai.exe"))) throw new IOException(App);
        Directory.Delete(App, true);
    }

    static void Install() {
        Directory.CreateDirectory(Root);
        string stage = Path.Combine(Root, Guid.NewGuid().ToString("N"));
        string exe = Path.Combine(App, "haowai.exe");
        try {
            InstallFiles(stage);
            string previous = Path.Combine(Root, Guid.NewGuid().ToString("N"));
            bool upgrade = Directory.Exists(App);
            if (upgrade) {
                if (!File.Exists(exe)) throw new IOException(App);
                Directory.Move(App, previous);
            }
            try {
                Directory.Move(stage, App);
            } catch {
                if (upgrade) Directory.Move(previous, App);
                throw;
            }
            if (upgrade) Directory.Delete(previous, true);
        } finally {
            if (Directory.Exists(stage)) Directory.Delete(stage, true);
        }
        string uninstaller = Path.Combine(Root, "uninstall.exe");
        using (var input = Assembly.GetExecutingAssembly().GetManifestResourceStream("uninstaller"))
        using (var output = File.Create(uninstaller)) input.CopyTo(output);
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
        dynamic link = shell.CreateShortcut(Shortcut);
        link.TargetPath = exe;
        link.WorkingDirectory = App;
        link.Save();
        using (var key = Registry.CurrentUser.CreateSubKey(Key)) {
            key.SetValue("DisplayName", Name);
            key.SetValue("DisplayVersion", Application.ProductVersion);
            key.SetValue("DisplayIcon", exe);
            key.SetValue("InstallLocation", App);
            key.SetValue("UninstallString", "\"" + uninstaller + "\" /uninstall");
        }
        if (MessageBox.Show("安装完成，立即启动？", Name, MessageBoxButtons.YesNo) == DialogResult.Yes)
            Process.Start(new ProcessStartInfo(exe) { WorkingDirectory = App });
    }

    [STAThread]
    static int Main(string[] args) {
        Application.EnableVisualStyles();
        try {
            if (args.Length == 2 && args[0] == "/verify") {
                InstallFiles(args[1]);
                return 0;
            }
            bool uninstall = args.Length == 1 && args[0] == "/uninstall";
            using (var mutex = new Mutex(false, @"Local\com.yyn123.haowai.setup")) {
                if (!mutex.WaitOne(0)) return 1;
                if (MessageBox.Show(uninstall ? "卸载号外并保留用户数据？" : "安装号外到\n" + App + "？", Name,
                        MessageBoxButtons.OKCancel) != DialogResult.OK) return 0;
                Mutex running;
                if (Mutex.TryOpenExisting(@"Local\com.yyn123.haowai", out running)) {
                    running.Dispose();
                    MessageBox.Show("请先退出号外", Name);
                    return 1;
                }
                #if UNINSTALL
                if (!uninstall) return 1;
#else
                if (!uninstall) Install();
#endif
                else {
                    RemoveApp();
                    File.Delete(Shortcut);
                    Registry.CurrentUser.DeleteSubKeyTree(Key, false);
                    MessageBox.Show("已卸载", Name);
                }
            }
            return 0;
        } catch (Exception ex) {
            if (args.Length != 2) MessageBox.Show(ex.Message, Name);
            return 1;
        }
    }
}
