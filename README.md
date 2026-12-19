# StudioWatt ⚡

**Live Liquid Glass desktop widgets for your Mac: real power draw, what it costs at your electricity rate, full hardware utilization, and the locally running AI models with their tokens/s, GPU share, memory, and power. Audit-ready energy logs for business-expense records are included.**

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

Results appear in three widgets that sit on your desktop like native macOS widgets. Unlike WidgetKit widgets, they update in real time.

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

### 🧠 Local AI
This widget automatically finds AI runtimes running on your Mac. No configuration is needed.

| Runtime | Detected by | Extra live data (localhost API) |
| --- | --- | --- |
| llama.cpp `llama-server` (incl. Jan, llamafile) | process | tokens/s, prompt tokens/s, active requests and total tokens (`/metrics`, needs `--metrics`); busy slots (`/slots`) |
| Ollama | process | loaded models, size, context (`/api/ps`) |
| LM Studio | process | loaded models, context (`/api/v0/models`) |
| vLLM | process | tokens/s, running requests (`/metrics`) |
| MLX (`mlx_lm`, `mlx_vlm`, `mlx_whisper`), KoboldCpp, LocalAI, GPT4All, exo, Whisper, ComfyUI, Draw Things, DiffusionBee | process | — |

For each server it shows:
- the model name (alias or weights file), runtime, and status (generating / idle / no model loaded),
- **GPU share**, **CPU %**, and **memory**. Memory is the larger of the process footprint and the weights on disk, because weights are memory-mapped.
- context length, port, and **watts**.

Across all servers it shows:
- **tokens/s** with a 2-minute history,
- **AI watts and cost per hour**,
- the **AI share of total Mac power**,
- **GPU and Neural Engine power**,
- **today's AI kWh and cost**.

The gateway and router processes in front of your models (e.g. LiteLLM) are ignored. Only processes that actually run models are counted.

How AI power is attributed:
- **CPU:** each server's processes contribute the energy Apple's per-process energy model reports for them (`proc_pid_rusage` `ri_energy_nj`).
- **GPU:** the chip's GPU power (IOReport "Energy Model") is split across processes in proportion to their GPU time (IOAccelerator `AppUsage`).
- **Neural Engine:** its power is counted as AI while a runtime is active.

AI energy is recorded per day and appears as `ai_kwh` / `ai_cost` columns in the tax report. This lets you separate AI workloads, for example billable model serving, from the rest of the machine's use.

#### ⏻ Wake / sleep models
Each controllable model has a **power button**. Sleeping a model stops it and frees its memory (often tens of GB); waking starts it again. The card shows `waking… 12 s` until the API answers.

| Control | How it's set up | Wake | Sleep |
| --- | --- | --- | --- |
| launchd service | **Automatic** for servers started by a LaunchAgent | `launchctl bootstrap` / `kickstart` | `launchctl bootout` |
| Shell command | Settings → Model controls. Start command may use `{PORT}` and `{API_KEY}` | runs the command (logged to Application Support) | stop command, or stops the process |
| Ollama model | Settings → Model controls → model name | starts Ollama if needed, loads with `keep_alive: -1` | unloads with `keep_alive: 0` |

If a model is mid-generation, StudioWatt asks before putting it to sleep. The menu bar's **Local AI Models** submenu offers the same controls.

#### 🔑 API access for agents and harnesses
The API panel shows the selected model's **endpoint URL**, **model id**, and **API key**, each with a copy button. The key:
- stays masked until you click 👁, and hides again after 20 s,
- is marked *concealed* on the clipboard so clipboard managers skip it,
- is cleared from the clipboard after 90 s.

**Copy env** produces a block you can paste into a terminal for Warp, Hermes, the OpenAI SDKs, or any OpenAI-compatible harness:
```bash
export OPENAI_BASE_URL="http://127.0.0.1:8091/v1"
export OPENAI_API_KEY="…"
export OPENAI_MODEL="qwen4-35b-a3b"
```

The key comes from one of these sources:
- the server's own `--api-key` / `--api-key-file`,
- a key file you choose,
- a key generated by StudioWatt: 256-bit random, stored with `0600` permissions, and passed to your server via `{API_KEY}`,
- none, for servers that don't require a key.

A per-model **base URL override** points clients at a local gateway or router instead of the raw server.

#### 🌐 Share with your team (LAN / Tailscale)
Switch the API panel to **Network** and turn on **Share**. StudioWatt then runs a small authenticated gateway on port 8790, so teammates can use the selected model from their own laptops:
```bash
# on a teammate's MacBook
export OPENAI_BASE_URL="http://192.168.0.79:8790/v1"   # or http://your-mac.local:8790/v1
export OPENAI_API_KEY="sk-lan-…"                        # the network key from the widget
export OPENAI_MODEL="qwen4-35b-a3b"
```
- **Your server stays on 127.0.0.1.** Nothing about its configuration changes.
- **Separate network key.** Teammates get their own key, never your local or master key. **Rotate** it from the widget to cut off access instantly.
- **Private networks only.** Connections are accepted from RFC 1918 LAN addresses, link-local, IPv6 ULA, and, optionally, Tailscale (100.64.0.0/10). Public addresses are refused.
- **Only the OpenAI-compatible API is exposed.** `/v1/*` and `/health` work; server admin endpoints (`/slots`, `/props`, Ollama `/api/*`, …) return 403.
- **Streaming passes through.** Responses are relayed as they arrive (SSE), and a client that disconnects cancels its generation.
- **Wake on request.** If the model is asleep, the first request wakes it, and clients get `503` with `Retry-After: 30` until it's ready.
- **Live usage.** The widget shows the number of devices and requests.

