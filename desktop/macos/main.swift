// SoundStick for macOS: starts the local server and lives in the menu bar.
import AppKit

private let language = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en"
private func tr(_ en: String, _ it: String, _ es: String) -> String {
    language == "it" ? it : language == "es" ? es : en
}

final class App: NSObject, NSApplicationDelegate {
    private let defaultPort = 3456
    private let env = ProcessInfo.processInfo.environment
    private let resources = Bundle.main.resourceURL!
    private var statusItem: NSStatusItem!
    private let stateLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let openItem = NSMenuItem(title: tr("Open in browser", "Apri nel browser", "Abrir en el navegador"), action: #selector(openPage), keyEquivalent: "o")
    private var server: Process?
    private var serverInput: Pipe?
    private var port = 3456
    private var ready = false
    private var stopping = false

    // Uses the data of a copy in ~/soundstick if WhatsApp is already linked there
    private lazy var dataDir: URL = {
        if let custom = env["SOUNDSTICK_DATA_DIR"], !custom.isEmpty { return URL(fileURLWithPath: custom) }
        let fm = FileManager.default
        let clone = fm.homeDirectoryForCurrentUser.appendingPathComponent("soundstick/data")
        if fm.fileExists(atPath: clone.appendingPathComponent("auth/creds.json").path) { return clone }
        return fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SoundStick")
    }()
    private var logFile: URL { dataDir.appendingPathComponent("soundstick-app.log") }
    private var pageURL: URL { URL(string: "http://127.0.0.1:\(port)/")! }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let logo = NSImage(contentsOf: resources.appendingPathComponent("icon.png"))
        logo?.size = NSSize(width: 20, height: 20)
        statusItem.button?.image = logo
        statusItem.button?.toolTip = "SoundStick"
        statusItem.button?.setAccessibilityLabel("SoundStick")

        let menu = NSMenu()
        menu.autoenablesItems = false
        stateLine.isEnabled = false
        openItem.target = self
        let quit = NSMenuItem(title: tr("Quit", "Esci", "Salir"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.items = [stateLine, .separator(), openItem, quit]
        statusItem.menu = menu
        start()
        showMenu()
    }

    // Opening the app again while it is running shows the menu again
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showMenu()
        return false
    }

    // The menu opens by itself under the logo. The short wait lets the logo take its place in the bar;
    // a timer and not DispatchQueue.main, which would stand still for as long as the menu is open
    private func showMenu() {
        Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
            guard let self, !self.stopping else { return }
            self.statusItem.button?.performClick(nil)
        }
    }

    @objc private func openPage() {
        guard ready else { return }
        NSWorkspace.shared.open(pageURL)
    }

    private func setState(_ text: String, ready: Bool) {
        self.ready = ready
        stateLine.title = "SoundStick · \(text)"
        openItem.isEnabled = ready
    }

    // MARK: Server

    private func start() {
        setState(tr("starting…", "avvio…", "iniciando…"), ready: false)
        let wanted = Int(env["PORT"] ?? "") ?? defaultPort
        DispatchQueue.global().async { [self] in
            let alreadyRunning = isSoundStick(on: wanted)
            let chosen = alreadyRunning || isFree(wanted) ? wanted : freePort()
            DispatchQueue.main.async { [self] in
                port = chosen
                if alreadyRunning {
                    // Two servers would fight over the same WhatsApp session: use the one that is there
                    setState(tr("started elsewhere", "avviato altrove", "iniciado aparte"), ready: true)
                } else {
                    launch()
                }
            }
        }
    }

