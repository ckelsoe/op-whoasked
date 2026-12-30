import AppKit
import Core
import ServiceManagement
import Sparkle
import SwiftUI
import UniformTypeIdentifiers

/// op-whoasked opened as an app: the settings window, the menu bar item when that option is on, or
/// (`--check-updates`, from the wrapper once a day) a quiet Sparkle check that quits when it is done.
enum AppMode {
    static let menuBarKey = "ShowMenuBar"
    static var menuBarOn: Bool { UserDefaults.standard.bool(forKey: menuBarKey) }
    static let allowedAppsKey = "AllowedApps"
    static let askedAppsKey = "AskedApps"
    /// The sound a new prompt plays: a Mac sound's name ("Glass") or a loud tone's path. None when absent or empty.
    nonisolated static let soundKey = "PromptSound"
    /// From 0 to 1, where 1 is the Mac's own volume.
    nonisolated static let volumeKey = "PromptSoundVolume"
    /// iPhone tones that macOS comes with, each louder than all its alert sounds. A later macOS can move them.
    static let loudTones = [
        "Ringtones/Alarm", "AlertTones/Classic/Alert", "Ringtones/Bark", "AlertTones/Classic/Choo Choo",
        "Ringtones/Digital", "AlertTones/Classic/Horn", "Ringtones/Old Car Horn", "Ringtones/Old Phone",
        "Ringtones/Radar", "Ringtones/Sonar",
    ].map { "/System/Library/PrivateFrameworks/ToneLibrary.framework/Resources/\($0).m4r" }
    /// Held here because a sound that nothing holds stops. The box and the settings window are separate processes,
    /// and each plays from one place.
    nonisolated(unsafe) private(set) static var playing: NSSound?

    /// Plays the chosen sound at the chosen volume, in place of one that still plays.
    nonisolated static func playSound() {
        playing?.stop()
        let sound = UserDefaults.standard.string(forKey: soundKey) ?? ""
        playing = sound.hasPrefix("/") ? NSSound(contentsOfFile: sound, byReference: true) : NSSound(named: sound)
        playing?.volume = Float(UserDefaults.standard.object(forKey: volumeKey) as? Double ?? 1)
        playing?.play()
    }

    /// The apps to show the box for. Until the app first starts after 0.2.2, they are still in the old text file.
    static var allowedAppNames: Set<String> {
        UserDefaults.standard.stringArray(forKey: allowedAppsKey).map(Set.init)
            ?? (try? String(contentsOf: appListURL, encoding: .utf8)).map(allowedApps(fromList:))
            ?? defaultAllowedApps
    }
    private(set) static var controller: SPUStandardUpdaterController?
    private static var settingsWindow: NSWindow?
    private static var logWindow: NSWindow?
    private static var statusItem: NSStatusItem?
    private static let historyMenu = HistoryMenu()

