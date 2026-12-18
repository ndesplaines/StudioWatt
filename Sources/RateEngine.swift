import Foundation
import Combine

// MARK: - Models

/// A published supply-rate window. Days are inclusive, keyed yyyy-MM-dd in local time.
struct RatePeriod: Codable, Equatable {
    var startDay: String
    var endDay: String
    var supplyPerKWh: Double
    func contains(_ day: String) -> Bool { startDay <= day && day <= endDay }
}

struct LiveRate: Codable, Equatable {
    var providerID: String
    var period: RatePeriod
    var fetchedAt: Date
    var sourceURL: String
}

enum Season: String {
    case winter, summer
    var label: String { self == .winter ? "Winter" : "Summer" }
    var symbol: String { self == .winter ? "snowflake" : "sun.max.fill" }
}

/// The price in effect at one instant.
struct RateQuote: Equatable {
    var label: String       // "Winter", "Peak", "Flat" …
    var symbol: String      // SF Symbol shown in the widget footer
    var supply: Double      // currency / kWh
    var delivery: Double    // currency / kWh, user-entered adder
    var source: String
    var isEstimate: Bool
    var total: Double { supply + delivery }
}

// MARK: - Plans

enum RatePlan {
    static let flat = "flat"
    static let seasonal = "seasonal"
    static let timeOfUse = "tou"
    static func utility(_ id: String) -> String { "utility:" + id }
    static func utilityID(_ plan: String) -> String? {
        plan.hasPrefix("utility:") ? String(plan.dropFirst("utility:".count)) : nil
    }
    static func title(_ plan: String) -> String {
        switch plan {
        case RatePlan.seasonal: return "Seasonal (summer / winter)"
        case RatePlan.timeOfUse: return "Time-of-use (peak / off-peak)"
        case RatePlan.flat: return "Flat rate"
        default: return utilityID(plan).flatMap(UtilityProviders.provider(id:))?.displayName ?? "Flat rate"
        }
    }
}

/// A utility whose current rate can be fetched automatically. Add new utilities by
/// implementing this protocol in Sources/Providers/ and registering in `UtilityProviders.all`.
protocol UtilityRateProvider {
    var id: String { get }
    var displayName: String { get }
    var shortName: String { get }
    var sourceURL: URL { get }
    /// Official historical/current rates used when offline.
    var published: [RatePeriod] { get }
    func season(for date: Date, calendar: Calendar) -> Season
    /// Extract the current rate period from the fetched page, or nil if not found.
    func parse(html: String, today: Date, calendar: Calendar) -> RatePeriod?
}

enum UtilityProviders {
    static let all: [UtilityRateProvider] = [RhodeIslandEnergyProvider()]
    static func provider(id: String) -> UtilityRateProvider? { all.first { $0.id == id } }
}

// MARK: - Pure calculation (unit-tested)

struct RateConfig: Equatable {
    var plan = RatePlan.flat
    var flatRate = 0.17
    var summerRate = 0.11
    var winterRate = 0.18
    var summerStartMonth = 6
    var summerEndMonth = 9
    var peakRate = 0.30
    var offPeakRate = 0.12
    var peakStartHour = 16
    var peakEndHour = 21
    var peakWeekdaysOnly = true
    var deliveryAdder = 0.0

    static func fromPrefs() -> RateConfig {
        RateConfig(plan: Prefs.ratePlan, flatRate: Prefs.flatRate,
                   summerRate: Prefs.summerRate, winterRate: Prefs.winterRate,
                   summerStartMonth: Prefs.summerStartMonth, summerEndMonth: Prefs.summerEndMonth,
                   peakRate: Prefs.peakRate, offPeakRate: Prefs.offPeakRate,
                   peakStartHour: Prefs.peakStartHour, peakEndHour: Prefs.peakEndHour,
                   peakWeekdaysOnly: Prefs.peakWeekdaysOnly, deliveryAdder: Prefs.deliveryAdder)
    }
}

enum RateCalculator {
    /// Inclusive month range that may wrap the year end (e.g. 11 → 3).
    static func month(_ m: Int, isWithin start: Int, _ end: Int) -> Bool {
        start <= end ? (start...end).contains(m) : (m >= start || m <= end)
    }

    /// Half-open hour range [start, end) that may wrap midnight (e.g. 22 → 6).
    static func hour(_ h: Int, isWithin start: Int, _ end: Int) -> Bool {
        if start == end { return false }
        return start < end ? (h >= start && h < end) : (h >= start || h < end)
    }

    static func quote(config c: RateConfig, at date: Date, calendar: Calendar, live: LiveRate?) -> RateQuote {
        switch c.plan {
        case RatePlan.seasonal:
            let summer = month(calendar.component(.month, from: date), isWithin: c.summerStartMonth, c.summerEndMonth)
            let s: Season = summer ? .summer : .winter
            return RateQuote(label: s.label, symbol: s.symbol, supply: summer ? c.summerRate : c.winterRate,
                             delivery: c.deliveryAdder, source: "Seasonal plan", isEstimate: false)

        case RatePlan.timeOfUse:
            let weekday = calendar.component(.weekday, from: date)
            let weekend = weekday == 1 || weekday == 7
            let peak = hour(calendar.component(.hour, from: date), isWithin: c.peakStartHour, c.peakEndHour)
                && !(c.peakWeekdaysOnly && weekend)
            return RateQuote(label: peak ? "Peak" : "Off-peak", symbol: peak ? "flame.fill" : "moon.stars.fill",
                             supply: peak ? c.peakRate : c.offPeakRate, delivery: c.deliveryAdder,
                             source: "Time-of-use plan", isEstimate: false)

        default:
            if let id = RatePlan.utilityID(c.plan), let provider = UtilityProviders.provider(id: id) {
                return utilityQuote(provider, config: c, at: date, calendar: calendar, live: live)
            }
            return RateQuote(label: "Flat", symbol: "bolt.circle.fill", supply: c.flatRate,
                             delivery: c.deliveryAdder, source: "Flat rate", isEstimate: false)
        }
    }

