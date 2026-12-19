// SoundStick for Windows: starts the local server and lives in the notification area.
// The portable .exe carries the whole app inside; the installed one finds it in its own folder.
// Built with the C# compiler that comes with Windows (C# 5).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("SoundStick")]
[assembly: AssemblyProduct("SoundStick")]

static class Program
{
    static string Tr(string en, string it, string es)
    {
        string lang = System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName;
        return lang == "it" ? it : lang == "es" ? es : en;
    }

    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(int process);

    [STAThread]
    static void Main()
    {
        bool first;
        using (var mutex = new Mutex(true, "Local\\SoundStickStudio", out first)) // the name is also in installer.iss
        using (var openedAgain = new EventWaitHandle(false, EventResetMode.AutoReset, "Local\\SoundStickStudioMenu"))
        {
            if (!first)
            {
                // Already in the notification area: opening it again shows the menu again
                AllowSetForegroundWindow(-1);
                openedAgain.Set();
                return;
            }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            using (var launcher = new Launcher(openedAgain)) Application.Run(launcher);
            GC.KeepAlive(mutex);
        }
    }

    sealed class Launcher : ApplicationContext
    {
        const int DefaultPort = 3456;
        static readonly string LocalDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "duck", "SoundStick");

        readonly SynchronizationContext ui;
        readonly NotifyIcon tray = new NotifyIcon();
        readonly ContextMenuStrip menu = new ContextMenuStrip();
        readonly ToolStripMenuItem state = new ToolStripMenuItem { Enabled = false };
        readonly ToolStripMenuItem open = new ToolStripMenuItem(Tr("Open in browser", "Apri nel browser", "Abrir en el navegador"));
        readonly ToolStripMenuItem quit = new ToolStripMenuItem(Tr("Quit", "Esci", "Salir"));
        readonly string dataDir;
        readonly StringBuilder lastLines = new StringBuilder();
        StreamWriter log;
        Process server;
        int port = DefaultPort;
        bool ready;
        volatile bool stopping;

        public Launcher(WaitHandle openedAgain)
        {
            string custom = Environment.GetEnvironmentVariable("SOUNDSTICK_DATA_DIR");
            dataDir = string.IsNullOrEmpty(custom)
                ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "duck", "SoundStick")
                : custom;

            open.Font = new Font(open.Font, FontStyle.Bold);
            open.Click += delegate { OpenPage(); };
            quit.Click += delegate { Stop(); };
            menu.Items.AddRange(new ToolStripItem[] { state, new ToolStripSeparator(), open, quit });
            // As wide as its longest text from the start: it must not grow off the screen while it is open
            SetState(Preparing, false);
            menu.MinimumSize = menu.GetPreferredSize(Size.Empty);
            ui = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();

