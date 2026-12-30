## op-whoasked

A macOS 26 helper that shows who is asking beside each 1Password CLI (`op`) prompt. Swift 6.2 package with no Xcode project: AppKit, SwiftUI for the settings window, Sparkle for updates. User docs are in `README.md`.

## Policy

- Keep plans, tickets and private notes out of this public repo; they go in the parent workspace's `_bmad-output/op-whoasked/`. Only README, LICENSE, AGENTS.md, CLAUDE.md, `release-notes/`, code and its tool settings (`.github/`, `.swift-format`) go here.
- Examples in docs and tests use made-up names: no real session, repo, customer or account names.

## Where things are

- `bin/op` is the wrapper. Every version keeps the line `# op-whoasked wrapper` (`wrapperMarker`): the app uses it to tell its wrapper from another program's `op` and never replaces or deletes that other program.
- `Sources/OpWhoasked/main.swift` is the box. With `--` it reads the process tree, Rex and Claude Code details and shows the box. Any other start goes to `AppMode.swift`: the settings window, the menu bar item when `ShowMenuBar` is on (no window at launch; opening the app again shows it), or `--check-updates` (the wrapper starts it once a day).
- With `ShowMenuBar` on, the box appends one line to `historyURL` when it first finds the prompt, with the wrapper's `OP_WHOASKED_ID`. When `op` exits, the wrapper appends a result line (exit code and seconds) only if the file holds that ID. The menu and the log window (`LogView`) read the file and trim it to `historyLimit` requests. The switch also adds a login item (`SMAppService.mainApp`).
- Each app start replaces an installed wrapper of ours that differs from the bundled one, so an update brings its wrapper. The wrapper skips its daily `open` while the app runs: opening a running app shows its window.
- The settings window lists the terminals in `knownTerminals` (`Sources/Core/Details.swift`) that are installed. The switches write the `AllowedApps` setting (`AppMode.allowedAppNames`), which the box reads. An app not in it is added to `AskedApps` (names only) so the window can offer it. App starts move the old `~/.config/op-whoasked/apps.txt` into `AllowedApps` and delete it.
- Put decision logic in `Sources/Core/` with a Swift Testing test in `Tests/CoreTests/`; the app target cannot be unit tested.

## Running and verifying

- For tests alone, run `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`: `xcode-select` points to the Command Line Tools, and a bare `swift test` fails to build there.
- Before each push, run the checks CI runs, with `DEVELOPER_DIR` set as above: `swift format lint --strict -r Sources Tests Package.swift`, `swift build -Xswiftc -warnings-as-errors` and `swift test`.
- `scripts/bundle.sh` tests, builds and signs the app in `build.noindex/`. Ask before `scripts/bundle.sh --install`: it replaces the app in `/Applications`, which every `op` call on the owner's Mac uses.
- To see the box without a 1Password prompt, run the built binary with `-- item get x` from a Rex pane: it walks the process tree from its own parent.
- Check the settings window in the Atlas helper login.

## Conventions that differ from defaults

- The app target uses MainActor default isolation. Top-level code in `main.swift` is the box; `AppMode.run` never returns, so the box code after it runs only for `--`.
- The box finds the 1Password prompt by window owner `1Password` and a window layer above 0. With no prompt found, the box stays hidden, so check this again if 1Password changes its prompt.
- Sparkle: same setup as Upfront. `release.sh` reads `SPARKLE_ED_PRIVATE_KEY` from the 1Password Environment `code-signing` with the service account token in the login Keychain item `kelsoe-code-signing`, so no prompt opens; never write the key or the token to a file. Sparkle relaunches the app after "Install and Relaunch" and installs a downloaded update when the app quits, so leave by `NSApplication.terminate`, never `exit`, once Sparkle runs.