    static func utilityQuote(_ p: UtilityRateProvider, config c: RateConfig, at date: Date,
                             calendar: Calendar, live: LiveRate?) -> RateQuote {
        let day = Clock.dayKey(date, calendar: calendar)
        let season = p.season(for: date, calendar: calendar)
        func q(_ supply: Double, _ origin: String, estimate: Bool = false) -> RateQuote {
            RateQuote(label: season.label, symbol: season.symbol, supply: supply, delivery: c.deliveryAdder,
                      source: "\(p.shortName) · \(origin)", isEstimate: estimate)
        }
        if let live, live.providerID == p.id, live.period.contains(day) {
            return q(live.period.supplyPerKWh, "live")
        }
        if let period = p.published.first(where: { $0.contains(day) }) {
            return q(period.supplyPerKWh, "published")
        }
        // Outside every known window: reuse the most recent rate from the same season.
        let sameSeason = p.published.last { period in
            guard let start = Clock.date(fromDayKey: period.startDay, calendar: calendar) else { return false }
            return p.season(for: start, calendar: calendar) == season
        }
        return q(sameSeason?.supplyPerKWh ?? c.flatRate, "est.", estimate: true)
    }
}

// MARK: - HTML scraping helper

enum Scrape {
    static func firstMatch(_ pattern: String, in s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }
}

// MARK: - Engine (state, caching, network)

final class RateEngine: ObservableObject {
    @Published private(set) var liveRates: [String: LiveRate] = [:]
    @Published private(set) var status = ""
    @Published private(set) var isRefreshing = false
    private var lastAttempt: [String: Date] = [:]

    init() {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        for p in UtilityProviders.all {
            if let data = try? Data(contentsOf: AppPaths.rateCache(providerID: p.id)),
               let live = try? dec.decode(LiveRate.self, from: data) {
                liveRates[p.id] = live
            }
        }
        status = describe()
    }

    var activeProvider: UtilityRateProvider? {
        RatePlan.utilityID(Prefs.ratePlan).flatMap(UtilityProviders.provider(id:))
    }

    func quote(at date: Date) -> RateQuote {
        let config = RateConfig.fromPrefs()
        let live = RatePlan.utilityID(config.plan).flatMap { liveRates[$0] }
        return RateCalculator.quote(config: config, at: date, calendar: Clock.calendar, live: live)
    }

    private func describe() -> String {
        if let p = activeProvider {
            if let live = liveRates[p.id] {
                let t = DateFormatter.localizedString(from: live.fetchedAt, dateStyle: .short, timeStyle: .short)
                return "\(p.shortName) live rate \(Fmt.rate(live.period.supplyPerKWh)) (\(live.period.startDay) → \(live.period.endDay)) · checked \(t)"
            }
            return "\(p.shortName): using published rates until the live rate is fetched."
        }
        return "Using \(RatePlan.title(Prefs.ratePlan)) – no network access needed."
    }

    private func setStatus(_ s: String) { if status != s { status = s } }

    /// Cheap; safe to call on every preference change.
    func refreshIfNeeded() {
        guard let p = activeProvider else {
            if !isRefreshing { setStatus(describe()) }
            return
        }
        let fresh = liveRates[p.id].map { Date().timeIntervalSince($0.fetchedAt) < 6 * 3600 } ?? false
        let triedRecently = lastAttempt[p.id].map { Date().timeIntervalSince($0) < 300 } ?? false
        if !fresh && !triedRecently { refresh() } else if !isRefreshing { setStatus(describe()) }
    }

    func refresh() {
        guard let p = activeProvider else { setStatus(describe()); return }
        guard !isRefreshing else { return }
        isRefreshing = true
        lastAttempt[p.id] = Date()
        var req = URLRequest(url: p.sourceURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15 StudioWatt/1.1",
                     forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, _, error in
            let html = data.flatMap { String(data: $0, encoding: .utf8) }
            let period = html.flatMap { p.parse(html: $0, today: Date(), calendar: Clock.calendar) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isRefreshing = false
                if let period {
                    let live = LiveRate(providerID: p.id, period: period, fetchedAt: Date(), sourceURL: p.sourceURL.absoluteString)
                    self.liveRates[p.id] = live
                    self.persist(live)
                    self.setStatus(self.describe())
                } else {
                    let reason = error?.localizedDescription ?? "rate not found on page"
                    self.setStatus("\(p.shortName) offline (\(reason)) · using published rates")
                }
            }
        }.resume()
    }

    private func persist(_ live: LiveRate) {
        AppPaths.ensure()
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(live).write(to: AppPaths.rateCache(providerID: live.providerID), options: .atomic)
    }
}
