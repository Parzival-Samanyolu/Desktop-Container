# Containers

A native Mac app for Apple's [`container`](https://github.com/apple/container) tool. Run, inspect and manage Linux containers on your Mac, the way Docker Desktop does, with an interface that follows Apple's own apps.

> **Status:** early development (v0.1). See [PLAN.md](PLAN.md) for the roadmap.

## Features

- **Containers:** list, run, start, stop, restart, kill and delete. The detail page has Overview, live Logs, Terminal, Files and Inspect tabs.
- **Images:** pull with progress, run from an image, delete, and see which containers use each image.
- **Volumes:** create, delete and browse files with a Finder-style browser. You can upload by dragging, download to Downloads, create folders and delete.
- **Networks:** create (including host-only networks) and delete, and see attached containers.
- **Disk usage:** a storage bar like System Settings, with cleanup that lists exactly what will be removed.
- **Terminal:** an interactive shell inside any running container (bash when the image has it, otherwise sh), with full colors and keyboard support.
- **Engine:** start and stop the engine, see versions and paths, and update the CLI.
- **Guided install:** downloads Apple's signed installer, checks the signature, and opens it in Installer.
- **Menu bar:** engine status and running containers with quick actions. The menu bar icon stays after you close the window.
- **Automatic updates:** the app checks this repository's releases at launch and once a day, then downloads, checks the SHA-256 and relaunches in one click. Turn it off in Settings → Updates.
- Containers **keep running when you quit** the app.

## Requirements

- A Mac with Apple silicon
- macOS 26 Tahoe or later
- Apple's `container` tool. The app can install it for you.

## Install

1. Download `Containers.zip` from the latest [release](../../releases), or from the artifacts of the latest [build](../../actions/workflows/build.yml).
2. Unzip it and move **Containers** to Applications.
3. The app isn't notarized by Apple, so macOS blocks it the first time. Open it once, then go to **System Settings → Privacy & Security** and click **Open Anyway**. You can also run:

   ```sh
   xattr -dr com.apple.quarantine /Applications/Containers.app
   ```

From 0.1.2 on, Containers updates itself (**Containers → Check for Updates…**). Versions 0.1.0 and 0.1.1 can't, so replace those by hand once.

## Build from source

Open `Containers.xcodeproj` in Xcode 26 or later and press ⌘R. You don't need a signing team: the project uses ad-hoc signing.

The engine layer is a separate Swift package with no UI, so you can test it on its own:

```sh
swift test --package-path ContainersKit
```

## How it works

```
Containers.app (SwiftUI)
 └─ ContainersKit (Swift package, Foundation only)
     ├─ ContainerCLI      runs the `container` binary and decodes its JSON output
     ├─ ContainerEngine   typed operations: list, run, stop, pull, prune, …
     ├─ FileService       browses files with `container exec` and copies with `container copy`
     ├─ InstallerService  downloads and checks Apple's signed installer
     └─ AppUpdateService  finds, downloads and verifies new versions of this app
```

The app doesn't use any private API. It runs the same commands you would type, such as `container list --all --format json`, so it keeps working as the CLI changes. The models decode leniently: an unexpected field never hides a container.

Files inside a volume are browsed through a small helper container (`alpine`) that mounts the volume at `/data`. If a running container already mounts the volume, the browser uses that container instead.

The terminal runs `container exec --interactive --tty <id> sh` in a pseudo-terminal, using [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) for the terminal emulator.

## License

Apache License 2.0. See [LICENSE](LICENSE).

This project isn't affiliated with Apple. "container" is Apple's open-source project.
