# op-whoasked

When the 1Password CLI (`op`) asks for access, the 1Password prompt names only the terminal app, for example "Allow rex to get CLI access". With several sessions open, you cannot tell which one asked. op-whoasked shows a small box beside the prompt that names the session, repo and program that made the request.

```
1Password request
     Session  deploy-fix
    Terminal  Rex
        Repo  my-service
      Folder  ~/src/my-service
      Caller  claude → python3
     Command  op item get
```

**Session** is the first row, in large type. It names the terminal session that asked:

- In [Rex](https://www.superlogical.com/rex), it is the tab name that the Rex sidebar shows. Claude Code sets it to the `/rename` name; a tab you renamed shows its new name.
- In other terminals, it is the Claude Code session name (`/rename`, or the title Claude gave the session). A plain shell has no session name, so the row is left out.

When the Claude Code name differs from the Rex tab name, a **Claude** row shows it too.

## Install

1. Download `op-whoasked-<version>.zip` from [Releases](https://github.com/ckelsoe/op-whoasked/releases), unzip it and move `op-whoasked.app` to `/Applications`.
2. Open op-whoasked. In its window, select **Install op command**. This puts the wrapper in `~/.local/bin/op`.
3. Make sure `~/.local/bin` comes before Homebrew on `PATH`. The window shows which `op` your shell runs and warns you when it is not the wrapper.

op-whoasked checks for updates once a day: when you use `op`, or by itself while the menu bar icon shows. It asks before it installs one. To quit op-whoasked, press ⌘Q, close its window, or select **Quit** in the menu bar menu. To check now, open op-whoasked and select **Check for Updates**.

To remove op-whoasked, select **Remove op command**, then move the app to the Trash.

## How it works

- The wrapper has the same name as the real `op` and comes first on `PATH`, so every program that runs `op` by name runs the wrapper. It starts the real `op`. If `op` still runs after one second, it starts the box. The box shows only while a 1Password prompt is on screen, and closes about a second after the prompt closes. `op run` keeps running its command after you answer, but the box does not stay for it.
- The box collects the details itself: the parent processes, the current folder and, in Rex, the session and tab names from the `rex` command. It shows only the `op` subcommand (`op item get`), never item names, references or values.
- The box sits beside the 1Password prompt. It never takes focus and ignores the mouse.

## Menu bar

To see requests later, open op-whoasked and turn on **Show recent requests in the menu bar**. op-whoasked then stays open with an icon in the menu bar and starts at login. The menu lists the last 10 requests, newest first: the session and command, then the time, terminal, repo and caller. Point to a request to open a panel with all its details in two columns. The panel has **Copy Details** and **Show in Log Window**, which opens the window below with that request selected. The menu also has **Show All Requests…**, **Clear History**, **Settings…**, **Check for Updates…** and **Quit**.

**Show All Requests…** opens a window with the last 500 requests in a table: time, session, terminal, repo, folder, caller, command, result and wait. Click a column heading to sort by it. Type in the filter field to show only the requests whose session, terminal, repo, folder, caller, command or result contains the text. Select rows and press ⌘C, or Control-click and choose **Copy**, to copy their details. **Clear History…** deletes the list. The settings window has the same **Show All Requests…** button.

**Result** says **Allowed** when `op` ended without an error after its prompt, and **Denied or failed** when it ended with one: `op` gives the same kind of exit for a denied prompt and for a failed command. **Waited** is how long `op` ran, in whole seconds. Requests from before 0.3.0 have no result.

A request joins the list when 1Password shows its prompt, and the wrapper adds its result when `op` exits. The list is in `~/Library/Application Support/op-whoasked/history.jsonl` and holds only what the box shows, plus each result. Turning the option off deletes it. To open the settings window while the menu bar icon shows, select **Settings…** or open op-whoasked again.

## Choose the terminals

The box shows only for the terminals you turn on. Open op-whoasked: under **Show the box for requests from**, it lists the terminals installed on your Mac (Rex, Terminal, iTerm, Ghostty, Warp, WezTerm, kitty, Alacritty, VS Code, Cursor, Zed) with a switch for each. Rex is on by default.

No terminal needs other settings, and you never type an app name:

- **Ran op recently:** when an app that is not turned on runs `op`, op-whoasked shows no box and lists that app here with a switch. It keeps only the app's name.
- **Add App…** opens Applications. Choose the app, and it joins the list with its switch on.

The list is kept in op-whoasked's settings. Versions before 0.2.2 kept it in `~/.config/op-whoasked/apps.txt`; the app moves that list into its settings when it starts, then deletes the file.

## Play a sound

To hear each request, open op-whoasked and choose a sound under **Play a sound when 1Password asks**. It plays each one as you choose it. The default is **None**.

- **Loud** lists iPhone tones that come with macOS. They are the easiest to notice: each is louder than all the Mac sounds. **Old Car Horn** is the loudest. **Alarm**, **Digital** and **Old Phone** are the longest, at 8 to 19 seconds.
- **Mac sounds** lists the short alert sounds, such as **Glass** and **Hero**.

**Volume** sets how loud the sound is. Its highest setting is your Mac's own volume, so turn up the Mac if you need more.

The sound plays once when the 1Password prompt appears, and only for the terminals you turned on. It stops about a second after you answer.

## Limits

- The box shows only for `op` called by name. It does not show for prompts from the 1Password SSH agent, the browser extension or the 1Password SDKs. It also does not show for a program that runs the real `op` by its full path, or one that starts outside a shell (launchd, cron, Finder).
- tmux and screen sessions do not show the box: their shells have no terminal app above them in the process tree.
- Two waiting `op` calls show two boxes, and a box does not say which prompt it belongs to.

## Develop

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test
swift format lint --strict -r Sources Tests Package.swift
swift build -Xswiftc -warnings-as-errors
scripts/bundle.sh          # signed app in build.noindex/
```

`scripts/release.sh` notarizes and publishes a release with its Sparkle feed.

## License

MIT
