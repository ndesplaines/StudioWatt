# StudioWatt – Consolidated Savepoints
All savepoints are consolidated here, newest last. Review this file and `DIRECTORY_TREE.md` before each change.

## Savepoint 2026-12-18T22:41:15Z – initial single-machine build
### Scope
A desktop power/cost widget for a Mac Studio (M5 Max, macOS 27), priced at Rhode Island Energy residential rates, to support a business-expense deduction.

### Findings
- **Toolchain:**
  - Only Command Line Tools are installed (Swift 6.1, SDK 15.4).
  - A duplicate `SwiftBridging` module map breaks Swift builds. Fixed with a build-local `-vfsoverlay`.
- **Sensors:** the AppleSMC is readable without root. `PDTR` (DC input) and `PSTR` (system total) are float watts.
- **Liquid Glass:** `NSGlassEffectView` exists at runtime on macOS 26+ but not in the 15.4 SDK, so it's resolved via `NSClassFromString` and KVC.
- **Rates:**
  - RIPUC pages are behind a Cloudflare challenge.
  - The DPUC EmpowerRI rate card is fetchable and lists the RI Energy residential Last Resort Service (LRS) rate: 17.029¢ for 10/01/2026–03/31/2027.

### Decisions
- A desktop-level glass `NSPanel` instead of WidgetKit, which needs Xcode, a sandbox, and timeline budgets.
- A 1 Hz trapezoidal energy integral.
- A daily ledger plus per-minute CSV audit logs.

## Savepoint 2026-12-18T23:04:41Z – v1.0.0 public release + hardware utilization widget
### Request
- Publish as a public GitHub repo, usable on any Mac or hardware subset, with a full description.
- Add a second Liquid Glass widget for hardware utilization.
- Run both widgets locally.

### Expert roundtable consensus
The panel covered macOS systems, SwiftUI/AppKit, power electronics, utility-rate analysis, tax records, QA, open-source maintenance, and security/privacy. Decisions:

1. **Generalize device:**
   - Detect the marketing name from `IODeviceTree:/product` `product-name`, with a family-name fallback.
   - Detect laptops and show an `ON BATTERY` state.
   - Ship a universal binary; Intel support is best effort.
2. **Hardware subset:** offer three metering scopes (outlet estimate, DC input, system rails), plus user-selected peripherals with presets.
3. **Generalize pricing:**
   - Flat, seasonal (month ranges that may wrap), and time-of-use (hours that may wrap, optional weekdays-only) plans.
   - A delivery adder and a currency symbol.
   - Pluggable `UtilityRateProvider`, with RI Energy as the first provider.
4. **Testability:** keep logic pure (`RateConfig` + `RateCalculator` take a `Calendar`). Use a self-test harness that runs without XCTest, and a `STUDIOWATT_DATA_DIR` override for isolated test data.
5. **Utilization widget:**
   - CPU per-core via `host_processor_info`.
   - GPU via IOAccelerator `PerformanceStatistics`.
   - Memory via `host_statistics64` (app + wired + compressed) and pressure via `kern.memorystatus_level`.
   - Swap via `vm.swapusage`.
   - Disk via `IOBlockStorageDriver` statistics.
   - Network via `NET_RT_IFLIST2` 64-bit counters (`en*` interfaces only).
   - Temperatures via SMC key discovery (`Tp`/`Te` for CPU, `Tg` for GPU); fans via `FNum`/`F{n}Ac`.
   - Thermal state via `ProcessInfo`.
   - It only samples while visible.
6. **Records:** the tax report gains a business-use % column and a peripherals and method header; nothing location-specific is hard-coded.
7. **Public hygiene:**
   - MIT license, CI (tests + universal build), and `--diagnose` (serial omitted).
   - Bundle ID `io.github.ndesplaines.StudioWatt`; LaunchAgent `io.github.ndesplaines.studiowatt`.
   - Personal billing details removed from docs.

