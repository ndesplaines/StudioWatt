import Foundation
import Combine

struct PowerReading: Equatable {
    var dcW: Double?          // SMC PDTR – DC input to the logic board
    var systemW: Double?      // SMC PSTR – system rails total
    var meteredW: Double      // what is billed: chosen scope + enabled peripherals
    var peripheralsW: Double
    var scope: MeasurementScope
    var onBattery: Bool       // laptops: running from battery, not drawing from the outlet
}

/// Samples SMC power once per second, integrates energy with the trapezoidal rule,
/// and prices every second at the electricity rate in effect at that instant.
final class PowerMonitor: ObservableObject {
    static let historyLength = 180                      // 3 minutes of 1 Hz samples
    static let maxIntegrationGap: TimeInterval = 15     // larger gaps = sleep/suspend, not billed

    @Published private(set) var reading: PowerReading?
    @Published private(set) var history: [Double] = []
    @Published private(set) var today: DayRecord
    @Published private(set) var month = PeriodTotals()
    @Published private(set) var projectedMonthCost: Double = 0
    @Published private(set) var quote: RateQuote
    @Published private(set) var sensorAvailable: Bool

    let rates: RateEngine
    let ledger: EnergyLedger
    private let smc = SMC()
    private var timer: Timer?
    private var last: (date: Date, meteredW: Double, dcW: Double)?
    private var lastSave = Date()

    init(rates: RateEngine, ledger: EnergyLedger) {
        self.rates = rates
        self.ledger = ledger
        let now = Date()
        self.today = ledger.day(for: now)
        self.quote = rates.quote(at: now)
        self.sensorAvailable = smc != nil
    }

    func start() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    /// Before sleep / termination: close the integration window and persist.
    func suspend() {
        last = nil
        ledger.flush()
    }

    func resume() { last = nil }

    private static func valid(_ v: Double?) -> Double? {
        guard let v, v.isFinite, v >= 0, v < 3000 else { return nil }
        return v
    }

    private func tick() {
        let now = Date()
        quote = rates.quote(at: now)

        let dc = Self.valid(smc?.readDouble("PDTR"))
        let sys = Self.valid(smc?.readDouble("PSTR"))
        let scope = Prefs.measurementScope
        let base: Double?
        switch scope {
        case .wall: base = (dc ?? sys).map { $0 / Prefs.psuEfficiency }
        case .dcInput: base = dc ?? sys
        case .system: base = sys ?? dc
        }
        guard let base else {
            sensorAvailable = false
            last = nil
            return
        }
        sensorAvailable = true

        let peripherals = PeripheralStore.shared.enabledWatts
        let metered = base + peripherals
        let onBattery = SystemInfo.isLaptop && (dc ?? 0) < 0.5 && (sys ?? 0) > 1
        reading = PowerReading(dcW: dc, systemW: sys, meteredW: metered, peripheralsW: peripherals,
                               scope: scope, onBattery: onBattery)

        history.append(metered)
        if history.count > Self.historyLength { history.removeFirst(history.count - Self.historyLength) }

        if let last {
            let dt = now.timeIntervalSince(last.date)
            if dt > 0, dt <= Self.maxIntegrationGap {
                ledger.record(wallW: (last.meteredW + metered) / 2,
                              dcW: (last.dcW + (dc ?? 0)) / 2,
                              peakWallW: metered, seconds: dt, at: now, quote: quote)
            }
        }
        last = (now, metered, dc ?? 0)

        today = ledger.day(for: now)
        month = ledger.totals(forMonthOf: now)
        projectedMonthCost = projection(now: now, currentW: metered)

        if now.timeIntervalSince(lastSave) >= 60 {
            ledger.save()
            lastSave = now
        }
    }

    /// Month-to-date cost + remaining hours × average draw × observed on-time duty cycle.
    private func projection(now: Date, currentW: Double) -> Double {
        guard let interval = Clock.calendar.dateInterval(of: .month, for: now) else { return month.costUSD }
        let remainingHours = max(interval.end.timeIntervalSince(now), 0) / 3600
        let avgW = month.trackedSeconds >= 60 ? month.avgWallW : currentW
        var duty = 1.0
        if month.trackedSeconds >= 3600, let first = month.firstSampleAt {
            let observed = max(now.timeIntervalSince(max(first, interval.start)), 1)
            duty = min(1, month.trackedSeconds / observed)
        }
        return month.costUSD + avgW * duty * remainingHours / 1000 * quote.total
    }
}
