import Foundation

// StudioWatt self-tests. Run with ./scripts/test.sh (uses a temporary STUDIOWATT_DATA_DIR).

var failures = 0
var passes = 0

func check(_ condition: @autoclosure () -> Bool, _ name: String, line: Int = #line) {
    if condition() {
        passes += 1
        print("  ✓ \(name)")
    } else {
        failures += 1
        print("  ✗ \(name)  (Tests/main.swift:\(line))")
    }
}

func approx(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) <= tol }

let fixtures = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Tests/Fixtures"
var eastern = Calendar(identifier: .gregorian)
eastern.timeZone = TimeZone(identifier: "America/New_York")!

func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
    eastern.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
}

// MARK: Formatting
print("Formatting")
check(Fmt.rate(0.17029, symbol: "$") == "17.029¢", "US rate shown in cents")
check(Fmt.rate(0.25, symbol: "€") == "€0.2500", "non-USD rate shown in currency units")
check(Fmt.money(1.5, symbol: "£") == "£1.50", "money formatting")
check(Fmt.bytes(1500) == "1.5 KB", "byte formatting")
check(Fmt.percent(0.426) == "43%", "percent formatting")
check(Clock.dayKey(date(2026, 3, 7), calendar: eastern) == "2026-03-07", "day key")

// MARK: Rate plans
print("Rate plans")
var cfg = RateConfig()
cfg.flatRate = 0.2
cfg.deliveryAdder = 0.05
var q = RateCalculator.quote(config: cfg, at: date(2026, 12, 18), calendar: eastern, live: nil)
check(approx(q.supply, 0.2) && approx(q.total, 0.25) && q.label == "Flat", "flat rate + delivery adder")

cfg.plan = RatePlan.seasonal
check(RateCalculator.quote(config: cfg, at: date(2026, 7, 4), calendar: eastern, live: nil).label == "Summer", "seasonal: July is summer")
check(approx(RateCalculator.quote(config: cfg, at: date(2026, 12, 18), calendar: eastern, live: nil).supply, cfg.winterRate), "seasonal: December uses winter rate")
check(RateCalculator.month(1, isWithin: 11, 3) && !RateCalculator.month(6, isWithin: 11, 3), "season range wraps year end")

cfg.plan = RatePlan.timeOfUse
check(RateCalculator.quote(config: cfg, at: date(2026, 12, 16, 17), calendar: eastern, live: nil).label == "Peak", "TOU: Wednesday 17:00 is peak")
check(RateCalculator.quote(config: cfg, at: date(2026, 12, 16, 22), calendar: eastern, live: nil).label == "Off-peak", "TOU: Wednesday 22:00 is off-peak")
check(RateCalculator.quote(config: cfg, at: date(2026, 12, 19, 17), calendar: eastern, live: nil).label == "Off-peak", "TOU: weekend off-peak when weekdays-only")
cfg.peakWeekdaysOnly = false
check(RateCalculator.quote(config: cfg, at: date(2026, 12, 19, 17), calendar: eastern, live: nil).label == "Peak", "TOU: weekend peak when not weekdays-only")
check(RateCalculator.hour(23, isWithin: 22, 6) && RateCalculator.hour(3, isWithin: 22, 6) && !RateCalculator.hour(12, isWithin: 22, 6), "TOU hours wrap midnight")

// MARK: Rhode Island Energy provider
print("Rhode Island Energy provider")
cfg = RateConfig()
cfg.plan = RatePlan.utility("ri-energy")
q = RateCalculator.quote(config: cfg, at: date(2026, 12, 18), calendar: eastern, live: nil)
check(approx(q.supply, 0.17029) && q.label == "Winter" && q.source.hasSuffix("published"), "published winter 2026-27 rate")
q = RateCalculator.quote(config: cfg, at: date(2026, 7, 1), calendar: eastern, live: nil)
check(approx(q.supply, 0.11092) && q.label == "Summer", "published summer 2026 rate")
q = RateCalculator.quote(config: cfg, at: date(2030, 12, 1), calendar: eastern, live: nil)
check(q.isEstimate && approx(q.supply, 0.17029), "unknown future winter falls back to latest winter rate")
let live = LiveRate(providerID: "ri-energy",
                    period: RatePeriod(startDay: "2026-10-01", endDay: "2027-03-31", supplyPerKWh: 0.165),
                    fetchedAt: Date(), sourceURL: "test")