> LAN traffic is plain HTTP, so anyone on the same network who can sniff packets could see prompts and the network key. Share on networks you trust, and use [Tailscale](https://tailscale.com) (encrypted WireGuard) for access from outside your home or office. If the macOS Firewall is on, allow StudioWatt to accept incoming connections when asked.

The widgets stack in a single right-hand column: **Power**, then **Utilization**, then **Local AI**. If the screen is too short, they wrap to a second column. **Right-click → Arrange Widgets in a Column** re-stacks them at any time.

All three widgets use **Liquid Glass** (`NSGlassEffectView`) on macOS 26 and later, with a vibrancy fallback on macOS 14–15. Each one:
- sits on the desktop layer (above icons, below app windows), or floats above windows if you prefer,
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
- a business-use cost column,
- AI-attributed kWh and cost columns.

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
- **AI attribution:** SoC-level energy, scaled by the PSU efficiency when metering at the outlet. Unified memory and fans aren't attributed. Processes run by other users (e.g. root daemons) can't be measured without elevated rights.

## Diagnostics

```bash
~/Applications/StudioWatt.app/Contents/MacOS/StudioWatt --diagnose
```
This prints the detected model, chip, SMC power keys, utilization, temperature/fan sensors, GPU and Neural Engine power, detected AI servers, and the active rate. The serial number is omitted so the output is safe to paste into an issue.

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
  PROC["proc_pid_rusage · KERN_PROCARGS2<br/>IOAccelerator AppUsage"] --> AM["AIMonitor<br/>1 Hz · attribution"]
  IOR["IOReport Energy Model<br/>GPU · ANE power"] --> AM
  API["localhost APIs<br/>/metrics · /slots · /api/ps"] -. every 2 s .-> AM
  RE --> AM
  AM --> L
  AM --> AW["🧠 Local AI widget"]
  PW & UW & AW --> G["Liquid Glass panels<br/>desktop layer"]
```

| File | Role |
| --- | --- |
| `Sources/SMC.swift` | Read-only AppleSMC client: key reads, enumeration, Intel fixed-point types |
| `Sources/PowerMonitor.swift` | Scope selection, peripherals, energy integration, month projection |
| `Sources/UtilizationMonitor.swift` | CPU per-core, GPU, memory/pressure/swap, disk, network, temps, fans |
| `Sources/AIMonitor.swift` | Local AI server tracking, per-server metrics, power attribution, localhost API polling |
| `Sources/ModelControl.swift` | Model profiles, launchd auto-discovery, wake/sleep, API access resolution, key vault |
| `Sources/NetworkShare.swift` | LAN gateway: private-network checks, `/v1` allow-list, key swap, streaming proxy (Network.framework) |
| `Sources/AIRuntimes.swift` | Runtime classification, argument parsing, Prometheus/Ollama/LM Studio/llama.cpp parsers |
| `Sources/ProcessInspector.swift` | Process list, argv, `proc_pid_rusage` v6, per-process GPU time |
| `Sources/IOReport.swift` | CPU/GPU/ANE power from IOReport (loaded with `dlopen`, no root) |
| `Sources/RateEngine.swift` | Rate plans, pure `RateCalculator`, provider protocol, live fetch and cache |
| `Sources/Providers/` | Utility rate providers (Rhode Island Energy) |
| `Sources/EnergyLedger.swift` | Daily ledger and per-minute audit logs |
| `Sources/ReportExporter.swift` | Tax-report CSV |
| `Sources/*WidgetView.swift`, `Components.swift` | SwiftUI widget UI |
| `Sources/GlassWidgetWindow.swift` | Liquid Glass surface and desktop-level panel |
| `Sources/SettingsView.swift`, `AppDelegate.swift` | Settings, onboarding, menu bar, lifecycle |

## Privacy

- **Internet:** the only request is to the selected utility's public rate page, and only when a utility provider is chosen.
- **Network sharing:** off by default. When you turn it on, StudioWatt listens on the sharing port and accepts only private-network clients that present the network key. Keys live in `~/Library/Application Support/StudioWatt/keys/` (`0600`).
- **Localhost:** while the Local AI widget is visible, StudioWatt polls detected AI servers on `127.0.0.1` every 2 s. It never contacts servers bound to other addresses.
  - If a server was started with `--api-key` / `--api-key-file`, StudioWatt reads that key from the server's own command line and sends it only to that local server.
  - You can turn polling off in Settings → Widgets.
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
