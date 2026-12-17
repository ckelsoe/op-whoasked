# op-whoasked

When the 1Password CLI (`op`) asks for access, the 1Password prompt names only the terminal app, for example "Allow rex to get CLI access". With several sessions open, you cannot tell which one asked. op-whoasked shows a small box beside the prompt that names the session, repo and program that made the request.

```
1Password request from the Rex tab
deploy-fix
 Rex session  work
        Repo  my-service
      Folder  ~/src/my-service
      Caller  claude → python3
     Command  op item get
```

In [Rex](https://www.superlogical.com/rex), the heading is the name of the tab that asked, as the Rex sidebar lists it, so you can tell apart several agents in one session. A tab you renamed shows its new name. The Rex session is the first row. For Claude Code, the box also shows the session name from `/rename` when it differs from the tab name.

## Install

1. Download `op-whoasked-<version>.zip` from [Releases](https://github.com/ckelsoe/op-whoasked/releases), unzip it and move `op-whoasked.app` to `/Applications`.
2. Open op-whoasked. In its window, select **Install op command**. This puts the wrapper in `~/.local/bin/op`.
3. Make sure `~/.local/bin` comes before Homebrew on `PATH`. The window shows which `op` your shell runs and warns you when it is not the wrapper.

op-whoasked checks for updates once a day, when you use `op`. It asks before it installs one. To check now, open op-whoasked and select **Check for Updates**.

To remove op-whoasked, select **Remove op command**, then move the app to the Trash.

## How it works

- The wrapper has the same name as the real `op` and comes first on `PATH`, so every program that runs `op` by name runs the wrapper. It starts the real `op`. If `op` still runs after one second, it starts the box. When `op` exits, it stops the box.
- The box collects the details itself: the parent processes, the current folder and, in Rex, the session and tab names from the `rex` command. It shows only the `op` subcommand (`op item get`), never item names, references or values.
- The box sits beside the 1Password prompt. It never takes focus and ignores the mouse.

## Choose the apps

The box shows only for the terminal apps in `~/.config/op-whoasked/apps.txt`, one per line. Select **Edit List** in the op-whoasked window to open it. The name is the terminal's app bundle name, which the box title shows outside Rex. The default is `Rex Server`.

## Limits

- The box shows only for `op` called by name. It does not show for prompts from the 1Password SSH agent, the browser extension or the 1Password SDKs. It also does not show for a program that runs the real `op` by its full path, or one that starts outside a shell (launchd, cron, Finder).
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