### Work done
Each change below lists the files involved.
- Core utilities (local time zone, data-dir override, formatting incl. bytes/percent, scopes, prefs, peripherals, device identity): `Sources/Support.swift`.
- Rate plans, provider protocol, pure calculator, engine with per-provider cache: `Sources/RateEngine.swift`.
- RI Energy provider: `Sources/Providers/RhodeIslandEnergy.swift`.
- SMC key enumeration, sensor discovery, Intel `sp78`/`fpe2` decoding: `Sources/SMC.swift`.
- Scopes, peripherals, battery detection: `Sources/PowerMonitor.swift`.
- Utilization sampler: `Sources/UtilizationMonitor.swift`.
- Widget UI:
  - Shared components (header, tiles, sparkline, utilization chart, ring gauge, core bars, context menu): `Sources/Components.swift`.
  - Power widget: `Sources/PowerWidgetView.swift`.
  - Utilization widget: `Sources/UtilizationWidgetView.swift`.
- Settings (device, scope, peripherals, plans, records, widgets, onboarding): `Sources/SettingsView.swift`.
- Two widgets, utilization start/stop, about and GitHub menu items, onboarding: `Sources/AppDelegate.swift`.
- Per-widget autosave and stacking: `Sources/GlassWidgetWindow.swift`.
- `--diagnose`: `Sources/Diagnostics.swift`, `Sources/main.swift`.
- Business-use report: `Sources/ReportExporter.swift`.
- Scripts:
  - Shared toolchain setup: `scripts/toolchain.sh`.
  - Build with `--universal`: `scripts/build.sh`.
  - Tests: `scripts/test.sh`.
  - Release zip: `scripts/package.sh`.
  - Install/uninstall (prebuilt-app install, quarantine removal): `scripts/install.sh`, `scripts/uninstall.sh`.
- Tests: `Tests/main.swift` (38 checks), `Tests/Fixtures/empowerri-rate-card.html`.
- CI: `.github/workflows/ci.yml`.
- Docs and license: `README.md`, `LICENSE`, `docs/CONTRIBUTING.md`. `docs/README.md` was removed (superseded by the root `README.md`).

### Verification
- `./scripts/test.sh`: 38 passed, 0 failed.
- `./scripts/build.sh --universal`: x86_64 + arm64.
- `--diagnose` on the Mac Studio (M5 Max):
  - PDTR 27.0 W, PSTR 26.8 W.
  - CPU 23% over 18 cores; GPU 19%.
  - Memory 31.7/64 GB.
  - 23 CPU and 84 GPU temperature sensors; 2 fans at 1000 rpm.
  - Liquid Glass available.

### Suggested next steps
1. Add a screenshot to the README; capture both widgets on the desktop.
2. Add more utility providers (community).
3. Optional: Developer ID signing and notarization for Gatekeeper-friendly releases.
4. Optional: per-app energy attribution via `proc_pid_rusage` for business vs. personal splits.

## Savepoint 2026-12-18T23:15:02Z – published
- **Repository:** https://github.com/ndesplaines/StudioWatt (public, MIT).
  - Topics: macos, swift, swiftui, liquid-glass, apple-silicon, power-monitor, energy-monitoring, electricity-cost, smc, system-monitor, desktop-widget, mac-studio.
- **Release:** v1.0.0 at https://github.com/ndesplaines/StudioWatt/releases/tag/v1.0.0.
  - Universal `StudioWatt-1.0.0.zip` plus a `.sha256` file, built by `scripts/package.sh`.
- **CI:** run 50407460114 succeeded (self-tests and universal build on macos-15). Workflow: `.github/workflows/ci.yml`.
- **Local install:**
  - `~/Applications/StudioWatt.app` runs under LaunchAgent `io.github.ndesplaines.studiowatt`.
  - Rate plan is `utility:ri-energy`, with the live rate fetched (17.029¢, 2026-10-01 → 2027-03-31).
  - Both widgets are on the desktop layer.
- **Migration:**
  - The legacy LaunchAgent `com.njdtechnologies.studiowatt` and the old `rate-cache.json` were removed.
  - `ledger.json` and the minute logs were preserved.
- **Next steps:** add a README screenshot (`docs/images/`); consider notarization for releases.

## Savepoint 2026-12-18T23:36:40Z – v1.1.0 Local AI widget + column layout
### Request
- Add a widget for locally running AI models and their utilization metrics.
- Stack all widgets vertically in one column.

