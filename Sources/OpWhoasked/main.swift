import AppKit
import Core

// The op wrapper starts this about a second after op, while op still waits (most likely on the
// 1Password prompt), and kills it when op exits. It shows only while the prompt
// is on screen and leaves once that prompt closes.
// Usage: op-whoasked -- <op arguments>
// Without "--" it runs as an app: the settings window, or with --check-updates a quiet update check.
let launchArgs = Array(CommandLine.arguments.dropFirst())
if launchArgs.first != "--" { AppMode.run(checkOnly: launchArgs.first == "--check-updates") }

let opArgs = Array(CommandLine.arguments.drop(while: { $0 != "--" }).dropFirst())
let env = ProcessInfo.processInfo.environment
let home = FileManager.default.homeDirectoryForCurrentUser.path

// MARK: Who is asking

func parent(of pid: pid_t) -> (ppid: pid_t, name: String)? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
    let name = withUnsafeBytes(of: info.kp_proc.p_comm) {
        String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
    }
    return (info.kp_eproc.e_ppid, name)
}

func executablePath(_ pid: pid_t) -> String? {
    var buffer = [CChar](repeating: 0, count: 4096)
    guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
    return String(decoding: buffer.prefix(while: { $0 != 0 }).map(UInt8.init), as: UTF8.self)
}

// Walk to launchd. The app is the outermost one, so Python.app or a helper app under a terminal never wins.
var names: [String] = []
var app: (name: String, depth: Int)?
var pid = getppid()
while pid > 1, let proc = parent(of: pid) {
    if let path = executablePath(pid), let name = appName(fromExecutablePath: path) { app = (name, names.count) }
    names.append(proc.name)
    pid = proc.ppid
}
guard let app else { exit(0) }

guard AppMode.allowedAppNames.contains(app.name) else {
    // The settings window offers the apps that ran op, so nobody has to type an app name.
    let asked = UserDefaults.standard.stringArray(forKey: AppMode.askedAppsKey) ?? []
    UserDefaults.standard.set(recentlyAsked(asked, adding: app.name), forKey: AppMode.askedAppsKey)
    CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)  // written before exit
    exit(0)
}

func repoName(from folder: String) -> String? {
    var url = URL(fileURLWithPath: folder)
    while url.path != "/" {
        if FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path) {
            return url.lastPathComponent
        }
        url.deleteLastPathComponent()
    }
    return nil
}

func rex(_ method: String) -> [String: Any]? {
    guard let block = env["REX_BLOCK"] else { return nil }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: (env["REX_BIN_DIR"] ?? "/opt/homebrew/bin") + "/rex")
    process.arguments = ["--timeout", "2s", "api", "call", "-s", block, method, "{\"block_id\":\"\(block)\"}"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

let folder = FileManager.default.currentDirectoryPath
// The session that asked: in Rex the tab as the sidebar lists it (a renamed tab shows its label, any other tab
// the title its program set); elsewhere the Claude Code session name.
let view = rex("session.view")
let tabWindow = (view?["windows"] as? [[String: Any]])?.first { window in
    ((window["layers"] as? [[String: Any]]) ?? []).contains { layer in
        ((layer["blocks"] as? [[String: Any]]) ?? []).contains { $0["block_id"] as? String == env["REX_BLOCK"] }
    }
}
let tabName =
    renamedTabLabel(tabWindow?["label"] as? String, windowID: tabWindow?["window_id"] as? String ?? "")
    ?? rex("com.superlogical.terminal.title")?["title"] as? String

// Claude Code keeps the session's name (/rename, or the title it made) in the session's transcript.
func claudeSessionName() -> String? {
    guard let id = env["CLAUDE_CODE_SESSION_ID"] else { return nil }
    let projects = (env["CLAUDE_CONFIG_DIR"] ?? home + "/.claude") + "/projects"
    for folder in (try? FileManager.default.contentsOfDirectory(atPath: projects)) ?? [] {
        let path = "\(projects)/\(folder)/\(id).jsonl"
        if let transcript = try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped) {
            return claudeTitle(fromTranscript: transcript)
        }
    }
    return nil
}

let claudeName = claudeSessionName()
let request = Request(
    time: Date(), session: [tabName, claudeName].compactMap { $0 }.first { !$0.isEmpty },
    terminal: terminalName(app.name), repo: repoName(from: folder),
    folder: folder.hasPrefix(home) ? "~" + folder.dropFirst(home.count) : folder,
    caller: callerSummary(Array(names.prefix(app.depth))), command: commandSummary(opArgs),
    id: env["OP_WHOASKED_ID"])
var rows: [(key: String, value: String, large: Bool)] = []
if let session = request.session { rows.append(("Session", session, true)) }
rows.append(("Terminal", request.terminal, false))
if let claudeName, claudeName != request.session { rows.append(("Claude", claudeName, false)) }
if let repo = request.repo { rows.append(("Repo", repo, false)) }
rows.append(("Folder", request.folder, false))
rows.append(("Caller", request.caller, false))
rows.append(("Command", request.command, false))