    static func run(checkOnly: Bool) -> Never {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        refreshWrapper()
        if UserDefaults.standard.stringArray(forKey: allowedAppsKey) == nil {
            UserDefaults.standard.set(allowedAppNames.sorted(), forKey: allowedAppsKey)
            try? FileManager.default.removeItem(at: appListURL)
        }
        // No menu bar of its own, but the main menu still gives the window ⌘Q and ⌘W.
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "Quit op-whoasked", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        // An Edit menu, so ⌘C, ⌘V and ⌘A work in the log window and its filter field.
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        application.mainMenu = NSMenu()
        application.mainMenu?.addItem(withTitle: "op-whoasked", action: nil, keyEquivalent: "").submenu = appMenu
        application.mainMenu?.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = editMenu
        let delegate = AppDelegate(quitWhenDone: checkOnly)
        application.delegate = delegate
        let controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: delegate, userDriverDelegate: delegate)
        self.controller = controller
        if checkOnly {
            guard controller.updater.automaticallyChecksForUpdates else { exit(0) }
            controller.updater.checkForUpdatesInBackground()
            // A check that never ends (no network reply) must not leave a process behind.
            Task {
                try? await Task.sleep(for: .seconds(120))
                if !application.windows.contains(where: \.isVisible) { application.terminate(nil) }
            }
        } else if menuBarOn {
            showStatusItem(true)  // at login, and when opened again later: the window waits for a click
        } else {
            showSettings()
        }
        withExtendedLifetime(delegate) { application.run() }
        exit(0)
    }

    static func showSettings() {
        guard let controller else { return }
        if settingsWindow == nil {
            let view = SettingsView(updater: controller.updater)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "op-whoasked"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    settingsWindow = nil
                    // terminate, not exit: Sparkle installs a downloaded update when the app quits.
                    if !menuBarOn { Task { NSApplication.shared.terminate(nil) } }
                }
            }
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate()
    }

    /// The log window: every kept request in a table. The history exists only while the menu bar option is on.
    /// With a request, a new window opens with that request selected.
    static func showLog(selecting request: Request? = nil) {
        if request != nil {
            logWindow?.setFrameAutosaveName("")  // free the name now: the closed window may live until this turn ends
            logWindow?.close()
            logWindow = nil
        }
        if logWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: LogView(select: request)))
            window.title = "1Password Requests"
            window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 1120, height: 480))
            if !window.setFrameUsingName("RequestLog") { window.center() }  // restore first, then save changes
            window.setFrameAutosaveName("RequestLog")
            // A new window each time: it opens unfiltered, newest first, and stops reading the history when closed.
            let closing = ObjectIdentifier(window)
            NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { _ in
                // Only this window: a window that replaced it stays.
                MainActor.assumeIsolated { if logWindow.map(ObjectIdentifier.init) == closing { logWindow = nil } }
            }
            logWindow = window
        }
        logWindow?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate()
    }

    /// The settings switch: the menu bar item plus a login item. Turning it off deletes the history.
    static func setMenuBar(_ on: Bool) -> String? {
        UserDefaults.standard.set(on, forKey: menuBarKey)
        showStatusItem(on)
        if !on { try? FileManager.default.removeItem(at: historyURL) }
        do {
            if on {
                try SMAppService.mainApp.register()
            } else if SMAppService.mainApp.status != .notRegistered {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            return error.localizedDescription
        }
        return nil
    }

    /// An update brings a new wrapper: an installed one of ours is replaced so it matches this version.
    private static func refreshWrapper() {
        guard let bundled = Bundle.main.url(forResource: "op", withExtension: nil),
            let new = try? Data(contentsOf: bundled), let old = try? Data(contentsOf: wrapperURL), new != old,
            wrapperStatus(existing: String(decoding: old, as: UTF8.self)) == .ours
        else { return }
        // A rename swaps it in one step, so an op call never finds it half written or not executable.
        let temp = wrapperURL.appendingPathExtension("new")
        guard (try? new.write(to: temp)) != nil,
            (try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: temp.path)) != nil
        else { return }
        rename(temp.path, wrapperURL.path)
    }

    private static func showStatusItem(_ on: Bool) {
        if on, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(
                systemSymbolName: "person.badge.key", accessibilityDescription: "op-whoasked")
            item.menu = NSMenu()
            item.menu?.delegate = historyMenu
            statusItem = item
        } else if !on, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

}

