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
