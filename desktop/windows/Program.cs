// SoundStick for Windows: one portable .exe that carries the app, starts the local server
// and lives in the notification area. Built with the C# compiler that comes with Windows (C# 5).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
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

    [STAThread]
    static void Main()
    {
        bool first;
        using (var mutex = new Mutex(true, "Local\\SoundStickStudio", out first))
        {
            if (!first)
            {
                // Already in the notification area: opening it again shows the page
                try { Process.Start(File.ReadAllText(Launcher.AddressFile)); } catch (Exception) { }
                return;
            }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            using (var launcher = new Launcher()) Application.Run(launcher);
            GC.KeepAlive(mutex);
        }
    }

    sealed class Launcher : ApplicationContext
    {
        const int DefaultPort = 3456;
        static readonly string LocalDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "duck", "SoundStick");
        public static readonly string AddressFile = Path.Combine(LocalDir, "address.txt");

        readonly SynchronizationContext ui;
        readonly NotifyIcon tray = new NotifyIcon();
        readonly ToolStripMenuItem state = new ToolStripMenuItem { Enabled = false };
        readonly ToolStripMenuItem open = new ToolStripMenuItem(Tr("Open in browser", "Apri nel browser", "Abrir en el navegador"));
        readonly ToolStripMenuItem stop = new ToolStripMenuItem("Stop");
        readonly string dataDir;
        readonly StringBuilder lastLines = new StringBuilder();
        StreamWriter log;
        Process server;
        int port = DefaultPort;
        bool ready;
        volatile bool stopping;

        public Launcher()
        {
            string custom = Environment.GetEnvironmentVariable("SOUNDSTICK_DATA_DIR");
            dataDir = string.IsNullOrEmpty(custom)
                ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "duck", "SoundStick")
                : custom;

            var menu = new ContextMenuStrip();
            open.Font = new Font(open.Font, FontStyle.Bold);
            open.Click += delegate { OpenPage(); };
            stop.Text = Tr("Stop", "Stop", "Detener");
            stop.Click += delegate { Stop(); };
            menu.Items.AddRange(new ToolStripItem[] { state, new ToolStripSeparator(), open, stop });
            ui = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();

            using (var icon = Resource("icon.ico")) tray.Icon = new Icon(icon, SystemInformation.SmallIconSize);
            tray.ContextMenuStrip = menu;
            tray.MouseClick += delegate(object s, MouseEventArgs e) { if (e.Button == MouseButtons.Left) OpenPage(); };
            SetState(Tr("starting…", "avvio…", "iniciando…"), false);
            tray.Visible = true;
            ThreadPool.QueueUserWorkItem(delegate { Start(); });
        }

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
            Directory.CreateDirectory(LocalDir);
            File.WriteAllText(AddressFile, Address);
            OnUi(delegate
            {
                SetState(text, true);
                if (Environment.GetEnvironmentVariable("NO_BROWSER") != "1") OpenPage();
            });
        }

        // The app travels inside the .exe and is unpacked once per version
        string Unpack()
        {
            string id;
            using (var reader = new StreamReader(Resource("payload.id"))) id = reader.ReadToEnd().Trim();
            string root = Path.Combine(LocalDir, "runtime");
            string target = Path.Combine(root, id);
            if (Directory.Exists(target)) return target;

            OnUi(delegate
            {
                SetState(Tr("preparing the first start…", "preparo il primo avvio…", "preparando el primer inicio…"), false);
                tray.ShowBalloonTip(5000, "SoundStick", Tr("Preparing the first start, a few seconds…", "Preparo il primo avvio, qualche secondo…", "Preparando el primer inicio, unos segundos…"), ToolTipIcon.Info);
            });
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
            stop.Enabled = false;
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
            try { File.Delete(AddressFile); } catch (Exception) { }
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