### Research (this machine)
- **Running:**
  - llama.cpp `llama-server`: Qwen4-35B-A3B, `--port 8091 --metrics --api-key-file … -c 65536 -np 2`.
  - LiteLLM (:4010) and a router (:4000) act as proxies and are ignored.
- **Installed but stopped:** Ollama.
- **Available without root:**
  - `proc_pid_rusage` v6 provides `ri_energy_nj`, `ri_phys_footprint`, and CPU times. CPU times are Mach ticks, so they're converted with `mach_timebase_info`.
  - Per-process GPU time comes from `AppUsage.accumulatedGPUTime` on unregistered `AGXDeviceUserClient` children of IOAccelerator. These are reached by registry walk, not service matching.
  - IOReport "Energy Model" (via `dlopen`) reports "GPU Energy" (nJ) and `ANE*` channels.
  - llama.cpp `/metrics` + `/slots` work with the key from `--api-key-file`.
- **Measured during generation:** GPU 29.9 W, of which llama.cpp was attributed 27.7 W (81% GPU time); ~86 tok/s.

### Decisions (roundtable)
1. **Detection:** by process, so no configuration is needed. 13 runtimes are supported; gateways and routers are excluded; detection is unit-tested against false positives.
2. **Attribution:**
   - process CPU energy plus a share of chip GPU power proportional to GPU time,
   - plus ANE power while a runtime is active,
   - scaled by PSU efficiency in outlet scope.
3. **API enrichment:**
   - Loopback only, every 2 s, and only while the widget is visible. It can be disabled.
   - API keys are taken only from the server's own argv.
4. **Records:** AI energy and cost are recorded per day (`aiWh`, `aiCostUSD`, as optional fields so existing ledgers still load). The report gains `ai_kwh` and `ai_cost` columns.
5. **Layout:**
   - A single right-hand column in the order Power → Utilization → Local AI, with a 16 pt gap and wrap-left only when the screen is too short.
   - It's applied once on upgrade (`widgetLayoutVersion` = 2), on first launch, and from "Arrange Widgets in a Column".

### Work done
- New files:
  - `Sources/ProcessInspector.swift`
  - `Sources/IOReport.swift`
  - `Sources/AIRuntimes.swift`
  - `Sources/AIMonitor.swift`
  - `Sources/AIWidgetView.swift`
- Updated files:
  - `Sources/EnergyLedger.swift`: AI fields and `recordAI`.
  - `Sources/ReportExporter.swift`: AI columns.
  - `Sources/Support.swift`: prefs and formatters.
  - `Sources/GlassWidgetWindow.swift`: `arrangeInColumn`.
  - `Sources/AppDelegate.swift`: third widget, AI monitor, layout migration, menu items.
  - `Sources/Components.swift`: menu items.
  - `Sources/SettingsView.swift`: AI toggles.
  - `Sources/Diagnostics.swift`: energy model and AI servers.
  - `Tests/main.swift`: 28 new checks, 66 total.
  - `Resources/Info.plist`: 1.1.0.
  - `README.md` and `docs/CONTRIBUTING.md`.

### Verification
- `./scripts/test.sh`: 66 passed.
- `--diagnose` during generation: `llama.cpp: qwen4-35b-a3b – pid 5598 :8091 ctx 64k, 29.0 GB, GPU 81%, 27.69 W`.
- Installed; the three widgets are stacked at x 2172: Power (y 58, h 264), Utilization (y 338, h 311), Local AI (y 665, h 366).
- Your floating level (`floatOnTop` = 1) is preserved.

