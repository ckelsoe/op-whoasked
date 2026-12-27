import CoreGraphics
import Foundation
import Testing

@testable import Core

@Test func appNameTakesOutermostBundle() {
    #expect(
        appName(
            fromExecutablePath:
                "/Users/c/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
        ) == "Rex Server")
    #expect(
        appName(fromExecutablePath: "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper.app/x")
            == "Visual Studio Code")
    #expect(appName(fromExecutablePath: "/bin/zsh") == nil)
}

@Test func allowedAppsSkipsBlanksAndComments() {
    #expect(allowedApps(fromList: "# terminals\nRex Server\n\n  iTerm2  \n") == ["Rex Server", "iTerm2"])
}

@Test func commandSummaryHidesValues() {
    #expect(commandSummary(["item", "get", "Bank login", "--vault", "Private"]) == "op item get")
    #expect(commandSummary(["read", "op://Private/Bank/password"]) == "op read")
    #expect(commandSummary(["item", "create", "password=hunter2"]) == "op item create")
    #expect(commandSummary(["run", "--", "env"]) == "op run")
    #expect(commandSummary(["--account", "my", "vault", "list"]) == "op my vault")
    #expect(commandSummary(["Secret"]) == "op")
}

@Test func renamedTabLabelSkipsRexDefault() {
    let id = "window:01a280bc-8923-7b56-81ca-c8c533ab506a"
    #expect(renamedTabLabel("Window 33ab506a", windowID: id) == nil)
    #expect(renamedTabLabel("deploy-fix", windowID: id) == "deploy-fix")
    #expect(renamedTabLabel(nil, windowID: id) == nil)
}

@Test func claudeTitlePrefersLastRename() {
    let transcript = """
        {"type":"ai-title","aiTitle":"Fix the login bug"}
        {"type":"user","message":"mentions \\"custom-title\\" in text"}
        {"type":"custom-title","customTitle":"deploy-fix"}
        {"type":"ai-title","aiTitle":"Later title"}
        """
    #expect(claudeTitle(fromTranscript: Data(transcript.utf8)) == "deploy-fix")
    #expect(claudeTitle(fromTranscript: Data(#"{"type":"ai-title","aiTitle":"Made"}"#.utf8)) == "Made")
    #expect(claudeTitle(fromTranscript: Data()) == nil)
}

@Test func wrapperStatusNeverClaimsAnotherOp() {
    #expect(wrapperStatus(existing: nil) == .absent)
    #expect(wrapperStatus(existing: "#!/bin/zsh -f\n# op-whoasked wrapper: runs the real op.\n") == .ours)
    #expect(wrapperStatus(existing: "\u{7F}ELF binary of some other op") == .other)
}

@Test func recentlyAskedPutsNewestFirstOnce() {
    #expect(recentlyAsked([], adding: "Tabby") == ["Tabby"])
    #expect(recentlyAsked(["Tabby", "Hyper"], adding: "Hyper") == ["Hyper", "Tabby"])
    #expect(recentlyAsked(["a", "b"], adding: "c", limit: 2) == ["c", "a"])
}

@Test func terminalNameShowsRexForItsServer() {
    #expect(terminalName("Rex Server") == "Rex")
    #expect(terminalName("iTerm") == "iTerm")
}

@Test func middleTruncatedKeepsEnds() {
    #expect(middleTruncated("short", to: 60) == "short")
    #expect(middleTruncated("abcdefghij", to: 5) == "ab…ij")
}

@Test func callerSummaryDropsShells() {
    #expect(callerSummary(["zsh", "python3", "zsh", "claude", "-zsh", "login"]) == "claude → python3")
    #expect(callerSummary(["-zsh", "login"]) == "shell")
}

@Test func panelSitsBesidePromptOrNearTop() {
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let panel = CGSize(width: 200, height: 100)
    let right = panelFrame(prompt: CGRect(x: 300, y: 200, width: 300, height: 200), panel: panel, screen: screen)
    #expect(right.origin == CGPoint(x: 612, y: 200))
    let left = panelFrame(prompt: CGRect(x: 650, y: 200, width: 300, height: 200), panel: panel, screen: screen)
    #expect(left.origin == CGPoint(x: 438, y: 200))
    let none = panelFrame(prompt: nil, panel: panel, screen: screen)
    #expect(none.origin == CGPoint(x: 400, y: 144))
}

@Test func historyKeepsNewestFirstAndSkipsBadLines() {
    let old = Request(
        time: Date(timeIntervalSince1970: 0), session: "deploy-fix", terminal: "Rex", repo: "my-service",
        folder: "~/src/my-service", caller: "claude", command: "op item get")
    var new = old
    new.time = Date(timeIntervalSince1970: 60)
    new.session = nil
    let text = historyLine(old) + "not json\n" + historyLine(new)
    #expect(recentRequests(fromHistory: text, limit: 10) == [new, old])
    #expect(recentRequests(fromHistory: text, limit: 1) == [new])
    #expect(requestSubtitle(old, time: "9:41") == "9:41 · Rex · my-service · claude")
}

