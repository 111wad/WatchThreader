<p align="center"><img src="docs/icon.png" width="160" alt="WatchThreader icon: a green and purple radar screen in a camouflage frame"></p>

# WatchThreader

Measure what one macOS app really uses, for as long as you want, and keep the results.

Pick an app, whether it is open or not, press record, and stop when you are done. Every recording is saved with its averages, peaks and charts.

## What it measures

| Metric | Source | Notes |
|---|---|---|
| Power (W) and energy (Wh) | CPU: the kernel's energy counter for the app. GPU: energy of the whole GPU, split by each app's share of GPU time | Display, memory, Neural Engine and Wi-Fi power are not included |
| CPU (%) | The kernel's CPU time for the app | 100% is every core of the Mac. Activity Monitor uses 100% for one core, so divide its figure by the number of cores to compare |
| GPU (%) | Time per app in the graphics driver | 100% is the whole GPU |
| Memory (MB/GB and % of the Mac) | Physical footprint | Same figure as "Memory" in Activity Monitor |
| Network (download and upload) | Bytes per connection, from the system's network statistics | Traffic inside the Mac (localhost) is not included |
| Chip temperature (°C) | Average of the sensors in the CPU cores and in the GPU | Belongs to the whole Mac, not to one app. The hottest spot can be over 20 °C hotter |

Disk reads and writes, idle wake-ups and the number of processes are saved in the CSV too.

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

Recording VS Code, with 53 processes, once per second on an M4 took 0.08% of the CPU and 1.4 mW with the window hidden, and 0.16% and 2.8 mW with it visible. For the cleanest measurement, hide the window while recording: nothing is drawn, and the recording goes on.

## Requirements

- macOS 15 or later on Apple silicon
- Xcode 26 or later to build it

No administrator password is needed.

## Build

Open `WatchThreader.xcodeproj` and press Run, or:

```sh
xcodebuild -project WatchThreader.xcodeproj -scheme WatchThreader -configuration Release -derivedDataPath build build
open build/Build/Products/Release/WatchThreader.app
```

Run the tests with `cd Core && swift test`. Two of them open a small test app for a few seconds.

## Your data

Recordings stay on your Mac, in `~/Library/Application Support/WatchThreader/Sessions`. Each one is a folder with `session.json` (app, Mac, averages and peaks) and `samples.csv` (every sample).

Samples are written every 15 seconds. If WatchThreader is killed, the recording is kept up to the last write.

## Limits

- Several figures rely on system interfaces Apple does not document. If a macOS version removes one, that figure is left out. For the same reason the app cannot be sandboxed or sold on the Mac App Store.
- The meaning of the temperature sensors was only checked on an M4. Other chips may show no temperature.
- An app started from a terminal shares its counters with it, so it is read process by process. Helpers that start and end between two samples are then missed.
- Work that the system does for an app, such as drawing its windows on screen, counts for the system.

## Layout

- `Core/`: the measurement engine, a Swift package with no interface code
- `App/`: the SwiftUI app

## License

[GPL-3.0](LICENSE)
