import SwiftUI

struct PowerWidgetView: View {
    @ObservedObject var monitor: PowerMonitor
    @ObservedObject var rates: RateEngine
    let actions: WidgetActions

    private var watts: Double { monitor.reading?.meteredW ?? 0 }

    private var loadTint: Color {
        switch watts {
        case ..<60: return .mint
        case ..<150: return .yellow
        case ..<280: return .orange
        default: return .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WidgetHeader(symbol: "bolt.fill", gradient: [.yellow, .orange],
                         title: SystemInfo.deviceName, subtitle: SystemInfo.chipShort,
                         badge: badge, badgeColor: monitor.sensorAvailable ? .green : .red)
            hero
            Sparkline(values: monitor.history, capacity: PowerMonitor.historyLength, tint: loadTint)
                .frame(height: 38)
            HStack(spacing: 8) {
                StatTile(title: "Today", primary: Fmt.kWh(monitor.today.kWh), secondary: Fmt.money(monitor.today.costUSD))
                StatTile(title: monthTitle, primary: Fmt.kWh(monitor.month.kWh), secondary: Fmt.money(monitor.month.costUSD))
                StatTile(title: "Projected", primary: Fmt.money(monitor.projectedMonthCost), secondary: "by month end")
            }
            footer
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(width: 360)
        .contextMenu { WidgetMenu(actions: actions) }
    }

    private var badge: String {
        guard monitor.sensorAvailable else { return "NO SENSOR" }
        return monitor.reading?.onBattery == true ? "ON BATTERY" : "LIVE"
    }

    private var hero: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(Fmt.watts(watts))
                .font(.system(size: 46, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: watts))
                .animation(.snappy(duration: 0.35), value: watts)
            Text("W")
                .font(.system(size: 20, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text("\(Fmt.money(watts / 1000 * monitor.quote.total, digits: 3))/hr")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(detailLine)
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var detailLine: String {
        guard let r = monitor.reading else { return "waiting for SMC…" }
        var parts = [r.scope.shortLabel]
        if let dc = r.dcW { parts.append("DC \(Fmt.watts(dc)) W") }
        if let sys = r.systemW { parts.append("SoC \(Fmt.watts(sys)) W") }
        if r.peripheralsW > 0 { parts.append("+\(Fmt.watts(r.peripheralsW)) W ext") }
        return parts.joined(separator: " · ")
    }

    private var monthTitle: String {
        let f = DateFormatter()
        f.dateFormat = "LLLL"
        return f.string(from: Date())
    }

    private var footer: some View {
        let q = monitor.quote
        return HStack(spacing: 5) {
            Image(systemName: q.symbol)
                .foregroundStyle(q.symbol == "snowflake" ? Color.cyan : Color.yellow)
            Text(rateLine(q)).lineLimit(1)
            Spacer(minLength: 4)
            Text(q.source).lineLimit(1)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.secondary)
        .help(rates.status)
    }

    private func rateLine(_ q: RateQuote) -> String {
        var s = "\(q.label) · \(Fmt.rate(q.supply))"
        if q.delivery > 0 { s += " + \(Fmt.rate(q.delivery))" }
        return s + "/kWh"
    }
}
