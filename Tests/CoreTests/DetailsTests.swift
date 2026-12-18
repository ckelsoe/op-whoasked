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
    #expect(claudeTitle(fromTranscript: transcript) == "deploy-fix")
    #expect(claudeTitle(fromTranscript: #"{"type":"ai-title","aiTitle":"Made"}"#) == "Made")
    #expect(claudeTitle(fromTranscript: "") == nil)
}

@Test func wrapperStatusNeverClaimsAnotherOp() {
    #expect(wrapperStatus(existing: nil) == .absent)
    #expect(wrapperStatus(existing: "#!/bin/zsh -f\n# op-whoasked wrapper: runs the real op.\n") == .ours)
    #expect(wrapperStatus(existing: "\u{7F}ELF binary of some other op") == .other)
}

@Test func defaultAppListParsesToDefaults() {
    #expect(allowedApps(fromList: defaultAppList) == defaultAllowedApps)
}

@Test func updatedAppListTurnsOneAppOnOrOff() {
    let on = updatedAppList(nil, app: "Terminal", enabled: true)
    #expect(allowedApps(fromList: on) == ["Rex Server", "Terminal"])
    #expect(on.hasPrefix("# Apps that show"))
    #expect(on.hasSuffix("Terminal\n"))
    let off = updatedAppList(on, app: "Rex Server", enabled: false)
    #expect(allowedApps(fromList: off) == ["Terminal"])
    #expect(allowedApps(fromList: updatedAppList(off, app: "Terminal", enabled: true)) == ["Terminal"])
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

@Test func trimmedHistoryKeepsLastLines() {
    #expect(trimmedHistory("a\nb\nc\n", keep: 3) == nil)
    #expect(trimmedHistory("a\nb\nc\n", keep: 2) == "b\nc\n")
}
