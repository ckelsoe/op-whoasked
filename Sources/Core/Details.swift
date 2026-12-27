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

/// The app list file from before 0.2.2. The app moves it into its settings on its first start.
public let appListURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".config/op-whoasked/apps.txt")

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

/// The apps that ran `op` without the box, newest first, so the settings window can offer them by name.
public func recentlyAsked(_ list: [String], adding app: String, limit: Int = 10) -> [String] {
    Array(([app] + list.filter { $0 != app }).prefix(limit))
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
/// Claude made (ai-title). It searches bytes with memmem and parses only the lines that hold a marker: a long
/// session's transcript is tens of MB, and splitting it as a String delayed the box by seconds.
public func claudeTitle(fromTranscript transcript: Data) -> String? {
    func last(_ type: String, _ key: String) -> String? {
        let marker = Array("\"\(type)\"".utf8)
        var found: String?
        transcript.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard let base = bytes.baseAddress else { return }
            var from = 0
            while from < bytes.count, let hit = memmem(base + from, bytes.count - from, marker, marker.count) {
                let at = base.distance(to: UnsafeRawPointer(hit))
                let start = bytes[..<at].lastIndex(of: 0x0A).map { $0 + 1 } ?? 0
                let end = bytes[at...].firstIndex(of: 0x0A) ?? bytes.count
                if let record = (try? JSONSerialization.jsonObject(with: Data(bytes[start..<end]))) as? [String: Any],
                    record["type"] as? String == type, let title = record[key] as? String
                {
                    found = title
                }
                from = end
            }
        }
        return found
    }
    return last("custom-title", "customTitle") ?? last("ai-title", "aiTitle")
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
    /// The wrapper's ID for the request, so its result line can find it. Lines from before 0.3.0 have none.
    public var id: String?
    /// From the wrapper's result line: op's exit code and how long op ran, in whole seconds.
    public var exitCode: Int32?
    public var seconds: Int?

    public init(
        time: Date, session: String?, terminal: String, repo: String?, folder: String, caller: String, command: String,
        id: String? = nil, exitCode: Int32? = nil, seconds: Int? = nil
    ) {
        (self.time, self.session, self.terminal, self.repo) = (time, session, terminal, repo)
        (self.folder, self.caller, self.command) = (folder, caller, command)
        (self.id, self.exitCode, self.seconds) = (id, exitCode, seconds)
    }
}

/// The line the wrapper adds once op exits, for a request the box listed: `{"exit":0,"id":"…","seconds":4}`.
private struct RequestResult: Decodable {
    var exit: Int32
    var id: String
    var seconds: Int
}

/// The request history: one JSON object per line, oldest first. Each box appends its request line, the wrapper
/// appends the request's result line, and the menu bar trims the file.
public let historyURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/op-whoasked/history.jsonl")

/// The requests the history keeps, and the requests the menu lists.
public let historyLimit = 500
public let menuLimit = 10

public func historyLine(_ request: Request) -> String {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = .sortedKeys
    return String(decoding: (try? encoder.encode(request)) ?? Data(), as: UTF8.self) + "\n"
}

/// The newest `limit` requests, newest first, each with its result when the history has one.
/// A line that does not parse is skipped.
public func recentRequests(fromHistory text: String, limit: Int) -> [Request] {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    var requests: [Request] = []
    var results: [String: RequestResult] = [:]
    for line in text.split(whereSeparator: \.isNewline) {
        let data = Data(line.utf8)
        if let request = try? decoder.decode(Request.self, from: data) {
            requests.append(request)
        } else if let result = try? decoder.decode(RequestResult.self, from: data) {
            results[result.id] = result
        }
    }
    return requests.reversed().prefix(limit).map { request in
        guard let id = request.id, let result = results[id] else { return request }
        var request = request
        (request.exitCode, request.seconds) = (result.exit, result.seconds)
        return request
    }
}

/// The history from its `keep`th newest request on, or nil when it holds no more requests than that. The result
/// lines after a kept request stay with it. Only a request line has a `"time":` key; inside a value a quote is escaped.
public func trimmedHistory(_ text: String, keep: Int) -> String? {
    let lines = text.split(whereSeparator: \.isNewline)
    let requestLines = lines.indices.filter { lines[$0].contains("\"time\":") }
    guard keep > 0, requestLines.count > keep else { return nil }
    return lines[requestLines[requestLines.count - keep]...].joined(separator: "\n") + "\n"
}

/// The Result column: op's exit code after the prompt. Nil when the wrapper wrote no result (before 0.3.0, or op
/// was stopped).
public func resultText(exitCode: Int32?) -> String? {
    exitCode.map { $0 == 0 ? "Allowed" : "Denied or failed" }
}

/// Every known detail of a request as (label, value): the time, the box's details, then the result and wait. The
/// menu's details panel lists these rows.
public func requestDetailRows(_ request: Request, time: String) -> [(label: String, value: String)] {
    let details: [(String, String?)] = [
        ("Time", time), ("Session", request.session), ("Terminal", request.terminal), ("Repo", request.repo),
        ("Folder", request.folder), ("Caller", request.caller), ("Command", request.command),
        ("Result", resultText(exitCode: request.exitCode)), ("Waited", request.seconds.map { "\($0) s" }),
    ]
    return details.compactMap { label, value in value.map { (label, $0) } }
}

/// Whether two reads of the history hold the same request. The ID still matches after op's result arrives; lines
/// from before 0.3.0 have no ID, and match on every detail.
public func isSameRequest(_ a: Request, _ b: Request) -> Bool {
    a.id != nil || b.id != nil ? a.id == b.id : a == b
}

/// Every known detail of a request, one "Label: value" per line, for Copy.
public func requestDetails(_ request: Request, time: String) -> String {
    requestDetailRows(request, time: time).map { "\($0.label): \($0.value)" }.joined(separator: "\n")
}

/// True when the filter is empty, or the session, terminal, repo, folder, caller, command or result contains it
/// (case and accents ignored). Time and wait are not searched.
public func requestMatches(_ request: Request, filter: String) -> Bool {
    let filter = filter.trimmingCharacters(in: .whitespaces)
    guard !filter.isEmpty else { return true }
    let values = [
        request.session, request.terminal, request.repo, request.folder, request.caller, request.command,
        resultText(exitCode: request.exitCode),
    ]
    return values.contains { $0?.range(of: filter, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
}

/// The second line of a request in the menu: when, where and who, skipping what is unknown.
public func requestSubtitle(_ request: Request, time: String) -> String {
    [time, request.terminal, request.repo, request.caller].compactMap { $0 }.joined(separator: " · ")
}
