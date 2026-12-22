<p align="center"><img src="docs/icon.png" width="160" alt="WatchThreader icon: a green and purple radar screen in a camouflage frame"></p>

<h1 align="center">WatchThreader</h1>

<p align="center">Measure what one Mac app really uses, for as long as you want, and keep the results.</p>

<p align="center">macOS 15 or later · Apple silicon · GPL-3.0</p>

<p align="center">
  <img src="docs/recorder.png" width="250" alt="The main window while it records Chess: power, memory, CPU, GPU, network and temperature">
  <img src="docs/history.png" width="560" alt="A finished recording of Chess, with averages, peaks and charts">
</p>

Activity Monitor shows every process at this moment. WatchThreader follows one app, adds up all its processes, and tells you what it used from start to stop: average, peak and total.

- **Any app, open or not.** If it is closed, WatchThreader opens it and measures its launch too.
- **The whole app.** Helpers, browser tabs and command-line tools count, even those that last a few milliseconds.
- **Results that stay.** Every recording is saved with its charts, and can be exported as CSV.
- **Light.** With its window closed it uses about 0.1% of the CPU, or less if you turn modules off.
- **Private.** No account and no administrator password, and your recordings never leave your Mac. The only thing it connects to is GitHub, to look for updates, and you can turn that off.

## Install

You need a Mac with Apple silicon and macOS 15 or later. With Homebrew:

```sh
brew install --cask 111wad/tap/watchthreader
```

Or open the DMG from the [latest release](https://github.com/111wad/WatchThreader/releases/latest) and drag WatchThreader to Applications.

The app is not notarized by Apple, so macOS blocks it the first time. Open it once, then go to System Settings > Privacy & Security and choose **Open Anyway**.

## Use it

1. Choose an app and press **Start Recording** (or **Open and Record** if it is closed).
2. Use the app as you normally would. You can close the WatchThreader window meanwhile.
3. Press **Stop**. The recording opens in **History** (⌘Y).

## Settings

Open them with the gear button or ⌘, (comma).

<p align="center"><img src="docs/settings.png" width="490" alt="The settings window: where to keep WatchThreader, appearance, icon and updates"></p>

- **Keep WatchThreader in** the Dock or the menu bar. It waits there while its windows are closed. From the menu bar item you can start and stop a recording and open every window.
- **Appearance**: dark, light, or automatic to follow the Mac.
- **Icon**: camo, digital camo, arctic or digital arctic. It also changes in Finder and in the Dock.
- **Check for updates**: **Yes** checks every time WatchThreader opens, or choose weekly, monthly or no. When there is a new version, a button in the main window installs it and opens WatchThreader again. Nothing is downloaded before you press it.
- **Modules** turns each group of figures on or off: power, memory, CPU, GPU, network and temperature. What is off is not recorded, which also makes WatchThreader lighter.

## What it measures

| Metric | Source | Notes |
|---|---|---|
| Power (W) and energy (Wh) | CPU: the kernel's energy counter for the app. GPU: energy of the whole GPU, split by each app's share of GPU time | Display, memory, Neural Engine and Wi-Fi power are not included |
| CPU (%) | The kernel's CPU time for the app | 100% is every core of the Mac. Activity Monitor uses 100% for one core, so divide its figure by the number of cores to compare |
| GPU (%) | Time per app in the graphics driver | 100% is the whole GPU |
| Memory (MB/GB and % of the Mac) | Physical footprint | Same figure as "Memory" in Activity Monitor |
| Network (download and upload) | Bytes per connection, from the system's network statistics | Traffic inside the Mac (localhost) is not included |
| Temperature (°C) | CPU and GPU: average of the sensors in each. Battery: its hottest sensor | Belongs to the whole Mac, not to one app. The hottest spot of the chip can be over 20 °C hotter. A Mac without a battery shows only the chip |

Disk reads and writes, idle wake-ups and the number of processes are always saved in the CSV too.

An app is more than one process. WatchThreader adds up the app and everything it starts: helpers, browser tabs and command-line tools, including those that end before anyone could list them. So measuring a code editor includes what runs in its terminal.

## How accurate it is

These checks were made on an M4 with macOS 27.3:

| Check | Expected | WatchThreader |
|---|---|---|
| An app that keeps one of 10 cores busy | 10% CPU | 9.99% |
| The same work done by processes that live 50 ms | 10% CPU | 9.93% |
| Compiling for 5 seconds in a VS Code terminal | 91% of one core | 88% |
| Memory of a browser with 31 processes | 3411 MB in `top` | 3412 MB |
| Downloading a file of 10,000,000 bytes | 10.0 MB plus headers | 10.02 MB |
| GPU power of an app that keeps the GPU busy | 9.36 W in the kernel's own count | 9.41 W |

CPU watts come from Apple's own energy model of the chip, not from a power meter. Under a steady load they were 10% to 20% higher than the change in the power sensor of the whole Mac. Use them to compare apps and versions on the same Mac, rather than as a laboratory figure.

## What it costs

Measured on an M4 while recording VS Code once per second with the window closed:

| Modules on | CPU of the Mac | Power |
|---|---|---|
| All | 0.09% | 1.9 mW |
| All but network and temperature | 0.05% | 0.9 mW |
| Only CPU and memory | 0.01% | 0.2 mW |

An open window roughly doubles the cost of recording with all modules, because the live figures have to be drawn. For the cleanest measurement, close it or hide it: the recording goes on.

## Build

You need Xcode 26 or later. Open `WatchThreader.xcodeproj` and press Run, or:

```sh
xcodebuild -project WatchThreader.xcodeproj -scheme WatchThreader -configuration Release -derivedDataPath build build
open build/Build/Products/Release/WatchThreader.app
```

If the Dock shows a blank icon after updating from an earlier build, choose Product > Clean Build Folder in Xcode and run it again. macOS had remembered the old one.

Run the tests with `cd Core && swift test`. Two of them open a small test app for a few seconds.

## Your data

Recordings stay on your Mac, in `~/Library/Application Support/WatchThreader/Sessions`. Each one is a folder with `session.json` (app, Mac, averages and peaks) and `samples.csv` (every sample).

Samples are written every 15 seconds. If WatchThreader is killed, the recording is kept up to the last write.

## Limits

- Several figures rely on system interfaces Apple does not document. If a macOS version removes one, that figure is left out. For the same reason the app cannot be sandboxed or sold on the Mac App Store.
- WatchThreader has only been run on an M4 with macOS 27.3 so far.
- The meaning of the temperature sensors was only checked on an M4. Other chips may show no temperature.
- An app started from a terminal shares its counters with it, so it is read process by process. Helpers that start and end between two samples are then missed.
- Work that the system does for an app, such as drawing its windows on screen, counts for the system.

## Layout

- `Core/`: the measurement engine and the updater, a Swift package with no interface code
- `App/`: the SwiftUI app
- `design/icons/`: the original art of the icons

## License

[GPL-3.0](LICENSE)
