# StudioWatt – Directory Tree (every file)
Last verified 2026-12-19T00:02:21Z. Review this tree before each change.

Duplicate check: `WidgetView.swift` was split into `PowerWidgetView.swift` plus the shared `Components.swift`, and `docs/README.md` was merged into the root `README.md`. No duplicates remain.

```
StudioWatt/
├── .github/
│   └── workflows/
│       └── ci.yml                    tests + universal build + zip artifact (macos-15)
├── .gitignore                        build/, .DS_Store
├── LICENSE                           MIT
├── README.md                         public project description (GitHub landing page)
├── docs/
│   ├── CONTRIBUTING.md               contribution rules, adding a utility provider
│   ├── DIRECTORY_TREE.md             this file
│   └── SAVEPOINTS.md                 consolidated, timestamped savepoints
├── Resources/
│   └── Info.plist                    io.github.ndesplaines.StudioWatt, LSUIElement, local-networking ATS, v1.2.0
├── scripts/
│   ├── build.sh                      swiftc build (host or --universal), ad-hoc codesign
│   ├── install.sh                    install to ~/Applications + LaunchAgent (source or prebuilt)
│   ├── package.sh                    universal build → build/StudioWatt-<version>.zip + sha256
│   ├── test.sh                       compile + run Tests/main.swift with temp data dir
│   ├── toolchain.sh                  SDK/swiftc detection + CLT SwiftBridging workaround
│   └── uninstall.sh                  remove app + LaunchAgent, keep data
├── Sources/
│   ├── AIMonitor.swift               local AI server tracking, metrics, power attribution, localhost API polling
│   ├── AIRuntimes.swift              runtime classification, argv parsing, Prometheus/Ollama/LM Studio/slots parsers
│   ├── AIWidgetView.swift            Local AI widget UI (model rows with ⏻, Local/Network API panel, share switch)
│   ├── AppDelegate.swift             lifecycle, three widgets + column layout, menu bar, settings/onboarding
│   ├── Components.swift              WidgetActions/Menu, header, StatTile, charts, gauges, Clipboard, CopyButton, IconButton
│   ├── Diagnostics.swift             --diagnose report
│   ├── EnergyLedger.swift            DayRecord, PeriodTotals, ledger.json, minute-log CSVs
│   ├── GlassWidgetWindow.swift       Liquid Glass surface + desktop-level draggable panel + column arrangement
│   ├── IOReport.swift                CPU/GPU/ANE power via IOReport Energy Model (dlopen)
│   ├── main.swift                    entry point (--diagnose or app)
│   ├── ModelControl.swift            model profiles, launchd discovery, wake/sleep, API access, key vault
│   ├── NetworkShare.swift            LAN gateway: private-network checks, /v1 allow-list, key swap, streaming proxy
│   ├── PowerMonitor.swift            1 Hz power, scopes, peripherals, integration, projection
│   ├── PowerWidgetView.swift         power & cost widget UI
│   ├── ProcessInspector.swift        pid list, argv, proc_pid_rusage v6, per-process GPU time (IORegistry walk)
│   ├── Providers/
│   │   └── RhodeIslandEnergy.swift   RI Energy A-16 LRS provider (EmpowerRI + RIPUC table)
│   ├── RateEngine.swift              plans, RateConfig/RateCalculator, provider protocol, fetch/cache
│   ├── ReportExporter.swift          tax-report CSV with business-use column
│   ├── SettingsView.swift            settings & onboarding UI
│   ├── SMC.swift                     read-only AppleSMC client + key discovery
│   ├── Support.swift                 Clock, AppPaths, Fmt, MeasurementScope, Prefs, Peripherals, SystemInfo
│   ├── UtilizationMonitor.swift      CPU/GPU/memory/swap/disk/network/temps/fans sampler
│   └── UtilizationWidgetView.swift   hardware utilization widget UI
├── Tests/
│   ├── Fixtures/
│   │   └── empowerri-rate-card.html  trimmed rate-card page for parser tests
│   └── main.swift                    self-test harness (96 checks, incl. end-to-end proxy)
└── build/                            (generated, git-ignored: app bundle, per-arch binaries, test binary, overlay)
```

Files outside the repository (created at runtime or install):
- `~/Applications/StudioWatt.app`: installed app.
- `~/Library/LaunchAgents/io.github.ndesplaines.studiowatt.plist`: login agent.
- `~/Library/Application Support/StudioWatt/`:
  - `ledger.json`
  - `rate-cache-<provider>.json`
  - `keys/` (`network.key`, `<profile-id>.key`; directory `0700`, files `0600`)
  - `logs/<profile-id>.log` (output of command-started models)
  - `minute-logs/YYYY-MM.csv`
