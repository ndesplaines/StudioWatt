import Foundation

/// Rhode Island Energy (The Narragansett Electric Co.) – Residential A-16 Last Resort Service.
///
/// Live source: RI Division of Public Utilities & Carriers "EmpowerRI" rate card, which lists
/// RI Energy's "Standard Offer (Default Rate)" and its contract term.
/// Published fallback: RI Energy "Last Resort Service (LRS) Rates for All Customers" and
/// R.I.P.U.C. Tariff No. 2096 Summary of Rates (Docket 26-27-EL). Residential LRS changes
/// every April 1 (summer) and October 1 (winter). Values are total commodity charge, supply only.
struct RhodeIslandEnergyProvider: UtilityRateProvider {
    let id = "ri-energy"
    let displayName = "Rhode Island Energy – Residential A-16 (US-RI)"
    let shortName = "RI Energy"
    let sourceURL = URL(string: "https://www.ri.gov/app/dpuc/empowerri/rate_card")!

    let published: [RatePeriod] = [
        RatePeriod(startDay: "2024-04-01", endDay: "2024-09-30", supplyPerKWh: 0.10377),
        RatePeriod(startDay: "2024-10-01", endDay: "2025-03-31", supplyPerKWh: 0.16387),
        RatePeriod(startDay: "2025-04-01", endDay: "2025-09-30", supplyPerKWh: 0.10068),
        RatePeriod(startDay: "2025-10-01", endDay: "2026-03-31", supplyPerKWh: 0.14770),
        RatePeriod(startDay: "2026-04-01", endDay: "2026-09-30", supplyPerKWh: 0.11092),
        RatePeriod(startDay: "2026-10-01", endDay: "2027-03-31", supplyPerKWh: 0.17029),
    ]

    func season(for date: Date, calendar: Calendar) -> Season {
        (4...9).contains(calendar.component(.month, from: date)) ? .summer : .winter
    }

    func parse(html: String, today: Date, calendar: Calendar) -> RatePeriod? {
        let section: String = {
            guard let r = html.range(of: "Standard Offer (Default Rate)") else { return html }
            let end = html.index(r.upperBound, offsetBy: 4000, limitedBy: html.endIndex) ?? html.endIndex
            return String(html[r.upperBound..<end])
        }()

        var rate: Double?
        if let m = Scrape.firstMatch(#"([0-9]+\.[0-9]+)\s*(?:¢|&cent;|&#162;)"#, in: section), let cents = Double(m[1]) {
            rate = cents / 100
        } else if let tag = Scrape.firstMatch(#"<input[^>]*rate_card_current_rate[^>]*>"#, in: html),
                  let v = Scrape.firstMatch(#"value="([0-9.]+)""#, in: tag[0]), let dollars = Double(v[1]) {
            rate = dollars
        }
        guard let supply = rate, (0.03...0.60).contains(supply) else { return nil }

        if let m = Scrape.firstMatch(#"(\d{2})/(\d{2})/(\d{4})\s*-\s*(?:</b>\s*<b>)?\s*(\d{2})/(\d{2})/(\d{4})"#, in: section) {
            return RatePeriod(startDay: "\(m[3])-\(m[1])-\(m[2])", endDay: "\(m[6])-\(m[4])-\(m[5])", supplyPerKWh: supply)
        }
        // No term printed: assume the current semi-annual window.
        let y = calendar.component(.year, from: today), mo = calendar.component(.month, from: today)
        if (4...9).contains(mo) {
            return RatePeriod(startDay: "\(y)-04-01", endDay: "\(y)-09-30", supplyPerKWh: supply)
        }
        let startYear = mo >= 10 ? y : y - 1
        return RatePeriod(startDay: "\(startYear)-10-01", endDay: "\(startYear + 1)-03-31", supplyPerKWh: supply)
    }
}
