<p align="center">
  <img src="Containers/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" alt="Containers app icon">
</p>

<h1 align="center">Containers</h1>

<p align="center">
  A native Mac app for Apple's <a href="https://github.com/apple/container"><code>container</code></a> tool.<br>
  Run and manage Linux containers with clicks instead of commands, the way Docker Desktop does.
</p>

<p align="center">
  <a href="https://github.com/Parzival-Samanyolu/desktop-container/releases/download/v0.1.2/Containers.zip"><strong>Download for Mac</strong></a>
  · <a href="#install">Install</a>
  · <a href="#features">Features</a>
  · <a href="https://github.com/Parzival-Samanyolu/desktop-container/issues">Report a problem</a>
</p>

<p align="center">Free and open source · Apple silicon · macOS 26 or later · 2 MB download</p>

<!-- SCREENSHOTS: add the images to docs/images, then remove this comment line and the closing one below.
<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/02-containers-dark.png">
    <img src="docs/images/01-containers.png" width="800" alt="The container list in Containers">
  </picture>
</p>
-->

## Why Containers?

Apple's `container` runs Linux containers on your Mac, but it only comes with a command line. Containers gives it a window.

- **It's a real Mac app.** Built in SwiftUI, with light and dark mode and a menu bar icon.
- **You don't need the command line to start.** The app downloads Apple's signed installer, checks its signature and opens it for you.
- **It stays out of the way.** Your containers keep running when you quit the app.
- **It works alongside the terminal.** The app runs the same `container` commands you would type, so both always show the same containers.

## Install

1. [Download Containers.zip](https://github.com/Parzival-Samanyolu/desktop-container/releases/download/v0.1.2/Containers.zip) and unzip it.
2. Move **Containers** to your Applications folder and open it.
3. macOS blocks it the first time, because the app isn't notarized by Apple. Go to **System Settings → Privacy & Security** and click **Open Anyway**.

If you don't have Apple's `container` tool yet, the app helps you install it. After that, Containers updates itself.

<details>
<summary>Prefer the terminal for step 3?</summary>

This removes the download flag that makes macOS block the app:

```sh
xattr -dr com.apple.quarantine /Applications/Containers.app
```

</details>

### Run your first container

1. Press **⇧⌘N** to open Run Container.
2. Type `nginx:latest` as the image, then add a port: `8080` → `80`.
3. Click **Run**, then open <http://localhost:8080> in your browser.

### Just want to look around?

Demo mode fills the app with sample containers and doesn't need the `container` tool:

```sh
open -n -a Containers --args -demo
```

## Features

| | |
|---|---|
| **Containers** | Run, start, stop, restart, kill and delete. Set ports, folders, environment variables, CPUs and memory. |
| **Logs** | Follow a container's output live. |
| **Terminal** | Open a shell inside any running container, with colors and full-screen programs such as `vi` and `top`. |
| **Files** | Browse files in containers and volumes like in Finder. Drag files in to upload them. |
| **Images** | Pull with progress, run from an image, and see which containers use it. |
| **Volumes and networks** | Create, delete and inspect them, including host-only networks. |
| **Disk usage** | See what takes up space. Cleanup lists exactly what it will remove first. |
| **Menu bar** | Check the engine and control running containers without opening the window. |

**Not there yet:** Docker Compose, building images from a Dockerfile, and live CPU and memory charts. If you need one of these, [open an issue](https://github.com/Parzival-Samanyolu/desktop-container/issues) so I know what to build next.

## Questions

**Do I need Docker?**
No. Containers uses Apple's `container` tool, and it can run standard images such as `nginx` and `postgres`.

**Does it work on an Intel Mac or on macOS 15?**
No. It needs Apple silicon and macOS 26 Tahoe or later.

**Is it safe to open an app that isn't notarized?**
That's your call, and the full source is here if you want to check it or [build it yourself](#build-from-source). Each release lists the SHA-256 of its download, and the updater checks it before installing.

**How do I turn off automatic updates?**
Go to **Settings → Updates**. Versions 0.1.0 and 0.1.1 can't update themselves, so replace those by hand once.

## Build from source

Open `Containers.xcodeproj` in Xcode 26 or later and press **⌘R**. You don't need a developer account.

To test the engine layer on its own:

```sh
swift test --package-path ContainersKit
```

<details>
<summary>How it works</summary>

```
Containers.app (SwiftUI)
 └─ ContainersKit (Swift package, Foundation only)
     ├─ ContainerCLI      runs the `container` binary and decodes its JSON output
     ├─ ContainerEngine   typed operations: list, run, stop, pull, prune, …
     ├─ FileService       browses files with `container exec` and copies with `container copy`
     ├─ InstallerService  downloads and checks Apple's signed installer
     └─ AppUpdateService  finds, downloads and verifies new versions of this app
```

- The app uses no private API. It runs commands such as `container list --all --format json` and ignores fields it doesn't know, so a new CLI version is less likely to break it.
- Volume files are browsed through a small `alpine` helper container that mounts the volume at `/data`. If a running container already mounts the volume, the app uses that one.
- The terminal runs `container exec --interactive --tty` in a pseudo-terminal, drawn by [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm).

</details>

## Contributing

Bug reports and ideas are welcome in [issues](https://github.com/Parzival-Samanyolu/desktop-container/issues). The app is at an early stage (v0.1), and [PLAN.md](PLAN.md) has the roadmap.

If Containers is useful to you, a star helps other people find it.

## License

[Apache License 2.0](LICENSE). This project isn't affiliated with Apple. `container` is Apple's open-source project.
