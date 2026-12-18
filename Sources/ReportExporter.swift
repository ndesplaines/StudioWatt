import AppKit
import UniformTypeIdentifiers

/// Produces a CSV substantiating the computer's electricity use for business-expense records.
enum ReportExporter {
    static func export(ledger: EnergyLedger, year: Int?) {
        ledger.flush()
        let days = ledger.allDays().filter { year == nil || $0.date.hasPrefix("\(year!)-") }
        let csv = makeCSV(days: days, year: year, businessUsePercent: Prefs.businessUsePercent)

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = year.map { "StudioWatt-Energy-Report-\($0).csv" } ?? "StudioWatt-Energy-Report-All.csv"
        panel.directoryURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    static func makeCSV(days: [DayRecord], year: Int?, businessUsePercent: Double) -> String {
        let share = min(max(businessUsePercent, 0), 100) / 100
        let plan = RatePlan.title(Prefs.ratePlan)
        let utility = Prefs.utilityName.isEmpty ? plan : "\(Prefs.utilityName) – \(plan)"
        let scope = Prefs.measurementScope
        var method = scope.methodDescription
        if scope == .wall { method += String(format: " (%.0f%%)", Prefs.psuEfficiency * 100) }
        let enabled = PeripheralStore.shared.items.filter(\.enabled)
        let periph = enabled.isEmpty ? "none" : enabled.map { "\($0.name) \(Fmt.watts($0.watts)) W" }.joined(separator: "; ")

        var out: [String] = []
        out.append("# StudioWatt electricity usage report\(year.map { " – tax year \($0)" } ?? "")")
        out.append("# Device: \(SystemInfo.productName) (\(SystemInfo.modelIdentifier)), \(SystemInfo.chip), serial \(SystemInfo.serialNumber)")
        out.append("# Rate: \(utility); currency \(Prefs.currencySymbol)")
        out.append("# Method: \(method), sampled at 1 Hz, trapezoidal integration; peripherals included: \(periph)")
        out.append("# Cost = Σ(kWh × rate in effect at each second + delivery adder). Business use: \(Int(businessUsePercent))%.")
        out.append("# Per-minute audit logs: \(AppPaths.minuteLogs.path)")
        out.append("# Generated: \(Clock.iso.string(from: Date()))")
        out.append("")
        out.append("# ai_kwh / ai_cost: portion attributed to local AI runtimes (process CPU energy + share of GPU/ANE power), included in the totals.")
        out.append("date,tracked_hours,energy_kwh,avg_watts,peak_watts,supply_rate_per_kwh,delivery_rate_per_kwh,cost,business_use_pct,business_cost,ai_kwh,ai_cost")
        for d in days {
            out.append(String(format: "%@,%.2f,%.4f,%.1f,%.1f,%.5f,%.5f,%.4f,%.0f,%.4f,%.4f,%.4f",
                              d.date, d.trackedSeconds / 3600, d.kWh, d.avgWallW, d.peakWallW,
                              d.supplyRate, d.deliveryRate, d.costUSD, businessUsePercent, d.costUSD * share,
                              d.aiKWh, d.aiCostUSD ?? 0))
        }

        out.append("")
        out.append("month,tracked_hours,energy_kwh,cost,business_cost,ai_kwh,ai_cost")
        var months: [String: (h: Double, kwh: Double, cost: Double, aiKWh: Double, aiCost: Double)] = [:]
        for d in days {
            let m = String(d.date.prefix(7))
            let cur = months[m] ?? (0, 0, 0, 0, 0)
            months[m] = (cur.h + d.trackedSeconds / 3600, cur.kwh + d.kWh, cur.cost + d.costUSD,
                         cur.aiKWh + d.aiKWh, cur.aiCost + (d.aiCostUSD ?? 0))
        }
        for m in months.keys.sorted() {
            let v = months[m]!
            out.append(String(format: "%@,%.2f,%.3f,%.2f,%.2f,%.3f,%.2f", m, v.h, v.kwh, v.cost, v.cost * share, v.aiKWh, v.aiCost))
        }
        let kwh = days.reduce(0) { $0 + $1.kWh }
        let cost = days.reduce(0) { $0 + $1.costUSD }
        let hours = days.reduce(0) { $0 + $1.trackedSeconds / 3600 }
        let aiKWh = days.reduce(0) { $0 + $1.aiKWh }
        let aiCost = days.reduce(0) { $0 + ($1.aiCostUSD ?? 0) }
        out.append(String(format: "TOTAL,%.2f,%.3f,%.2f,%.2f,%.3f,%.2f", hours, kwh, cost, cost * share, aiKWh, aiCost))
        return out.joined(separator: "\n") + "\n"
    }
}
