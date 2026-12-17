# Containers: Plan

**Containers** is a native macOS desktop app for Apple's [`container`](https://github.com/apple/container) CLI. It looks and behaves like a first-party Apple app and works like Docker Desktop.

## Decisions

| Topic | Decision |
|---|---|
| Stack | Native **SwiftUI** (Swift 6, strict concurrency), with AppKit only where SwiftUI falls short |
| Engine access | **Wrap the `container` CLI**: run commands with `Process` and parse `--format json` output |
| App name | **Containers** (bundle id e.g. `io.github.parzival-samanyolu.containers`) |
| v1 scope | Containers, Images, Volumes, Networks, **volume file browser**, **disk usage + cleanup**, menu bar extra, system status |
| CLI missing | **Guided install** of Apple's signed `.pkg` during onboarding |
| App presence | **Dock app + menu bar icon**. The menu bar icon stays after the window closes |
| On quit | **Containers keep running**. Quitting only closes the UI, and the engine keeps running |
| Languages | English only, with all strings in a String Catalog (`Localizable.xcstrings`) so translations can be added later |
| Distribution | GitHub Releases plus **Sparkle 2 auto-update**. **No** Developer ID signing or notarization (ad-hoc signed) |
| Target | Apple silicon, **macOS 26 Tahoe and later** (deployment target 26.0). Main test machine runs macOS 27. No macOS 15 support |

---

## 1. Design language ("as if Apple designed it")

Model it on Apple's own utility apps (Activity Monitor, Xcode Organizer, System Settings), not on Docker's custom chrome.

- **Window:** `NavigationSplitView` with three columns: sidebar, then a list or table, then an inspector (`.inspector()`). Use a unified toolbar with Liquid Glass and a search field in the toolbar (`.searchable`).
- **Sidebar:** Containers, Images, Volumes, Networks, then a separator, then Disk Usage and System (Engine, Builder, DNS). Every item gets an SF Symbol (`shippingbox`, `square.stack.3d.up`, `externaldrive`, `network`, `chart.pie`, `cpu`) and a count badge.
- **Lists:** SwiftUI `Table` with sortable columns, multi-select, context menus, and the standard keyboard keys (⌫ delete, ⌘R run/restart, Space for Quick Look–style inspect).
- **Status:** colored dots for container state (green running, gray stopped, orange starting). Use `ContentUnavailableView` for empty states, with a primary action ("Pull an image…").
- **Sheets:** "Run Container" and "Pull Image" are native sheets built with `Form` and `.formStyle(.grouped)`, the same look as System Settings.
- **Detail tabs** for a container: Overview · Logs · Terminal · Files · Inspect (JSON) · Stats. Volume detail tabs: Overview · Files · Used By. Both use a segmented `Picker` in the detail column.
- **Files browser:** looks like a Finder window inside the app: list view with Name, Size, Modified and Permissions columns, path bar at the bottom, and back/forward buttons. Drag in from Finder to upload, drag out (or click Download…) to save, Space for Quick Look, ⌫ to delete with a confirmation.
- **Disk Usage:** a Storage screen like the one in System Settings: a segmented bar (Images, Containers, Volumes, Build cache), a size for each category, and "Clean Up…" buttons that open a confirmation sheet listing exactly what will be removed and how much space it frees.
- **Onboarding:** a welcome window with 3 steps: install the CLI, start the engine (install the Linux kernel on first run), and try it with `hello-world`-style sample.
- **No custom colors.** Use system materials, accent color, Dynamic Type, and VoiceOver labels on everything. Light and dark mode come free.
- **Menu bar extra** (`MenuBarExtra`, `.window` style): engine status, list of running containers with stop/restart, "Open Desktop-Container", and "Start/Stop Engine".
- **Settings** window (`Settings {}` scene), tabbed: General (launch at login via `SMAppService`, start engine on launch, show menu bar icon), Engine (CLI path and version, default CPU and memory, "Stop Engine" button), Updates (Sparkle), Advanced.
- **App lifecycle:** closing the last window leaves the app running in the menu bar (`applicationShouldTerminateAfterLastWindowClosed = false`). ⌘Q quits the UI only. Containers and `container-apiserver` keep running, and the next launch picks up the current state.

