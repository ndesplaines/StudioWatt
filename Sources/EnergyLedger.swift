import Foundation

/// One calendar day (America/New_York) of metered energy.
struct DayRecord: Codable, Equatable {
    var date: String
    var wallWh: Double = 0          // estimated AC energy at the outlet
    var dcWh: Double = 0            // SMC-measured DC energy into the logic board
    var costUSD: Double = 0         // Σ(kWh × rate in effect at that second)
    var trackedSeconds: Double = 0
    var peakWallW: Double = 0
    var supplyRate: Double = 0      // last supply $/kWh applied that day
    var deliveryRate: Double = 0    // last delivery adder $/kWh applied that day
    var firstSampleAt: Date?
    var aiWh: Double?               // energy attributed to local AI runtimes (subset of wallWh)
    var aiCostUSD: Double?

    var kWh: Double { wallWh / 1000 }
    var aiKWh: Double { (aiWh ?? 0) / 1000 }
    var avgWallW: Double { trackedSeconds > 0 ? wallWh * 3600 / trackedSeconds : 0 }
}

struct PeriodTotals: Equatable {
    var wallWh: Double = 0
    var costUSD: Double = 0
    var trackedSeconds: Double = 0
    var firstSampleAt: Date?
    var kWh: Double { wallWh / 1000 }
    var avgWallW: Double { trackedSeconds > 0 ? wallWh * 3600 / trackedSeconds : 0 }
}

/// Persists daily totals to ledger.json and appends a per-minute audit trail to
/// minute-logs/YYYY-MM.csv (contemporaneous records suitable for substantiating a deduction).
final class EnergyLedger {
    private struct Store: Codable {
        var version = 1
        var days: [String: DayRecord] = [:]
    }

    private struct MinuteBucket {
        var start: Date
        var wallWh = 0.0
        var dcWh = 0.0
        var seconds = 0.0
        var costUSD = 0.0
        var rate = 0.0
    }

    private var store = Store()
    private var minute: MinuteBucket?
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    init() {
        AppPaths.ensure()
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: AppPaths.ledger),
           let loaded = try? dec.decode(Store.self, from: data) {
            store = loaded
        }
    }

    /// Integrates `seconds` of power ending at `now`.
    func record(wallW: Double, dcW: Double, peakWallW: Double, seconds dt: Double, at now: Date, quote: RateQuote) {
        let key = Clock.dayKey(now)
        var day = store.days[key] ?? DayRecord(date: key)
        let wallWh = wallW * dt / 3600
        let dcWh = dcW * dt / 3600
        let cost = wallWh / 1000 * quote.total

        day.wallWh += wallWh
        day.dcWh += dcWh
        day.costUSD += cost
        day.trackedSeconds += dt
        day.peakWallW = max(day.peakWallW, peakWallW)
        day.supplyRate = quote.supply
        day.deliveryRate = quote.delivery
        if day.firstSampleAt == nil { day.firstSampleAt = now.addingTimeInterval(-dt) }
        store.days[key] = day

        let minuteStart = Clock.calendar.dateInterval(of: .minute, for: now)?.start ?? now
        if let current = minute, current.start != minuteStart {
            write(current)
            minute = nil
        }
        var bucket = minute ?? MinuteBucket(start: minuteStart)
        bucket.wallWh += wallWh
        bucket.dcWh += dcWh
        bucket.seconds += dt
        bucket.costUSD += cost
        bucket.rate = quote.total
        minute = bucket
    }

    /// Adds energy attributed to local AI workloads (already included in the machine total).
    func recordAI(watts: Double, seconds dt: Double, at now: Date, quote: RateQuote) {
        guard watts > 0, dt > 0 else { return }
        let key = Clock.dayKey(now)
        var day = store.days[key] ?? DayRecord(date: key)
        let wh = watts * dt / 3600
        day.aiWh = (day.aiWh ?? 0) + wh
        day.aiCostUSD = (day.aiCostUSD ?? 0) + wh / 1000 * quote.total
        store.days[key] = day
    }

    func day(for date: Date) -> DayRecord {
        let key = Clock.dayKey(date)
        return store.days[key] ?? DayRecord(date: key)
    }

    func totals(forMonthOf date: Date) -> PeriodTotals {
        let prefix = Clock.monthKey(date) + "-"
        var t = PeriodTotals()
        for (key, d) in store.days where key.hasPrefix(prefix) {
            t.wallWh += d.wallWh
            t.costUSD += d.costUSD
            t.trackedSeconds += d.trackedSeconds
            if let f = d.firstSampleAt, t.firstSampleAt.map({ f < $0 }) ?? true { t.firstSampleAt = f }
        }
        return t
    }

    func allDays() -> [DayRecord] {
        store.days.values.sorted { $0.date < $1.date }
    }

    /// Writes any partial minute and persists the ledger.
    func flush() {
        if let m = minute { write(m); minute = nil }
        save()
    }

    func save() {
        AppPaths.ensure()
        if let data = try? encoder.encode(store) {
            try? data.write(to: AppPaths.ledger, options: .atomic)
        }
    }

    private func write(_ m: MinuteBucket) {
        guard m.seconds > 0 else { return }
        AppPaths.ensure()
        let url = AppPaths.minuteLogs.appendingPathComponent(Clock.monthKey(m.start) + ".csv")
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            let header = "timestamp,seconds_tracked,avg_dc_watts,avg_wall_watts,energy_wh,cost_usd,rate_usd_per_kwh\n"
            fm.createFile(atPath: url.path, contents: header.data(using: .utf8))
        }
        let line = String(format: "%@,%.0f,%.2f,%.2f,%.4f,%.6f,%.5f\n",
                          Clock.iso.string(from: m.start), m.seconds,
                          m.dcWh * 3600 / m.seconds, m.wallWh * 3600 / m.seconds,
                          m.wallWh, m.costUSD, m.rate)
        guard let handle = try? FileHandle(forWritingTo: url), let data = line.data(using: .utf8) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }
}
