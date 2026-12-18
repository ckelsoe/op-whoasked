import CoreGraphics
import Foundation

/// The app a process belongs to: the outermost `.app` bundle in its executable path.
/// "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper.app/..." gives "Visual Studio Code".
public func appName(fromExecutablePath path: String) -> String? {
    guard let bundle = path.split(separator: "/").first(where: { $0.hasSuffix(".app") }) else { return nil }
    return String(bundle.dropLast(4))
}

/// The app names to show the box for, one per line; blank lines and `#` comments are skipped.
public func allowedApps(fromList text: String) -> Set<String> {
    Set(
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") })
}

public let defaultAllowedApps: Set<String> = ["Rex Server"]

/// The app list file. The settings window creates it with `defaultAppList` and opens it in the text editor.
public let appListURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".config/op-whoasked/apps.txt")

public let defaultAppList = """
    # Apps that show the op-whoasked box, one per line: the terminal's app bundle name,
    # as the box title shows it outside Rex. Lines that start with # are skipped.
    Rex Server

    """

/// Terminal apps the settings window offers as switches when installed. `processAppName` is the app name the box
/// finds in the process tree when it differs from the app's file name: Rex runs its shells in "Rex Server".
public let knownTerminals: [(bundleID: String, processAppName: String?)] = [
    ("com.superlogical.rex", "Rex Server"), ("com.apple.Terminal", nil), ("com.googlecode.iterm2", nil),
    ("com.mitchellh.ghostty", nil), ("dev.warp.Warp-Stable", nil), ("com.github.wez.wezterm", nil),
    ("net.kovidgoyal.kitty", nil), ("org.alacritty", nil), ("com.microsoft.VSCode", nil),
    ("com.todesktop.230313mzl4w4u92", nil), ("dev.zed.Zed", nil),
]

/// The terminal's name as people know it: "Rex" for the Rex Server app that runs Rex's shells.
public func terminalName(_ processAppName: String) -> String {
    processAppName == "Rex Server" ? "Rex" : processAppName
}

/// The app list with one app turned on or off. Comments and other apps stay as they are.
public func updatedAppList(_ text: String?, app: String, enabled: Bool) -> String {
    var lines = (text ?? defaultAppList).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    lines.removeAll { $0.trimmingCharacters(in: .whitespaces) == app }
    if enabled { lines.insert(app, at: lines.last == "" ? lines.count - 1 : lines.count) }
    return lines.joined(separator: "\n")
}

/// What is at the wrapper's install path (~/.local/bin/op).
public enum WrapperStatus: Equatable {
    case absent, ours, other
}

/// Every version of the wrapper has this line, so the app never replaces or deletes another program's `op`.
public let wrapperMarker = "# op-whoasked wrapper"

public let wrapperURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/op")

public func wrapperStatus(existing text: String?) -> WrapperStatus {
    guard let text else { return .absent }
    return text.contains(wrapperMarker) ? .ours : .other
}

/// "op" and up to two subcommand words. Only plain lowercase words are kept, so values
/// such as `password=...`, item names and secret references never reach the screen.
/// shortcut: a lowercase flag value (`--account my`) can show as a word; parse op's flags if that matters.
public func commandSummary(_ args: [String]) -> String {
    var words = ["op"]
    for arg in args {
        if arg == "--" || words.count == 3 { break }
        if arg.hasPrefix("-") { continue }
        guard arg.allSatisfy({ $0.isLowercase || $0 == "-" }), arg.first?.isLowercase == true else { break }
        words.append(arg)
    }
    return words.joined(separator: " ")
}

/// A Rex tab label the person chose, or nil for the default Rex makes from the window ID ("Window 33ab506a").
public func renamedTabLabel(_ label: String?, windowID: String) -> String? {
    guard let label, !label.isEmpty, label != "Window " + windowID.suffix(8) else { return nil }
    return label
}