/// The menu bar item's menu, built each time it opens from the history the boxes write.
final class HistoryMenu: NSObject, NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let requests = loadHistory(limit: menuLimit)
        menu.addItem(.sectionHeader(title: requests.isEmpty ? "No 1Password requests yet" : "1Password requests"))
        for request in requests {
            let time = shortTime(request.time)
            let title = "\(request.session ?? request.terminal): \(request.command)"
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.subtitle = requestSubtitle(request, time: time)
            item.submenu = detailsMenu(request, time: time)  // opens on hover
            menu.addItem(item)
        }
        if !requests.isEmpty { add("Show All Requests…", #selector(showLog), to: menu) }
        menu.addItem(.separator())
        if !requests.isEmpty { add("Clear History", #selector(clear), to: menu) }
        add("Settings…", #selector(settings), to: menu)
        let update = NSMenuItem(
            title: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
            keyEquivalent: "")
        update.target = AppMode.controller
        menu.addItem(update)
        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(title: "Quit op-whoasked", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, to menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    /// The panel beside a request row: every known detail in two columns, then Copy Details and Show in Log Window.
    private func detailsMenu(_ request: Request, time: String) -> NSMenu {
        let menu = NSMenu()
        let view = NSHostingView(rootView: RequestDetailsView(rows: requestDetailRows(request, time: time)))
        view.frame.size = view.fittingSize
        let details = NSMenuItem()
        details.view = view
        menu.addItem(details)
        menu.addItem(.separator())
        add("Copy Details", #selector(copyRequest), to: menu).representedObject = requestDetails(request, time: time)
        add("Show in Log Window", #selector(showInLog), to: menu).representedObject = request
        return menu
    }

    @objc private func copyRequest(_ item: NSMenuItem) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.representedObject as? String ?? "", forType: .string)
    }

    @objc private func showInLog(_ item: NSMenuItem) { AppMode.showLog(selecting: item.representedObject as? Request) }

    @objc private func clear() { try? FileManager.default.removeItem(at: historyURL) }
    @objc private func settings() { AppMode.showSettings() }
    @objc private func showLog() { AppMode.showLog() }
}

/// Reads the history, trims it to `historyLimit` requests and returns the newest `limit`, newest first.
private func loadHistory(limit: Int) -> [Request] {
    let text = (try? String(contentsOf: historyURL, encoding: .utf8)) ?? ""
    // shortcut: a box or wrapper that appends between this read and the write loses its line; fine for a log.
    if let trimmed = trimmedHistory(text, keep: historyLimit) {
        try? trimmed.write(to: historyURL, atomically: true, encoding: .utf8)
    }
    return recentRequests(fromHistory: text, limit: limit)
}

private func requestCount(_ count: Int) -> String { count == 1 ? "1 request" : "\(count) requests" }

/// The time alone for today, else the date and time.
nonisolated private func shortTime(_ date: Date) -> String {
    Calendar.current.isDateInToday(date)
        ? date.formatted(date: .omitted, time: .shortened) : date.formatted(date: .abbreviated, time: .shortened)
}

/// One row of the log window. Unknown values are empty, so the columns sort as text.
nonisolated private struct LogRow: Identifiable {
    let id: Int
    let request: Request
    var time: Date { request.time }
    var session: String { request.session ?? "" }
    var terminal: String { request.terminal }
    var repo: String { request.repo ?? "" }
    var folder: String { request.folder }
    var caller: String { request.caller }
    var command: String { request.command }
    var result: String { resultText(exitCode: request.exitCode) ?? "" }
    var waited: Int { request.seconds ?? -1 }
    var details: String { requestDetails(request, time: shortTime(request.time)) }
}

/// Every known detail of a request in two columns: labels on the right edge of the first, values in the second.
private struct RequestDetailsView: View {
    let rows: [(label: String, value: String)]

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 3) {
            ForEach(rows.indices, id: \.self) { index in
                GridRow {
                    Text(rows[index].label)
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    Text(middleTruncated(rows[index].value, to: 60))
                        .fontWeight(rows[index].label == "Session" ? .semibold : .regular)
                }
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// Every kept request, newest first: sort by any column, filter, copy rows, clear the history.
struct LogView: View {
    /// The request that Show in Log Window asked for: selected on the first read of the history.
    private let select: Request?
    @State private var rows: [LogRow] = []
    @State private var filter = ""
    @State private var sortOrder = [KeyPathComparator(\LogRow.time, order: .reverse)]
    @State private var selection = Set<LogRow.ID>()
    @State private var confirmClear = false
    @FocusState private var filterFocused: Bool

    init(select: Request? = nil) { self.select = select }

    private var shown: [LogRow] {
        rows.filter { requestMatches($0.request, filter: filter) }.sorted(using: sortOrder)
    }

    var body: some View {
        let shown = shown
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                filterField
                Text(filter.isEmpty ? requestCount(rows.count) : "\(shown.count) of \(requestCount(rows.count))")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Button("Clear History…") { confirmClear = true }
                    .disabled(rows.isEmpty)
            }
            .padding(10)
            Table(shown, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Time", value: \.time) { Text(shortTime($0.time)) }
                    .width(min: 70, ideal: 90)
                TableColumn("Session", value: \.session).width(min: 60, ideal: 120)
                TableColumn("Terminal", value: \.terminal).width(min: 50, ideal: 70)
                TableColumn("Repo", value: \.repo).width(min: 50, ideal: 100)
                TableColumn("Folder", value: \.folder).width(min: 60, ideal: 160)
                TableColumn("Caller", value: \.caller).width(min: 50, ideal: 110)
                TableColumn("Command", value: \.command).width(min: 60, ideal: 100)
                TableColumn("Result", value: \.result).width(min: 50, ideal: 120)
                TableColumn("Waited", value: \.waited) { Text($0.waited < 0 ? "" : "\($0.waited) s") }
                    .width(min: 40, ideal: 50)
            }
            .contextMenu(forSelectionType: LogRow.ID.self) { ids in
                Button("Copy") { copy(ids) }.disabled(ids.isEmpty)
            }
            .onCopyCommand {
                let text = details(selection)
                return text.isEmpty ? [] : [NSItemProvider(object: text as NSString)]
            }
        }
        .frame(minWidth: 640, minHeight: 240)
        // Read the history every 2 s while the window is open: new requests, the menu's Clear History and the
        // Settings switch all change it. Unchanged, nothing redraws and the selection stays.
        .task {
            while !Task.isCancelled {
                reload()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .confirmationDialog("Clear the request history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) {
                try? FileManager.default.removeItem(at: historyURL)
                reload()
            }
        } message: {
            Text(
                "This deletes \(rows.count == 1 ? "the 1 request" : "all \(requestCount(rows.count))"). op-whoasked keeps listing new ones."
            )
        }
    }

    /// A filter field that stands out: a magnifying glass, a readable placeholder and a visible border.
    private var filterField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("", text: $filter)
                .textFieldStyle(.plain)
                .focused($filterFocused)
                .accessibilityLabel("Filter requests")
                // Drawn by hand: the system placeholder is too faint to read.
                .overlay(alignment: .leading) {
                    if filter.isEmpty {
                        Text("Filter requests")
                            .foregroundStyle(.primary.opacity(0.65))
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            if !filter.isEmpty {
                Button {
                    filter = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Clear filter")
                .help("Clear filter")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(width: 260)
        .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 7))
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(
                    filterFocused ? Color.accentColor : Color(nsColor: .secondaryLabelColor),
                    lineWidth: filterFocused ? 2 : 1)
        }
        .contentShape(.rect)
        .onTapGesture { filterFocused = true }
    }

    private func reload() {
        let requests = loadHistory(limit: historyLimit)
        guard requests != rows.map(\.request) else { return }  // unchanged: keep the selection for ⌘C
        let first = rows.isEmpty
        rows = requests.enumerated().map { LogRow(id: $0.offset, request: $0.element) }
        selection = []
        if first, let select, let row = rows.first(where: { isSameRequest($0.request, select) }) {
            selection = [row.id]
        }
    }

    private func details(_ ids: Set<LogRow.ID>) -> String {
        shown.filter { ids.contains($0.id) }.map(\.details).joined(separator: "\n\n")
    }

    private func copy(_ ids: Set<LogRow.ID>) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(details(ids), forType: .string)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    let quitWhenDone: Bool

    init(quitWhenDone: Bool) { self.quitWhenDone = quitWhenDone }

    // Opening the app again while its menu bar item runs shows the settings window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppMode.showSettings()
        return false
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        if quitWhenDone { NSApplication.shared.terminate(nil) }
    }

    // The app has no Dock icon, so a found update brings Sparkle's window to the front.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        NSApplication.shared.activate()
    }
}

struct SettingsView: View {
    let updater: SPUUpdater
    @State private var wrapper = WrapperStatus.absent
    @State private var shellFinds = ""
    @State private var allowed: Set<String> = []
    @State private var asked: [String] = []
    @State private var checksAutomatically = false
    @State private var problem: String?
    @AppStorage(AppMode.menuBarKey) private var menuBar = false
    @AppStorage(AppMode.soundKey) private var sound = ""
    @AppStorage(AppMode.volumeKey) private var volume = 1.0
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginProblem: String?

    private var bundledWrapper: URL? { Bundle.main.url(forResource: "op", withExtension: nil) }

    var body: some View {
        Form {
            Text("Shows who is asking beside each 1Password CLI prompt.")
                .foregroundStyle(.secondary)
            Section("op command") {
                LabeledContent("~/.local/bin/op", value: wrapperText)
                LabeledContent("Your shell runs", value: shellFinds.isEmpty ? "…" : shellFinds)
                if wrapper == .ours, !shellFinds.isEmpty, shellFinds != wrapperURL.path {
                    Text("Put ~/.local/bin before Homebrew on PATH in ~/.zshrc, or the box never shows.")
                        .foregroundStyle(.orange)
                }
                if let problem { Text(problem).foregroundStyle(.red) }
                Button(wrapper == .ours ? "Remove op command" : "Install op command", action: toggleWrapper)
                    .disabled(wrapper == .other || bundledWrapper == nil)
            }
            Section("Show the box for requests from") {
                ForEach(installedTerminals, id: \.processAppName) { terminal in
                    Toggle(terminal.name, isOn: appBinding(terminal.processAppName))
                }
                let others = allowed.union(asked).subtracting(installedTerminals.map(\.processAppName)).sorted()
                ForEach(others, id: \.self) { app in
                    Toggle(isOn: appBinding(app)) {
                        Text(app)
                        if !allowed.contains(app) { Text("Ran op recently") }
                    }
                }
                Button("Add App…", action: addApp)
            }
            Section {
                Picker("Play a sound when 1Password asks", selection: $sound) {
                    Text("None").tag("")
                    Section("Loud") {
                        ForEach(AppMode.loudTones.filter(FileManager.default.fileExists), id: \.self) {
                            Text(fileTitle($0))
                        }
                    }
                    Section("Mac sounds") {
                        ForEach(systemSounds, id: \.self) { Text($0) }
                    }
                }
                .onChange(of: sound) { AppMode.playSound() }  // a preview of the choice
                if !sound.isEmpty {
                    Slider(value: $volume, in: 0.1...1) {
                        Text("Volume")
                    } minimumValueLabel: {
                        Image(systemName: "speaker.fill")
                    } maximumValueLabel: {
                        Image(systemName: "speaker.wave.3.fill")
                    } onEditingChanged: { editing in
                        if !editing { AppMode.playSound() }
                    }
                }
            }
            Section("Menu bar") {
                Toggle(
                    "Show recent requests in the menu bar",
                    isOn: Binding(
                        get: { menuBar },
                        set: {
                            loginProblem = AppMode.setMenuBar($0)
                            loginStatus = SMAppService.mainApp.status
                        }))
                Text("op-whoasked then stays open and starts at login. Turning this off deletes the list.")
                    .foregroundStyle(.secondary)
                if let loginProblem { Text(loginProblem).foregroundStyle(.red) }
                if menuBar { Button("Show All Requests…") { AppMode.showLog() } }
                if menuBar, loginStatus == .requiresApproval {
                    LabeledContent("Start at login needs your approval") {
                        Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
            }
            Section("Updates") {
                Toggle("Check for updates automatically", isOn: $checksAutomatically)
                    .onChange(of: checksAutomatically) { updater.automaticallyChecksForUpdates = checksAutomatically }
                Button("Check for Updates…") { updater.checkForUpdates() }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize()
        .onDisappear { AppMode.playing?.stop() }  // a long tone's preview
        .task {
            checksAutomatically = updater.automaticallyChecksForUpdates
            refresh()
            shellFinds = await whichOp()
        }
    }

    private var wrapperText: String {
        switch wrapper {
        case .absent: "Not installed"
        case .ours: "Installed"
        case .other: "Another program; op-whoasked leaves it alone"
        }
    }

    private func refresh() {
        wrapper = wrapperStatus(existing: try? String(contentsOf: wrapperURL, encoding: .utf8))
        allowed = AppMode.allowedAppNames
        asked = UserDefaults.standard.stringArray(forKey: AppMode.askedAppsKey) ?? []
    }

    private func toggleWrapper() {
        problem = nil
        do {
            let files = FileManager.default
            if wrapper == .ours {
                try files.removeItem(at: wrapperURL)
            } else if let bundledWrapper, wrapper == .absent {
                try files.createDirectory(at: wrapperURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try files.copyItem(at: bundledWrapper, to: wrapperURL)
                try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapperURL.path)
            }
        } catch {
            problem = error.localizedDescription
        }
        refresh()
        Task { shellFinds = await whichOp() }
    }

    /// The sounds macOS comes with, by the names `NSSound(named:)` takes.
    private var systemSounds: [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? []
        return files.map(fileTitle).sorted()
    }

    private func fileTitle(_ path: String) -> String {
        URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    /// Installed terminals from `knownTerminals`, with the name the box matches in the process tree.
    private var installedTerminals: [(name: String, processAppName: String)] {
        let folders = ["/Applications/", "/System/Applications/", NSHomeDirectory() + "/Applications/"]
        return knownTerminals.compactMap { known in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: known.bundleID),
                folders.contains(where: url.path.hasPrefix)
            else { return nil }
            let fileName = url.deletingPathExtension().lastPathComponent
            return (fileName, known.processAppName ?? fileName)
        }
    }

    private func appBinding(_ app: String) -> Binding<Bool> {
        Binding(
            get: { allowed.contains(app) },
            set: { on in
                if on { allowed.insert(app) } else { allowed.remove(app) }
                UserDefaults.standard.set(allowed.sorted(), forKey: AppMode.allowedAppsKey)
            })
    }

    /// Adds an app chosen in Applications, by the name the box finds for it in the process tree.
    private func addApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let id = Bundle(url: url)?.bundleIdentifier
        let name = knownTerminals.first { $0.bundleID == id }?.processAppName
        appBinding(name ?? url.deletingPathExtension().lastPathComponent).wrappedValue = true
    }
}

/// The `op` that a new login shell runs, which tells whether ~/.local/bin comes first on PATH.
private func whichOp() async -> String {
    await Task.detached {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lic", "command -v op"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "unknown" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        return lines.last.map(String.init) ?? "op not found"
    }.value
}
