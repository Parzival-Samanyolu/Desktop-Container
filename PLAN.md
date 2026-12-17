# Desktop-Container: Plan

A native macOS desktop app for Apple's [`container`](https://github.com/apple/container) CLI. It looks and behaves like a first-party Apple app and works like Docker Desktop.

## Decisions

| Topic | Decision |
|---|---|
| Stack | Native **SwiftUI** (Swift 6, strict concurrency), with AppKit only where SwiftUI falls short |
| Engine access | **Wrap the `container` CLI**: run commands with `Process` and parse `--format json` output |
| v1 scope | Containers, Images, Volumes, Networks, menu bar extra, system status |
| Distribution | GitHub Releases plus **Sparkle 2 auto-update**. **No** Developer ID signing or notarization (ad-hoc signed) |
| Target | Apple silicon, macOS 26 Tahoe (Liquid Glass). macOS 15 is a possible degraded fallback (the `container` networking features are limited there) |

---

## 1. Design language ("as if Apple designed it")

Model it on Apple's own utility apps (Activity Monitor, Xcode Organizer, System Settings), not on Docker's custom chrome.

- **Window:** `NavigationSplitView` with three columns: sidebar, then a list or table, then an inspector (`.inspector()`). Use a unified toolbar with Liquid Glass and a search field in the toolbar (`.searchable`).
- **Sidebar:** Containers, Images, Volumes, Networks, then a separator, then System (Engine, Builder, DNS, Settings). Every item gets an SF Symbol (`shippingbox`, `square.stack.3d.up`, `externaldrive`, `network`, `cpu`) and a count badge.
- **Lists:** SwiftUI `Table` with sortable columns, multi-select, context menus, and the standard keyboard keys (⌫ delete, ⌘R run/restart, Space for Quick Look–style inspect).
- **Status:** colored dots for container state (green running, gray stopped, orange starting). Use `ContentUnavailableView` for empty states, with a primary action ("Pull an image…").
- **Sheets:** "Run Container" and "Pull Image" are native sheets built with `Form` and `.formStyle(.grouped)`, the same look as System Settings.
- **Detail tabs** for a container: Overview · Logs · Terminal · Inspect (JSON) · Stats, using a segmented `Picker` in the inspector or detail column.
- **No custom colors.** Use system materials, accent color, Dynamic Type, and VoiceOver labels on everything. Light and dark mode come free.
- **Menu bar extra** (`MenuBarExtra`, `.window` style): engine status, list of running containers with stop/restart, "Open Desktop-Container", and "Start/Stop Engine".
- **Settings** window (`Settings {}` scene), tabbed: General (launch at login via `SMAppService`, start engine on launch), Engine (CLI path, default CPU and memory), Updates (Sparkle), Advanced.

## 2. Architecture

```
DesktopContainer.app
├── App/              App entry, scenes (WindowGroup, MenuBarExtra, Settings)
├── Features/         One folder per screen: Containers, Images, Volumes, Networks, System
│   └── <Feature>/    View + @Observable ViewModel
├── Core/
│   ├── CLI/          ContainerCLI (actor): runs processes, streams output, decodes JSON
│   ├── Models/       Codable models: Container, Image, Volume, Network, SystemStatus
│   ├── Services/     ContainerService, ImageService, … (typed API over the CLI)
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
- **Dependencies (SPM):** Sparkle, SwiftTerm. Nothing else.

## 3. Feature map (CLI → UI)

> Verify the exact subcommands and flags against the installed `container --help` during M0. The CLI changes between releases.

| Area | CLI | UI |
|---|---|---|
| Engine | `system start / stop / status`, `system logs` | Sidebar → System, menu bar toggle, first-run onboarding |
| Containers | `list --all`, `run`, `create`, `start`, `stop`, `kill`, `delete`, `inspect`, `logs [-f]`, `exec`, `stats` | Table, Run sheet, detail tabs, bulk actions |
| Images | `image list`, `image pull`, `image delete`, `image inspect`, `image prune`, `build` | Table, Pull sheet with progress, "Run…" from an image, Build sheet (pick a Dockerfile/context folder) |
| Volumes | `volume create / list / delete / inspect` | Table, create sheet, "used by" column |
| Networks | `network create / list / delete / inspect` (macOS 26) | Table, create sheet, attached containers |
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
| M1 | Shell | Split view, sidebar, empty states, engine status detection and a "Start Engine" onboarding screen |
| M2 | Containers | Table, start/stop/delete, Run sheet, Logs tab (streaming), Inspect tab |
| M3 | Images | List, pull with progress, delete/prune, "Run from image", Build sheet |
| M4 | Volumes + Networks | CRUD screens and the relationships to containers |
| M5 | Terminal + Stats | SwiftTerm exec tab, CPU and memory charts (Swift Charts) |
| M6 | Menu bar + Settings | MenuBarExtra, launch at login, preferences |
| M7 | Release | Sparkle, CI pipeline, README with install and Gatekeeper steps, v0.1.0 |

## 6. Risks

- **CLI churn:** `container` is pre-1.0, so flags and JSON fields change. Mitigation: lenient decoding, a minimum supported version check, and a single `ContainerCLI` layer that absorbs changes.
- **No push events:** polling costs some CPU. Mitigation: adaptive intervals and pausing when the app is hidden.
- **Unsigned distribution:** users hit the Gatekeeper friction above. Mitigation: clear docs. A Developer ID could be added later without changing the architecture.
- **App Sandbox:** the app must run an external binary and read user folders, so it ships **unsandboxed**. That is fine outside the Mac App Store.

## 7. Open questions

1. App name and icon: keep "Desktop-Container" or rebrand?
2. Install the `container` CLI for the user (download the signed `.pkg` from GitHub), or only detect it and link to it?
3. Support macOS 15 at all, or require macOS 26?
4. Should registry login and a compose-like "stacks" feature come in v1.x or v2?