q = RateCalculator.quote(config: cfg, at: date(2026, 12, 18), calendar: eastern, live: live)
check(approx(q.supply, 0.165) && q.source.hasSuffix("live"), "live rate takes precedence")

let provider = RhodeIslandEnergyProvider()
if let html = try? String(contentsOfFile: "\(fixtures)/empowerri-rate-card.html", encoding: .utf8) {
    let p = provider.parse(html: html, today: date(2026, 12, 18), calendar: eastern)
    check(p == RatePeriod(startDay: "2026-10-01", endDay: "2027-03-31", supplyPerKWh: 0.17029), "parses EmpowerRI standard offer row")
} else {
    check(false, "fixture empowerri-rate-card.html readable")
}
let inputOnly = #"<input class="string optional" type="text" value="0.12345" name="rate_card[current_rate]" id="rate_card_current_rate" />"#
check(provider.parse(html: inputOnly, today: date(2026, 7, 1), calendar: eastern)
      == RatePeriod(startDay: "2026-04-01", endDay: "2026-09-30", supplyPerKWh: 0.12345), "falls back to input value + current season window")
check(provider.parse(html: "<html>maintenance</html>", today: Date(), calendar: eastern) == nil, "rejects pages without a rate")

// MARK: Energy ledger
print("Energy ledger")
let ledger = EnergyLedger()
let flatQuote = RateQuote(label: "Flat", symbol: "", supply: 0.15, delivery: 0.05, source: "test", isEstimate: false)
let now = Date()
for i in 0..<3600 {
    ledger.record(wallW: 100, dcW: 90, peakWallW: i == 10 ? 250 : 100, seconds: 1,
                  at: now.addingTimeInterval(Double(i) - 3600), quote: flatQuote)
}
ledger.flush()
let total = ledger.allDays().reduce(0) { $0 + $1.kWh }
let cost = ledger.allDays().reduce(0) { $0 + $1.costUSD }
check(approx(total, 0.1, 1e-9), "100 W for one hour = 0.1 kWh")
check(approx(cost, 0.02, 1e-9), "0.1 kWh × 0.20/kWh = 0.02")
check(ledger.allDays().contains { $0.peakWallW == 250 }, "peak watts recorded")
let logs = (try? FileManager.default.contentsOfDirectory(atPath: AppPaths.minuteLogs.path)) ?? []
check(!logs.isEmpty, "per-minute audit CSV written")
check(FileManager.default.fileExists(atPath: AppPaths.ledger.path), "ledger.json persisted")

// MARK: Report
print("Tax report")
let report = ReportExporter.makeCSV(days: [DayRecord(date: "2026-12-01", wallWh: 2000, costUSD: 10, trackedSeconds: 86400)],
                                    year: 2026, businessUsePercent: 50)
check(report.contains("2026-12-01,24.00,2.0000"), "daily row")
check(report.contains("TOTAL,24.00,2.000,10.00,5.00"), "totals with 50% business use")
check(!report.contains("North Kingstown"), "report has no hard-coded location")

// MARK: Hardware
print("Hardware")
check(SystemInfo.familyName(for: "MacBookPro18,1") == "MacBook Pro", "family name: MacBook Pro")
check(SystemInfo.familyName(for: "Macmini9,1") == "Mac mini", "family name: Mac mini")
check(!SystemInfo.productName.isEmpty, "product name detected (\(SystemInfo.productName))")

let util = UtilizationMonitor()
util.sampleNow()
Thread.sleep(forTimeInterval: 0.5)
let s = util.sampleNow()
check((0...1).contains(s.cpu), "CPU utilization in range (\(Fmt.percent(s.cpu)))")
check(s.cores.count == Int(SystemInfo.sysctlUInt64("hw.logicalcpu") ?? 0), "one bar per logical core (\(s.cores.count))")
check(s.memoryTotalBytes > 0 && s.memoryUsedBytes <= s.memoryTotalBytes, "memory used ≤ total")
check(s.diskReadBps >= 0 && s.netInBps >= 0, "throughput non-negative")

if let smc = SMC() {
    let w = smc.readDouble("PDTR") ?? smc.readDouble("PSTR")
    check(w.map { $0.isFinite && $0 >= 0 } ?? true, "SMC power reads sane (\(w.map { String(format: "%.1f W", $0) } ?? "no power keys"))")
} else {
    print("  – SMC unavailable (virtual machine?) – skipping sensor test")
}

print("\n\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