// With the menu bar option on, the request joins the history the menu lists. O_APPEND keeps lines from two boxes
// whole; the menu bar trims the file.
func logRequest() {
    guard UserDefaults.standard.bool(forKey: AppMode.menuBarKey) else { return }
    try? FileManager.default.createDirectory(
        at: historyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let file = open(historyURL.path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
    guard file >= 0 else { return }
    let line = Array(historyLine(request).utf8)
    _ = write(file, line, line.count)
    close(file)
}

// MARK: The box

let font = NSFont.systemFont(ofSize: 13)
let columns = NSMutableParagraphStyle()
columns.tabStops = [NSTextTab(textAlignment: .right, location: 84), NSTextTab(textAlignment: .left, location: 94)]
columns.lineSpacing = 3
let text = NSMutableAttributedString(
    string: "1Password request",
    attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor(white: 1, alpha: 0.6)])
for (key, value, large) in rows {
    text.append(
        NSAttributedString(
            string: "\n\t\(key)\t",
            attributes: [.font: font, .foregroundColor: NSColor(white: 1, alpha: 0.6), .paragraphStyle: columns]))
    text.append(
        NSAttributedString(
            string: middleTruncated(value, to: large ? 40 : 60),
            attributes: [
                .font: large ? NSFont.boldSystemFont(ofSize: 18) : font, .foregroundColor: NSColor.white,
                .paragraphStyle: columns,
            ]))
}
let label = NSTextField(labelWithAttributedString: text)
let size = label.fittingSize
label.frame = NSRect(x: 14, y: 12, width: size.width, height: size.height)
let box = NSView(frame: NSRect(x: 0, y: 0, width: size.width + 28, height: size.height + 24))
box.wantsLayer = true
box.layer?.backgroundColor = NSColor(white: 0.1, alpha: 1).cgColor
box.layer?.borderColor = NSColor(white: 1, alpha: 0.2).cgColor
box.layer?.borderWidth = 1
box.layer?.cornerRadius = 12
box.addSubview(label)

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
let panel = NSPanel(
    contentRect: box.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
panel.contentView = box
panel.isOpaque = false
panel.backgroundColor = .clear
panel.hasShadow = true
panel.ignoresMouseEvents = true
panel.level = .screenSaver
panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

// MARK: Placement

// The 1Password app draws the prompt above normal windows ("1Password Access Requested", layer 101 on 2026-12-17).
let promptOwners: Set<String> = ["1Password"]

func promptRect() -> CGRect? {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    for window in (windows as? [[String: Any]]) ?? [] {
        guard let owner = window[kCGWindowOwnerName as String] as? String, promptOwners.contains(owner),
            (window[kCGWindowLayer as String] as? Int ?? 0) > 0,
            let bounds = window[kCGWindowBounds as String] as? NSDictionary,
            let rect = CGRect(dictionaryRepresentation: bounds), (200...1000).contains(rect.width)
        else { continue }
        return rect
    }
    return nil
}

let primaryHeight = NSScreen.screens.first?.frame.height ?? 0

// CGWindowList uses a top-left origin on the primary screen; AppKit uses a bottom-left one.
func flipped(_ rect: CGRect) -> CGRect {
    CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
}

var logged = false
var pollsWithoutPrompt = 0

func place() {
    if getppid() == 1 { exit(0) }  // the wrapper died without killing us
    let prompt = promptRect()
    if prompt != nil, !logged {  // a request counts once 1Password shows its prompt
        logged = true
        logRequest()
        // Off the main thread: starting the audio takes about 0.2 s, which would delay the box.
        let sound = UserDefaults.standard.string(forKey: AppMode.soundKey) ?? ""
        Task.detached { NSSound(named: sound)?.play() }
    }
    // An answered prompt ends the box, though op can run on (op run's command, a slow fetch). The box waits about a
    // second first, in case 1Password replaces its prompt window.
    pollsWithoutPrompt = prompt == nil ? pollsWithoutPrompt + 1 : 0
    if logged, pollsWithoutPrompt >= 3 { exit(0) }
    // No prompt, no box: op can run long without one (an authorized op run), and a box by itself names nothing.
    guard let prompt else { return panel.orderOut(nil) }
    let anchor = CGPoint(x: flipped(prompt).midX, y: flipped(prompt).midY)
    let screen = NSScreen.screens.first { $0.frame.contains(anchor) } ?? NSScreen.screens.first
    guard let screen else { return }
    let frame = panelFrame(prompt: prompt, panel: panel.frame.size, screen: flipped(screen.visibleFrame))
    panel.setFrame(flipped(frame), display: true)
    panel.orderFrontRegardless()
}

place()
Task {
    while true {
        try? await Task.sleep(for: .milliseconds(300))
        place()
    }
}
application.run()