            using (var icon = Resource("icon.ico")) tray.Icon = new Icon(icon, SystemInformation.SmallIconSize);
            tray.ContextMenuStrip = menu;
            tray.MouseClick += delegate(object s, MouseEventArgs e) { if (e.Button == MouseButtons.Left) ShowMenu(); };
            SetState(Tr("starting…", "avvio…", "iniciando…"), false);
            tray.Visible = true;
            OnUi(ShowMenu);
            ThreadPool.RegisterWaitForSingleObject(openedAgain, delegate { OnUi(ShowMenu); }, null, Timeout.Infinite, false);
            ThreadPool.QueueUserWorkItem(delegate { Start(); });
        }

        static string Preparing { get { return Tr("preparing the first start…", "preparo il primo avvio…", "preparando el primer inicio…"); } }
        static Stream Resource(string name) { return Assembly.GetExecutingAssembly().GetManifestResourceStream(name); }
        string Address { get { return "http://127.0.0.1:" + port + "/"; } }
        void OnUi(Action action) { ui.Post(delegate { action(); }, null); }

        void SetState(string text, bool isReady)
        {
            ready = isReady;
            state.Text = "SoundStick · " + text;
            tray.Text = state.Text;
            open.Enabled = isReady;
        }

        // Opens the menu in the corner of the notification area, wherever the taskbar is
        void ShowMenu()
        {
            if (stopping) return;
            Rectangle screen = Screen.PrimaryScreen.Bounds, area = Screen.PrimaryScreen.WorkingArea;
            bool left = area.Left > screen.Left, top = area.Top > screen.Top;
            SetForegroundWindow(menu.Handle); // otherwise a click elsewhere would not close it
            menu.Show(new Point(left ? area.Left : area.Right, top ? area.Top : area.Bottom),
                top ? ToolStripDropDownDirection.BelowLeft : left ? ToolStripDropDownDirection.AboveRight : ToolStripDropDownDirection.AboveLeft);
        }

        void OpenPage()
        {
            if (!ready) return;
            try { Process.Start(Address); } catch (Exception e) { MessageBox.Show(Address + "\n\n" + e.Message, "SoundStick"); }
        }

        // ---------- Start (background thread) ----------

        void Start()
        {
            try
            {
                int wanted;
                if (int.TryParse(Environment.GetEnvironmentVariable("PORT"), out wanted)) port = wanted;
                if (IsSoundStick(port))
                {
                    // Two servers would fight over the same WhatsApp session: use the one that is there
                    BecameReady(Tr("started elsewhere", "avviato altrove", "iniciado aparte"));
                    return;
                }
                if (!IsFree(port)) port = FreePort();
                string runtime = Unpack();
                if (stopping) return;
                Launch(runtime);
                var limit = DateTime.UtcNow.AddSeconds(90);
                while (DateTime.UtcNow < limit && !stopping && !server.HasExited)
                {
                    if (IsSoundStick(port))
                    {
                        BecameReady(Tr("running", "attivo", "activo"));
                        return;
                    }
                    Thread.Sleep(250);
                }
                if (!stopping && !server.HasExited) Fail(Tr("It is taking too long to start.", "Ci mette troppo ad avviarsi.", "Tarda demasiado en iniciarse."));
            }
            catch (Exception e) { Fail(e.Message); }
        }

        void BecameReady(string text)
        {
            OnUi(delegate { if (!stopping) SetState(text, true); });
        }

        // In the portable the app travels inside the .exe and is unpacked once per version
        string Unpack()
        {
            if (Resource("payload.id") == null) return AppDomain.CurrentDomain.BaseDirectory; // installed
            string id;
            using (var reader = new StreamReader(Resource("payload.id"))) id = reader.ReadToEnd().Trim();
            string root = Path.Combine(LocalDir, "runtime");
            string target = Path.Combine(root, id);
            if (Directory.Exists(target)) return target;

            OnUi(delegate { if (!stopping) SetState(Preparing, false); });
            Directory.CreateDirectory(root);
            string[] older = Directory.GetDirectories(root);
            string temp = target + ".tmp" + Process.GetCurrentProcess().Id;
            using (var zip = new ZipArchive(Resource("payload.zip"), ZipArchiveMode.Read)) zip.ExtractToDirectory(temp);
            for (int attempt = 0; ; attempt++)
            {
                // An antivirus may still be reading the new files
                try { Directory.Move(temp, target); break; }
                catch (IOException) { if (attempt == 20) throw; Thread.Sleep(500); }
            }
            foreach (string dir in older) try { Directory.Delete(dir, true); } catch (Exception) { }
            return target;
        }

        static string FindInPath(string file)
        {
            foreach (string dir in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(';'))
            {
                try
                {
                    string full = Path.Combine(dir.Trim('"', ' '), file);
                    if (dir.Length > 0 && File.Exists(full)) return full;
                }
                catch (ArgumentException) { }
            }
            return null;
        }

        void Launch(string runtime)
        {
            Directory.CreateDirectory(dataDir);
            log = new StreamWriter(Path.Combine(dataDir, "soundstick-app.log"), false, new UTF8Encoding(false)) { AutoFlush = true };
            string bin = Path.Combine(runtime, "runtime");
            string node = Path.Combine(bin, "node.exe");
            var info = new ProcessStartInfo(node, "--import ./desktop/parent.mjs src/server.js")
            {
                WorkingDirectory = Path.Combine(runtime, "app"),
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardInput = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8,
                StandardErrorEncoding = Encoding.UTF8
            };
            var vars = info.EnvironmentVariables;
            vars.Remove("NODE_OPTIONS");
            vars["HOST"] = "127.0.0.1";
            vars["PORT"] = port.ToString();
            vars["NO_BROWSER"] = "1";
            vars["SOUNDSTICK_DATA_DIR"] = dataDir;
            if (string.IsNullOrEmpty(vars["FFMPEG_PATH"])) vars["FFMPEG_PATH"] = Path.Combine(bin, "ffmpeg.exe");
            if (string.IsNullOrEmpty(vars["FFPROBE_PATH"])) vars["FFPROBE_PATH"] = Path.Combine(bin, "ffprobe.exe");
            if (string.IsNullOrEmpty(vars["YTDLP_PATH"]))
            {
                // An installed yt-dlp is kept up to date by the user: it wins over the bundled one
                string installed = FindInPath("yt-dlp.exe");
                vars["YTDLP_PATH"] = installed ?? Path.Combine(bin, "yt-dlp", "yt-dlp.exe");
                if (installed == null) vars["YTDLP_JS_RUNTIME"] = "node:" + node;
            }

            server = new Process { StartInfo = info, EnableRaisingEvents = true };
            server.OutputDataReceived += OnLine;
            server.ErrorDataReceived += OnLine;
            server.Exited += delegate { if (!stopping) Fail(null); };
            server.Start();
            server.BeginOutputReadLine();
            server.BeginErrorReadLine();
        }

        void OnLine(object sender, DataReceivedEventArgs e)
        {
            if (e.Data == null) return;
            lock (lastLines)
            {
                log.WriteLine(e.Data);
                lastLines.AppendLine(e.Data);
                if (lastLines.Length > 800) lastLines.Remove(0, lastLines.Length - 800);
            }
        }

        // ---------- Stop ----------

        void Stop()
        {
            if (stopping) return;
            stopping = true;
            quit.Enabled = false;
            SetState(Tr("stopping…", "arresto…", "deteniendo…"), false);
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    if (server != null && !server.HasExited)
                    {
                        server.StandardInput.Close(); // see desktop/parent.mjs
                        if (!server.WaitForExit(6000)) server.Kill();
                    }
                }
                catch (Exception) { }
                OnUi(Quit);
            });
        }

        void Fail(string detail)
        {
            if (stopping) return;
            stopping = true;
            OnUi(delegate
            {
                lock (lastLines) if (detail == null) detail = lastLines.ToString();
                try { if (server != null && !server.HasExited) server.Kill(); } catch (Exception) { }
                MessageBox.Show(detail + "\n\nLog: " + Path.Combine(dataDir, "soundstick-app.log"),
                    Tr("SoundStick has stopped", "SoundStick si è fermato", "SoundStick se ha detenido"), MessageBoxButtons.OK, MessageBoxIcon.Warning);
                Quit();
            });
        }

        void Quit()
        {
            tray.Visible = false;
            ExitThread();
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing) tray.Dispose();
            base.Dispose(disposing);
        }

        // ---------- Ports ----------

        static bool IsSoundStick(int port)
        {
            try
            {
                var request = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:" + port + "/api/status");
                request.Timeout = 4000;
                request.Proxy = null;
                using (var response = request.GetResponse())
                using (var reader = new StreamReader(response.GetResponseStream()))
                {
                    string body = reader.ReadToEnd();
                    return body.Contains("\"whatsapp\"") && body.Contains("\"ffmpeg\"");
                }
            }
            catch (Exception) { return false; }
        }

        static bool IsFree(int port)
        {
            var listener = new TcpListener(IPAddress.Loopback, port) { ExclusiveAddressUse = true };
            try { listener.Start(); listener.Stop(); return true; }
            catch (SocketException) { return false; }
        }

        static int FreePort()
        {
            var listener = new TcpListener(IPAddress.Loopback, 0);
            listener.Start();
            try { return ((IPEndPoint)listener.LocalEndpoint).Port; }
            finally { listener.Stop(); }
        }
    }
}
