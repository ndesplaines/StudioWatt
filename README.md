# StudioWatt ⚡

**Live Liquid Glass desktop widgets for your Mac: real power draw, what it costs at your electricity rate, and full hardware utilization. Audit-ready energy logs for business-expense records are included.**

[![CI](https://github.com/ndesplaines/StudioWatt/actions/workflows/ci.yml/badge.svg)](https://github.com/ndesplaines/StudioWatt/actions/workflows/ci.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple silicon](https://img.shields.io/badge/Apple%20silicon-native-blue)
![Swift](https://img.shields.io/badge/Swift-5.10%20%7C%206-orange?logo=swift)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

StudioWatt reads your Mac's own power sensors (the System Management Controller, or SMC) once per second. No admin password and no external meter are needed. It turns those readings into kWh and cost using your utility's pricing:

- **flat**
- **seasonal**
- **time-of-use**
- a **live-fetched utility rate** (pluggable providers)

Results appear in two widgets that sit on your desktop like native macOS widgets. Unlike WidgetKit widgets, they update in real time.

The name comes from the Mac Studio it was built on. It works on any Mac: Mac Studio, Mac mini, Mac Pro, iMac, and MacBook.

---

## The widgets

### ⚡ Power & cost
- **Live watts** (1 Hz) with a 3-minute trend line. The color tracks load: mint, yellow, orange, red.
- **Cost per hour** at the current draw.
- **Today**, **this month**, and **projected month-end** kWh and cost. The projection accounts for how many hours a day the Mac is actually on.
- **Rate in effect**: Flat / Summer / Winter / Peak / Off-peak, plus where it came from (`live`, `published`, `est.`).
- A live watt readout in the **menu bar**.

### 🖥 Hardware utilization
- **CPU**, **GPU**, and **memory** ring gauges.
- **Per-core activity bars** (shows the P/E core split on Apple silicon).
- A 2-minute **CPU + GPU history** chart.
- **Disk** read/write and **network** in/out throughput.
- **CPU/GPU temperatures** and **fan RPM**, discovered automatically from the SMC.
- **Memory pressure**, swap, load average, and the macOS **thermal state** badge.

Both widgets use **Liquid Glass** (`NSGlassEffectView`) on macOS 26 and later, with a vibrancy fallback on macOS 14–15. Each one:
- sits on the desktop layer (above icons, below app windows),
- follows you across Spaces,
- can be dragged anywhere and remembers its position.

Right-click a widget for every action.

## Install

### Option A: download a release
1. Download `StudioWatt-x.y.z.zip` from [Releases](https://github.com/ndesplaines/StudioWatt/releases) and unzip it.
2. The app is ad-hoc signed (not notarized), so clear the quarantine flag:
   ```bash
   xattr -dr com.apple.quarantine StudioWatt.app
   ```
3. Open it. To start it at every login, clone the repo and run `./scripts/install.sh /path/to/StudioWatt.app`.

### Option B: build from source
The Command Line Tools are enough; Xcode is not required.
```bash
git clone https://github.com/ndesplaines/StudioWatt.git
cd StudioWatt
./scripts/install.sh        # build, copy to ~/Applications, launch at login
```

The first launch opens **Settings** so you can choose what to meter and how you're billed.

## Configure

### What to meter (any subset of your hardware)

| Scope | Source | Use it when |
| --- | --- | --- |
| **Whole computer at the outlet** (default) | SMC `PDTR` (DC input) ÷ PSU efficiency | You want the closest figure to what your utility bills |
| **Logic-board DC input** | SMC `PDTR` | You want the raw measured value with no efficiency estimate |
| **System rails / SoC** | SMC `PSTR` | You only want compute power (CPU/GPU/memory) |

You can also add **peripherals** to the metered total, such as displays, drives, speakers, or a router. Pick from typical presets or enter measured wattages, and check only the devices you want included.

### How you're billed

| Plan | Settings |
| --- | --- |
| Flat | one rate per kWh |
| Seasonal | summer rate, winter rate, and which months count as summer (may wrap the year end) |
| Time-of-use | peak rate, off-peak rate, peak hours (may wrap midnight), weekdays only or every day |
| Utility provider | fetched automatically; see below |

Every plan also supports:
- a **delivery adder** per kWh (many bills split supply and delivery),
- a **currency symbol**,
- a **business-use %** for reports.

### Built-in utility providers

| Provider | Region | Live source | Fallback |
| --- | --- | --- | --- |
| Rhode Island Energy – Residential A-16 Last Resort Service | Rhode Island, US | RI DPUC EmpowerRI rate card | RIPUC Tariff 2096 published schedule (2024–2027) |

Is your utility missing? Adding one is a single Swift file; see [docs/CONTRIBUTING.md](docs/CONTRIBUTING.md#adding-a-utility-provider).

## Records for business-expense deductions

StudioWatt keeps contemporaneous records in `~/Library/Application Support/StudioWatt/`:
- `ledger.json`: daily kWh, cost, tracked hours, peak watts, and the rates applied.
- `minute-logs/YYYY-MM.csv`: a per-minute audit trail (timestamp, average watts, Wh, cost, rate).

**Right-click → Export Tax Report** writes a CSV containing:
- device model, chip, and serial number,
- the measurement method and rate plan,
- daily rows and monthly subtotals,
- a business-use cost column.

> StudioWatt is a measurement tool, not tax advice. Confirm deductibility and the business-use percentage with a tax professional.

## Accuracy and limitations

- **SMC telemetry vs. a meter:**
  - `PDTR` is the Mac's own calibrated DC-input measurement.
  - The outlet figure adds an estimated PSU efficiency (default 88%). Calibrate it once against a plug-in meter (e.g. a Kill-A-Watt) for audit-grade numbers.
- **Not metered:** devices plugged into their own outlets, unless you add them as peripherals.
- **Sleep:** the Mac's sleep draw isn't billed. Gaps longer than 15 s (sleep, or the app not running) are excluded, not estimated.
- **Laptops:** on battery, wall draw is 0 W and the widget shows `ON BATTERY`. Charging energy is metered when plugged in.
- **Intel Macs:** universal binary, best effort. SMC power keys vary by model; run `--diagnose` to check.
- **Temperatures:** averages of the die sensors the SMC exposes (`Tp*`/`Te*` for CPU, `Tg*` for GPU). Values are indicative.

## Diagnostics

```bash
~/Applications/StudioWatt.app/Contents/MacOS/StudioWatt --diagnose
```
This prints the detected model, chip, SMC power keys, utilization, temperature/fan sensors, and the active rate. The serial number is omitted so the output is safe to paste into an issue.

## How it works

```mermaid
flowchart LR
  SMC["AppleSMC<br/>PDTR · PSTR · temps · fans"] --> PM["PowerMonitor<br/>1 Hz · trapezoidal ∫"]
  SMC --> UM["UtilizationMonitor<br/>1 Hz"]
  HPI["host_processor_info<br/>host_statistics64"] --> UM
  IOK["IOAccelerator · IOBlockStorageDriver<br/>NET_RT_IFLIST2"] --> UM
  RE["RateEngine<br/>flat · seasonal · TOU · providers"] --> PM
  WEB["Utility rate page"] -. every 6 h .-> RE
  PM --> L["EnergyLedger<br/>ledger.json · minute CSV"]
  L --> R["Tax report CSV"]
  PM --> PW["⚡ Power widget"]
  UM --> UW["🖥 Utilization widget"]
  PW & UW --> G["Liquid Glass panels<br/>desktop layer"]
```

| File | Role |
| --- | --- |
| `Sources/SMC.swift` | Read-only AppleSMC client: key reads, enumeration, Intel fixed-point types |
| `Sources/PowerMonitor.swift` | Scope selection, peripherals, energy integration, month projection |
| `Sources/UtilizationMonitor.swift` | CPU per-core, GPU, memory/pressure/swap, disk, network, temps, fans |
| `Sources/RateEngine.swift` | Rate plans, pure `RateCalculator`, provider protocol, live fetch and cache |
| `Sources/Providers/` | Utility rate providers (Rhode Island Energy) |
| `Sources/EnergyLedger.swift` | Daily ledger and per-minute audit logs |
| `Sources/ReportExporter.swift` | Tax-report CSV |
| `Sources/*WidgetView.swift`, `Components.swift` | SwiftUI widget UI |
| `Sources/GlassWidgetWindow.swift` | Liquid Glass surface and desktop-level panel |
| `Sources/SettingsView.swift`, `AppDelegate.swift` | Settings, onboarding, menu bar, lifecycle |

## Privacy

- **Network:** the only request is to the selected utility's public rate page, and only when a utility provider is chosen.
- **No telemetry or accounts:** everything stays on your Mac.

## Development

```bash
./scripts/test.sh         # self-tests (no XCTest needed)
./scripts/build.sh        # build for this Mac → build/StudioWatt.app
./scripts/package.sh      # universal build + release zip
./scripts/uninstall.sh    # remove the app + login agent (data is kept)
```

`scripts/toolchain.sh` automatically works around a Command Line Tools packaging bug: duplicate `SwiftBridging` module maps, which break every Swift build. The fix applies only during the build and doesn't modify the system.

## License

[MIT](LICENSE) © 2026 Nathan Desplaines