## 2. Architecture

```
DesktopContainer.app
├── App/              App entry, scenes (WindowGroup, MenuBarExtra, Settings)
├── Features/         One folder per screen: Onboarding, Containers, Images, Volumes, Networks, Files, DiskUsage, System
│   └── <Feature>/    View + @Observable ViewModel
├── Core/
│   ├── CLI/          ContainerCLI (actor): runs processes, streams output, decodes JSON
│   ├── Models/       Codable models: Container, Image, Volume, Network, SystemStatus
│   ├── Services/     ContainerService, ImageService, FileService, DiskUsageService, InstallerService, …
│   └── Store/        AppStore (@Observable): polling and refresh, shared state
└── Support/          Sparkle, logging, formatters
```

- **`ContainerCLI` actor**
  - Finds the binary (`/usr/local/bin/container`, or a user-configured path).
  - `run(args) async throws -> Data` for one-off commands.
  - `stream(args) -> AsyncThrowingStream<String>` for `logs --follow` and pull/build progress.
  - Maps exit codes and stderr to typed `CLIError` values that the UI shows in alerts.
- **Refresh model:** the CLI has no event stream, so `AppStore` polls `container list --all --format json` and friends. It polls every 2 s while the window is visible, every 10 s when only the menu bar is open, and also refreshes right after every action.
- **Version tolerance:** decode JSON with lenient models (optional fields) and record the `container --version` in diagnostics, because the CLI is still pre-1.0 and its JSON shape changes.
- **Terminal:** use [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (`LocalProcessTerminalView`) to run `container exec -it <id> sh`. It gets a PTY for free.
- **FileService (volumes and containers):**
  - Running container: list with `container exec <id> ls -la --full-time <path>` and parse the result. Transfer with `tar` streamed over `exec` stdin/stdout, or with `container cp` if the installed CLI version has it.
  - Volume: start a short-lived helper container (`container run --rm -v <vol>:/data <tiny image> …`) and use the same `ls` and `tar` commands. The helper image (e.g. `alpine`) is pulled on first use, with a notice in the UI.
  - Large transfers show a progress bar and can be cancelled.
- **DiskUsageService:** use `container system df` if the installed CLI has it. Otherwise add up image sizes from `image list`, container sizes from `inspect`, and volume sizes from `du -sb /data` in the helper container. Cleanup calls the `prune` commands for each category, or deletes items one by one.
- **InstallerService:**
  1. Find the latest `apple/container` release through the GitHub releases API and download the signed `.pkg`.
  2. Check the signature with `pkgutil --check-signature` and make sure it is Apple's.
  3. Open the package in Installer, which asks for the admin password. The app never runs `sudo` itself.
  4. Poll until the `container` binary appears, then run `container system start` (with the kernel-install flag, so it doesn't prompt).
  5. The same service powers "Update CLI…" when a newer release exists.
- **Dependencies (SPM):** Sparkle, SwiftTerm. Nothing else.

## 3. Feature map (CLI → UI)

> Verify the exact subcommands and flags against the installed `container --help` during M0. The CLI changes between releases.

| Area | CLI | UI |
|---|---|---|
| Engine | `system start / stop / status`, `system logs` | Sidebar → System, menu bar toggle, first-run onboarding |
| Containers | `list --all`, `run`, `create`, `start`, `stop`, `kill`, `delete`, `inspect`, `logs [-f]`, `exec`, `stats` | Table, Run sheet, detail tabs, bulk actions |
| Images | `image list`, `image pull`, `image delete`, `image inspect`, `image prune`, `build` | Table, Pull sheet with progress, "Run…" from an image, Build sheet (pick a Dockerfile/context folder) |
| Volumes | `volume create / list / delete / inspect` | Table, create sheet, "used by" column, Files tab |
| Files | `exec … ls`/`tar`, helper `run --rm -v`, `cp` (if available) | Finder-style browser for volumes and running containers |
| Disk usage | `system df` (if available), `image prune`, `container prune`, `volume prune` | Storage bar, per-category Clean Up |
| Networks | `network create / list / delete / inspect` | Table, create sheet, attached containers |
| Builder | `builder start / stop / status` | System → Builder card |
| DNS | `system dns create / list / delete` | System → DNS (local domain for containers) |
| Registries | `registry login / logout` | Settings → Accounts (stretch goal in v1) |

**Run Container sheet fields:** image (autocomplete from local images), name, command, ports (`-p`), env vars (key/value table), volumes and mounts (folder picker), CPUs and memory, network, detach or auto-remove.

## 4. Auto-update without code signing

- **Sparkle 2** works without an Apple Developer ID. Updates are verified with Sparkle's own **EdDSA** key (`generate_keys`), not Apple's signing.
- The app is **ad-hoc signed** (`codesign --force --deep -s -`), which Apple silicon requires before it will run anything.
- The appcast (`appcast.xml`) is hosted on GitHub Pages or committed to the repo and served raw. Release zips are attached to GitHub Releases.
- **First launch caveat:** Gatekeeper blocks unnotarized downloads. Users must go to System Settings → Privacy & Security → "Open Anyway", or run `xattr -dr com.apple.quarantine /Applications/DesktopContainer.app`. Document this in the README. Later Sparkle updates install without repeating it.
- **CI (GitHub Actions, `macos-26` runner):**
  1. Build: `xcodebuild -scheme DesktopContainer -configuration Release`.
  2. Ad-hoc sign the build, then zip it with `ditto -c -k --keepParent`.
  3. Sign the zip with Sparkle's `sign_update`. The EdDSA private key is stored as a repo secret.
  4. Update `appcast.xml` and publish a GitHub Release on tag `v*`.

## 5. Milestones

| # | Milestone | Deliverable |
|---|---|---|
| M0 | Spike | Xcode project, `ContainerCLI` actor, decode `list`/`image list` JSON from the real CLI, record the CLI version |
| M1 | Shell + onboarding | Split view, sidebar, empty states, engine status, guided CLI install and engine start |
| M2 | Containers | Table, start/stop/delete, Run sheet, Logs tab (streaming), Inspect tab |
| M3 | Images | List, pull with progress, delete/prune, "Run from image", Build sheet |
| M4 | Volumes + Networks | CRUD screens and the relationships to containers |
| M4.5 | Files + Disk Usage | Finder-style browser (volumes and running containers), Storage screen with cleanup |
| M5 | Terminal + Stats | SwiftTerm exec tab, CPU and memory charts (Swift Charts) |
| M6 | Menu bar + Settings | MenuBarExtra, launch at login, preferences |
| M7 | Release | Sparkle, CI pipeline, README with install and Gatekeeper steps, v0.1.0 |

## 6. Risks

- **CLI churn:** `container` is pre-1.0, so flags and JSON fields change. Mitigation: lenient decoding, a minimum supported version check, and a single `ContainerCLI` layer that absorbs changes.
- **No push events:** polling costs some CPU. Mitigation: adaptive intervals and pausing when the app is hidden.
- **Unsigned distribution:** users hit the Gatekeeper friction above. Mitigation: clear docs. A Developer ID could be added later without changing the architecture.
- **App Sandbox:** the app must run an external binary and read user folders, so it ships **unsandboxed**. That is fine outside the Mac App Store.
- **File browser edge cases:** containers without `ls`/`tar` (distroless or scratch images) can't be browsed through `exec`. Mitigation: show a clear message, and use `container cp` where the CLI supports it.
- **macOS 27 changes:** new SwiftUI and Liquid Glass behavior may differ from 26. Mitigation: build with the latest Xcode and test on both 26 and 27.
- **Name clash:** "Containers" is a generic word (and `~/Library/Containers` exists). That's fine for a GitHub app, but search results will be noisy.

## 7. Open questions

1. App icon: should I design an SF Symbols–style placeholder, or will you provide one?
2. GitHub releases: publish from this repo (`parzival-samanyolu/desktop-container`), or rename the repo to match the app?
3. Do you want a license (MIT or Apache-2.0)?
