import Foundation

/// `StudioWatt --diagnose` prints what this Mac exposes, for setup checks and bug reports.
/// The serial number is intentionally omitted so output can be pasted into public issues.
enum Diagnostics {
    static func run() {
        Prefs.register()
        print("StudioWatt diagnostics")
        print("======================")
        print("Device:        \(SystemInfo.productName) (\(SystemInfo.modelIdentifier))")
        print("Chip:          \(SystemInfo.chip)")
        print("Cores:         \(SystemInfo.performanceCores)P + \(SystemInfo.efficiencyCores)E")
        print("Memory:        \(Fmt.gigabytes(SystemInfo.memoryBytes))")
        print("Laptop:        \(SystemInfo.isLaptop)")
        print("macOS:         \(ProcessInfo.processInfo.operatingSystemVersionString)")
        print("Liquid Glass:  \(GlassSurface.isLiquidGlass ? "available (NSGlassEffectView)" : "not available – vibrancy fallback")")

        guard let smc = SMC() else {
            print("SMC:           NOT AVAILABLE – power metering will not work on this machine")
            return
        }
        print("SMC keys:      \(smc.keyCount())")
        for key in ["PDTR", "PSTR", "PPBR", "PHPC"] {
            let value = smc.readDouble(key).map { String(format: "%.2f W", $0) } ?? "absent"
            print("  \(key):        \(value)")
        }

        let util = UtilizationMonitor()
        util.sampleNow()
        Thread.sleep(forTimeInterval: 1.0)
        let s = util.sampleNow()
        print("CPU:           \(Fmt.percent(s.cpu)) across \(s.cores.count) logical cores")
        print("GPU:           \(s.gpu.map(Fmt.percent) ?? "unavailable")")
        print("Memory used:   \(Fmt.gigabytes(s.memoryUsedBytes)) / \(Fmt.gigabytes(s.memoryTotalBytes)), pressure \(Fmt.percent(s.memoryPressure))")
        print("Disk:          read \(Fmt.bytesPerSecond(s.diskReadBps)), write \(Fmt.bytesPerSecond(s.diskWriteBps))")
        print("Network:       in \(Fmt.bytesPerSecond(s.netInBps)), out \(Fmt.bytesPerSecond(s.netOutBps))")
        print("CPU temp keys: \(util.cpuTempKeys.count) → \(s.cpuTempC.map { String(format: "%.1f °C", $0) } ?? "n/a")")
        print("GPU temp keys: \(util.gpuTempKeys.count) → \(s.gpuTempC.map { String(format: "%.1f °C", $0) } ?? "n/a")")
        print("Fans:          \(util.fanCount) → \(s.fanRPM.map { String(format: "%.0f rpm", $0) } ?? "n/a")")

        let rates = RateEngine()
        let ledger = EnergyLedger()
        let ai = AIMonitor(rates: rates, ledger: ledger)
        ai.enrichAPIs = false
        ai.sampleNow()
        Thread.sleep(forTimeInterval: 1.0)
        let servers = ai.sampleNow()
        print("Energy model:  \(ai.energyModelAvailable ? "IOReport available" : "unavailable") → GPU \(ai.gpuPowerW.map { String(format: "%.2f W", $0) } ?? "n/a"), ANE \(ai.anePowerW.map { String(format: "%.2f W", $0) } ?? "n/a")")
        print("Local AI:      \(servers.isEmpty ? "none detected" : "\(servers.count) server(s)")")
        for s in servers {
            let mem = Fmt.gigabytes(s.memoryBytes)
            let ctx = s.contextLength.map { " ctx \(Fmt.count($0))" } ?? ""
            let port = s.port.map { " :\($0)" } ?? ""
            print("  • \(s.kind.displayName): \(s.title) – pids \(s.pids.map(String.init).joined(separator: ","))\(port)\(ctx), \(mem), GPU \(Fmt.percent(s.gpuFraction)), \(String(format: "%.2f W", s.watts))")
        }

        let q = rates.quote(at: Date())
        print("Rate plan:     \(RatePlan.title(Prefs.ratePlan))")
        print("Rate now:      \(q.label) \(Fmt.rate(q.supply)) supply + \(Fmt.rate(q.delivery)) delivery (\(q.source))")
        print("Data folder:   \(AppPaths.support.path)")
    }
}