/// A made-up request at `minute` minutes past the epoch, with the wrapper's ID.
private func request(_ minute: Double, id: String? = nil) -> Request {
    Request(
        time: Date(timeIntervalSince1970: minute * 60), session: "deploy-fix", terminal: "Rex", repo: "my-service",
        folder: "~/src/my-service", caller: "claude", command: "op item get", id: id)
}

@Test func trimmedHistoryKeepsTheNewestRequestsAndTheirResults() {
    let a = historyLine(request(1, id: "1.1"))
    let b = historyLine(request(2, id: "2.2"))
    let c = historyLine(request(3, id: "3.3"))
    let resultA = #"{"exit":0,"id":"1.1","seconds":3}"# + "\n"
    let resultB = #"{"exit":1,"id":"2.2","seconds":8}"# + "\n"
    let text = "not json\n" + a + resultA + b + resultB + c
    #expect(trimmedHistory(text, keep: 3) == nil)
    #expect(trimmedHistory(text, keep: 2) == b + resultB + c)
    #expect(trimmedHistory(text, keep: 0) == nil)
    // A value that holds the key text stays one request: the encoder escapes its quotes.
    var odd = request(4, id: "4.4")
    odd.session = #"x","time":"y"#
    #expect(historyLine(odd).contains(#"x\",\"time\":\"y"#))
    #expect(trimmedHistory(text + historyLine(odd), keep: 4) == nil)
    #expect(trimmedHistory(text + historyLine(odd), keep: 3) == b + resultB + c + historyLine(odd))
}

@Test func resultLinesJoinTheirRequests() {
    let text =
        historyLine(request(1, id: "1.1")) + historyLine(request(2, id: "2.2")) + #"{"exit":1,"id":"2.2","seconds":8}"#
        + "\n" + #"{"exit":0,"id":"1.1","seconds":3}"# + "\n" + historyLine(request(3))
        + #"{"exit":0,"id":"9.9","seconds":1}"#
    let requests = recentRequests(fromHistory: text, limit: 10)
    #expect(requests.map(\.time.timeIntervalSince1970) == [180, 120, 60])
    #expect(requests.map(\.exitCode) == [nil, 1, 0])  // the line from before 0.3.0 has no ID and no result
    #expect(requests.map(\.seconds) == [nil, 8, 3])
    #expect(recentRequests(fromHistory: text, limit: 1).count == 1)
}

@Test func oldHistoryLinesStillParse() {
    // A 0.2.x line: no id key.
    let line =
        #"{"caller":"claude","command":"op item get","folder":"~\/src\/my-service","repo":"my-service","#
        + #""session":"deploy-fix","terminal":"Rex","time":"2026-12-17T15:00:00Z"}"#
    let requests = recentRequests(fromHistory: line, limit: 10)
    #expect(requests.count == 1 && requests.first?.id == nil && requests.first?.folder == "~/src/my-service")
}

@Test func resultTextAndDetails() {
    #expect(resultText(exitCode: 0) == "Allowed")
    #expect(resultText(exitCode: 1) == "Denied or failed")
    #expect(resultText(exitCode: nil) == nil)
    var done = request(1)
    (done.exitCode, done.seconds, done.repo) = (0, 4, nil)
    // Known details only: no Repo row.
    #expect(
        requestDetailRows(done, time: "9:41").map(\.label)
            == ["Time", "Session", "Terminal", "Folder", "Caller", "Command", "Result", "Waited"])
    #expect(requestDetailRows(request(1), time: "9:41").last?.label == "Command")  // no result yet
    #expect(
        requestDetails(done, time: "9:41")
            == "Time: 9:41\nSession: deploy-fix\nTerminal: Rex\nFolder: ~/src/my-service\nCaller: claude\n"
            + "Command: op item get\nResult: Allowed\nWaited: 4 s")
}

@Test func sameRequestMatchesOnID() {
    var pending = request(1)
    pending.id = "4242.1797699000"
    var done = pending
    (done.exitCode, done.seconds) = (0, 4)
    var other = pending
    other.id = "4243.1797699000"
    #expect(isSameRequest(pending, done))  // the result arrived after the menu read it
    #expect(!isSameRequest(pending, other))
    #expect(isSameRequest(request(1), request(1)))  // lines from before 0.3.0: no ID
    #expect(!isSameRequest(request(1), request(2)))
}

@Test func filterMatchesAnyDetail() {
    var denied = request(1)
    denied.exitCode = 1
    #expect(requestMatches(denied, filter: ""))
    #expect(requestMatches(denied, filter: "  "))
    #expect(requestMatches(denied, filter: "MY-SERV"))
    #expect(requestMatches(denied, filter: "src/my"))
    #expect(requestMatches(denied, filter: "denied"))
    #expect(!requestMatches(denied, filter: "allowed"))
    #expect(!requestMatches(denied, filter: "billing"))
}