/// The Claude Code session's name from its transcript: the last `/rename` (custom-title), else the last title
/// Claude made (ai-title).
public func claudeTitle(fromTranscript transcript: String) -> String? {
    var custom: String?
    var made: String?
    for line in transcript.split(separator: "\n")
    where line.contains("\"custom-title\"") || line.contains("\"ai-title\"") {
        guard let data = line.data(using: .utf8),
            let record = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { continue }
        if record["type"] as? String == "custom-title" { custom = record["customTitle"] as? String ?? custom }
        if record["type"] as? String == "ai-title" { made = record["aiTitle"] as? String ?? made }
    }
    return custom ?? made
}

/// Long text keeps its start and end, which say the most for folders and titles.
public func middleTruncated(_ text: String, to limit: Int) -> String {
    guard text.count > limit else { return text }
    let half = (limit - 1) / 2
    return text.prefix(half) + "…" + text.suffix(limit - 1 - half)
}

private let shells: Set<String> = ["zsh", "-zsh", "bash", "-bash", "sh", "fish", "-fish", "login", "env"]

/// The programs between the app and `op`, outermost first, without shells: "claude → python3".
/// `names` is innermost first, as walking parent processes gives it.
public func callerSummary(_ names: [String]) -> String {
    let programs = names.reversed().filter { !shells.contains($0) }
    return programs.isEmpty ? "shell" : programs.joined(separator: " → ")
}

/// Where the box goes, in screen coordinates with the origin at the top left (as CGWindowList reports).
/// Beside the prompt on the right, or on the left when the right side has no room; without a prompt,
/// centered near the top of the screen.
public func panelFrame(prompt: CGRect?, panel: CGSize, screen: CGRect, gap: CGFloat = 12) -> CGRect {
    guard let prompt else {
        return CGRect(
            x: screen.midX - panel.width / 2, y: screen.minY + screen.height * 0.18, width: panel.width,
            height: panel.height)
    }
    var x = prompt.maxX + gap
    if x + panel.width > screen.maxX { x = prompt.minX - gap - panel.width }
    x = min(max(x, screen.minX), screen.maxX - panel.width)
    let y = min(max(prompt.minY, screen.minY), screen.maxY - panel.height)
    return CGRect(x: x, y: y, width: panel.width, height: panel.height)
}

/// One 1Password request, as the box showed it. The menu bar lists these; it never holds item names or values.
public struct Request: Codable, Equatable, Sendable {
    public var time: Date
    public var session: String?
    public var terminal: String
    public var repo: String?
    public var folder: String
    public var caller: String
    public var command: String

    public init(
        time: Date, session: String?, terminal: String, repo: String?, folder: String, caller: String, command: String
    ) {
        (self.time, self.session, self.terminal, self.repo) = (time, session, terminal, repo)
        (self.folder, self.caller, self.command) = (folder, caller, command)
    }
}

/// The request history: one JSON object per line, oldest first. Each box appends its line; the menu bar trims it.
public let historyURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/op-whoasked/history.jsonl")

public let historyLimit = 20

public func historyLine(_ request: Request) -> String {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = .sortedKeys
    return String(decoding: (try? encoder.encode(request)) ?? Data(), as: UTF8.self) + "\n"
}

/// The newest `limit` requests, newest first. A line that does not parse is skipped.
public func recentRequests(fromHistory text: String, limit: Int) -> [Request] {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return text.split(whereSeparator: \.isNewline).reversed()
        .compactMap { try? decoder.decode(Request.self, from: Data($0.utf8)) }
        .prefix(limit).map { $0 }
}

/// The last `keep` lines, or nil when the history is short enough already.
public func trimmedHistory(_ text: String, keep: Int) -> String? {
    let lines = text.split(whereSeparator: \.isNewline)
    guard lines.count > keep else { return nil }
    return lines.suffix(keep).joined(separator: "\n") + "\n"
}

/// The second line of a request in the menu: when, where and who, skipping what is unknown.
public func requestSubtitle(_ request: Request, time: String) -> String {
    [time, request.terminal, request.repo, request.caller].compactMap { $0 }.joined(separator: " · ")
}