    private func tool(_ name: String, bundled: String) -> String? {
        let candidates = [resources.appendingPathComponent("runtime/\(bundled)").path, "/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)"]
        // A yt-dlp from Homebrew is kept up to date by the user: it wins over the bundled one
        let ordered = name == "yt-dlp" ? [candidates[1], candidates[2], candidates[0]] : candidates
        return ordered.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func launch() {
        guard let node = tool("node", bundled: "node") else { return fail("Node.js: not found") }
        do {
            try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: logFile.path, contents: nil)
            let log = try FileHandle(forWritingTo: logFile)

            var vars = env
            vars.removeValue(forKey: "NODE_OPTIONS")
            vars["HOST"] = "127.0.0.1"
            vars["PORT"] = String(port)
            vars["NO_BROWSER"] = "1"
            vars["SOUNDSTICK_DATA_DIR"] = dataDir.path
            vars["FFMPEG_PATH"] = env["FFMPEG_PATH"] ?? tool("ffmpeg", bundled: "ffmpeg")
            vars["FFPROBE_PATH"] = env["FFPROBE_PATH"] ?? tool("ffprobe", bundled: "ffprobe")
            if let ytdlp = env["YTDLP_PATH"] ?? tool("yt-dlp", bundled: "yt-dlp/yt-dlp_macos") {
                vars["YTDLP_PATH"] = ytdlp
                if ytdlp.hasPrefix(resources.path) { vars["YTDLP_JS_RUNTIME"] = "node:\(node)" }
            }

            let process = Process()
            let input = Pipe()
            process.executableURL = URL(fileURLWithPath: node)
            process.arguments = ["--import", "./desktop/parent.mjs", "src/server.js"]
            process.currentDirectoryURL = resources.appendingPathComponent("app")
            process.environment = vars
            process.standardInput = input
            process.standardOutput = log
            process.standardError = log
            process.terminationHandler = { [weak self] _ in
                // Not DispatchQueue.main: it stands still while AppKit waits for the reply to .terminateLater
                RunLoop.main.perform(inModes: [.common, .modalPanel]) { self?.serverEnded() }
                CFRunLoopWakeUp(CFRunLoopGetMain())
            }
            try process.run()
            server = process
            serverInput = input
            waitUntilReady()
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func waitUntilReady() {
        let port = self.port
        DispatchQueue.global().async { [self] in
            let deadline = Date().addingTimeInterval(60)
            while Date() < deadline, server?.isRunning == true {
                if isSoundStick(on: port) {
                    DispatchQueue.main.async { self.setState(tr("running", "attivo", "activo"), ready: true) }
                    return
                }
                Thread.sleep(forTimeInterval: 0.25)
            }
            DispatchQueue.main.async { [self] in
                if server?.isRunning == true { fail(tr("It is taking too long to start.", "Ci mette troppo ad avviarsi.", "Tarda demasiado en iniciarse.")) }
            }
        }
    }

    private func serverEnded() {
        server = nil
        if stopping {
            NSApp.reply(toApplicationShouldTerminate: true)
        } else {
            let log = (try? String(contentsOf: logFile, encoding: .utf8)) ?? ""
            fail(String(log.suffix(600)))
        }
    }

    private func fail(_ detail: String) {
        statusItem.menu?.cancelTracking()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = tr("SoundStick has stopped", "SoundStick si è fermato", "SoundStick se ha detenido")
        alert.informativeText = "\(detail)\n\nLog: \(logFile.path)"
        alert.runModal()
        NSApp.terminate(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let process = server, process.isRunning else { return .terminateNow }
        if stopping { return .terminateLater }
        stopping = true
        setState(tr("stopping…", "arresto…", "deteniendo…"), ready: false)
        try? serverInput?.fileHandleForWriting.close() // see desktop/parent.mjs
        DispatchQueue.global().asyncAfter(deadline: .now() + 6) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        return .terminateLater
    }

    // MARK: Ports

    private func isSoundStick(on port: Int) -> Bool {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/status")!)
        request.timeoutInterval = 4
        let done = DispatchSemaphore(value: 0)
        var found = false
        URLSession.shared.dataTask(with: request) { data, _, _ in
            if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                found = json["whatsapp"] != nil && json["ffmpeg"] != nil
            }
            done.signal()
        }.resume()
        done.wait()
        return found
    }

    private func bound(_ port: Int) -> Int? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        return withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                guard Darwin.bind(fd, $0, size) == 0, getsockname(fd, $0, &size) == 0 else { return nil }
                return Int(in_port_t(bigEndian: pointer.pointee.sin_port))
            }
        }
    }
    private func isFree(_ port: Int) -> Bool { bound(port) != nil }
    private func freePort() -> Int { bound(0) ?? 3457 }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
