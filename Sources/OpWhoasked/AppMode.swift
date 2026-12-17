import AppKit
import Core
import Sparkle
import SwiftUI

/// op-whoasked opened as an app: the settings window, or (`--check-updates`, from the wrapper once a day) a quiet
/// Sparkle check that quits when it is done.
enum AppMode {
    static func run(checkOnly: Bool) -> Never {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let delegate = UpdaterDelegate(quitWhenDone: checkOnly)
        let controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: delegate, userDriverDelegate: delegate)
        if checkOnly {
            guard controller.updater.automaticallyChecksForUpdates else { exit(0) }
            controller.updater.checkForUpdatesInBackground()
            // A check that never ends (no network reply) must not leave a process behind.
            Task {
                try? await Task.sleep(for: .seconds(120))
                if !application.windows.contains(where: \.isVisible) { exit(0) }
            }
        } else {
            showSettings(updater: controller.updater)
        }
        withExtendedLifetime((delegate, controller)) { application.run() }
        exit(0)
    }

    private static func showSettings(updater: SPUUpdater) {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(updater: updater)))
        window.title = "op-whoasked"
        window.styleMask = [.titled, .closable]
        window.center()
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) {
            _ in exit(0)
        }
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate()
    }
}

final class UpdaterDelegate: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    let quitWhenDone: Bool

    init(quitWhenDone: Bool) { self.quitWhenDone = quitWhenDone }

    // op-whoasked runs only when needed, so after an update there is nothing to start again.
    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool { false }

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
    @State private var checksAutomatically = false
    @State private var problem: String?

    private let wrapperURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/op")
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
                let others = allowed.subtracting(installedTerminals.map(\.processAppName)).sorted()
                if !others.isEmpty { LabeledContent("Other apps", value: others.joined(separator: ", ")) }
                Button("Edit Other Apps…", action: editList)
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
        let list = (try? String(contentsOf: appListURL, encoding: .utf8)).map(allowedApps(fromList:))
        allowed = list ?? defaultAllowedApps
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
            set: { enabled in
                let text = try? String(contentsOf: appListURL, encoding: .utf8)
                do {
                    try FileManager.default.createDirectory(
                        at: appListURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try updatedAppList(text, app: app, enabled: enabled)
                        .write(to: appListURL, atomically: true, encoding: .utf8)
                } catch {
                    problem = error.localizedDescription
                }
                refresh()
            })
    }

    private func editList() {
        let files = FileManager.default
        if !files.fileExists(atPath: appListURL.path) {
            try? files.createDirectory(at: appListURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? defaultAppList.write(to: appListURL, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(appListURL)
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