## Savepoint 2026-12-19T00:02:21Z – v1.2.0 wake/sleep, API access, LAN sharing
### Request
- Add a wake/sleep button for local models.
- When a model is awake, show its API endpoint and key, with copy buttons. The key stays hidden until revealed.
- Let anyone on the network (e.g. a cofounder's MacBook Pro) use the model, controlled from the widget.

### Decisions (roundtable)
1. **Model profiles** (`Sources/ModelControl.swift`):
   - Three control types: launchd service, shell command, and Ollama model.
   - launchd-managed AI servers are auto-discovered: `launchctl list` maps the pid to a label, and `launchctl print` gives the plist path.
   - Removed auto profiles are remembered so they aren't rediscovered.
2. **Wake / sleep:**
   - Wake uses `launchctl bootstrap`, falling back to `kickstart`. Sleep uses `bootout`.
   - Command profiles start through the login shell with `{PORT}` and `{API_KEY}` substitution.
   - Ollama loads with `keep_alive -1` and unloads with `keep_alive 0`.
   - StudioWatt asks for confirmation before sleeping a model that's generating.
   - Waking and sleeping time out after 5 minutes and 60 s respectively, with errors shown on the card.
   - The LaunchAgent gets `AbandonProcessGroup` so models started by StudioWatt survive an app restart.
3. **API access:**
   - Shows base URL, model id, and key.
   - The key is masked by default; revealing it auto-hides after 20 s.
   - Copying marks the clipboard concealed and clears it after 90 s.
   - "Copy env" produces `OPENAI_BASE_URL`, `OPENAI_API_KEY`, and `OPENAI_MODEL`.
   - Key sources: server argv, a key file, a generated key (32 random bytes, `0600`), or none.
4. **LAN sharing** (`Sources/NetworkShare.swift`):
   - A Network.framework gateway, on port 8790 by default, in front of the loopback-only server.
   - Uses a separate rotatable network key, compared in constant time; Bearer and `x-api-key` are both accepted.
   - Accepts private source addresses only: RFC 1918, link-local, ULA, and optionally Tailscale.
   - Allow-list of `/v1/*` and `/health`; admin endpoints return 403.
   - One request per upstream connection (`Connection: close`), so every request is authenticated.
   - SSE streams pass through; a client disconnect cancels the upstream request.
   - Wake on request returns 503 with `Retry-After: 30`.
   - Per-device usage stats.
   - Sharing is off by default; the user enables it in the widget.
5. **Widgets became interactive:**
   - A first-mouse hosting view, plus a background `DragGesture` that moves the window by screen coordinates. This replaces the drag-anything event override.
   - Saved frames keep their top-left corner but take the current content size.
   - Widgets are re-shown after launch and on Space, display, or wake changes.
   - `layoutVersion` = 3 re-stacks the column once.
6. **ATS:** `NSAllowsLocalNetworking` was added for localhost and LAN HTTP.

### Work done
- New: `Sources/ModelControl.swift`, `Sources/NetworkShare.swift`.
- Rewritten: `Sources/AIWidgetView.swift` (model rows with ⏻, scrolling list, Local/Network API panel, share switch, key rotation).
- Updated:
  - `Sources/Components.swift`: `Clipboard`, `CopyButton`, `IconButton`.
  - `Sources/GlassWidgetWindow.swift`: interactivity.
  - `Sources/AIMonitor.swift`: `apiKey`, `rescanSoon`.
  - `Sources/Support.swift`: share prefs.
  - `Sources/SettingsView.swift`: model-control and network-sharing sections.
  - `Sources/AppDelegate.swift`: wiring, Local AI Models submenu, re-assert widgets, share follows prefs.
  - `scripts/install.sh`, `Resources/Info.plist` (1.2.0), `Tests/main.swift` (96 checks, incl. end-to-end proxy), `README.md`.

### Verification
- `./scripts/test.sh`: 96 passed.
- Live on this Mac:
  - `com.local-models.qwen4` was auto-discovered (plist path, port 8091, key from argv).
  - Gateway on `*:8790`. Over the LAN (`192.168.0.79`), `GET /v1/models` returned 200 (qwen4).
  - A streamed chat completion arrived as 33 SSE events ("hello from the Mac Studio", ~80 tok/s) ending in `[DONE]`.
  - Wrong key → 401; `/slots` → 403.
  - The gateway is ready about 1 s after app launch.
  - Sharing was turned back off afterwards (0 listeners).
  - The macOS Firewall is on and permits StudioWatt.
- Not exercised live: putting the production Qwen server to sleep and waking it, to avoid interrupting running agents. The launchctl paths are covered by parsing and matching tests.

### Suggested next steps
1. Press ⏻ on qwen4 once to confirm sleep/wake on this machine (about 30 s to reload 29 GB).
2. Send your cofounder the Network URL and key (Copy env in Network mode).
3. For remote access, install Tailscale on both Macs; the Tailscale range is already allowed.
