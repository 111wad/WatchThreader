# WatchThreader

Measure what one macOS app really uses, for as long as you want, and keep the results.

Pick an app, whether it is open or not, press record, and stop when you are done. Every recording is saved with its averages, peaks and charts.

## What it measures

| Metric | Source | Notes |
|---|---|---|
| Power (W) | CPU: per-process energy counter in the kernel. GPU: energy of the whole GPU, split by each app's share of GPU time | The CPU part is measured. The GPU part is an estimate. Display, memory and Wi-Fi power are not included |
| Memory (MB/GB and % of the Mac) | Physical footprint | Same figure as "Memory" in Activity Monitor |
| CPU (%) | Per-process CPU time | 100% is one core, as in Activity Monitor |
| GPU (%) | Per-process GPU time in the graphics driver | 100% is the whole GPU |

Disk reads and writes, idle wake-ups and the number of processes are saved in the CSV too.

An app is more than one process. WatchThreader adds up everything inside the app bundle and every process macOS holds that app responsible for, such as browser tabs. This also includes programs started from the app: measuring a code editor includes what runs in its terminal.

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

Run the tests with `cd Core && swift test`.

## Your data

Recordings stay on your Mac, in `~/Library/Application Support/WatchThreader/Sessions`. Each one is a folder with `session.json` (app, Mac, averages and peaks) and `samples.csv` (every sample).

Samples are written every 15 seconds. If WatchThreader is killed, the recording is kept up to the last write.

## Limits

- GPU figures and power rely on system interfaces Apple does not document. If a macOS version removes the GPU energy counter, power covers the CPU only. For the same reason the app cannot be sandboxed or sold on the Mac App Store.
- Processes that belong to another user or to the system cannot be read and are left out.
- A helper process that starts and ends between two samples is not counted.

## Layout

- `Core/`: the measurement engine, a Swift package with no interface code
- `App/`: the SwiftUI app

## License

[GPL-3.0](LICENSE)
