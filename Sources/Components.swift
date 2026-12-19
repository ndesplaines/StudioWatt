import AppKit
import SwiftUI

/// Actions surfaced in each widget's right-click menu (implemented by AppDelegate).
struct WidgetActions {
    var exportYear: () -> Void
    var exportAll: () -> Void
    var openDataFolder: () -> Void
    var refreshRate: () -> Void
    var toggleFloat: () -> Void
    var togglePowerWidget: () -> Void
    var toggleUtilizationWidget: () -> Void
    var toggleAIWidget: () -> Void
    var arrangeWidgets: () -> Void
    var openSettings: () -> Void
    var quit: () -> Void
}

struct WidgetMenu: View {
    let actions: WidgetActions

    var body: some View {
        Button("Export Tax Report – This Year…", action: actions.exportYear)
        Button("Export Tax Report – All Data…", action: actions.exportAll)
        Button("Open Data Folder", action: actions.openDataFolder)
        Divider()
        Button("Refresh Utility Rate", action: actions.refreshRate)
        Button(Prefs.showPowerWidget ? "Hide Power Widget" : "Show Power Widget", action: actions.togglePowerWidget)
        Button(Prefs.showUtilizationWidget ? "Hide Utilization Widget" : "Show Utilization Widget", action: actions.toggleUtilizationWidget)
        Button(Prefs.showAIWidget ? "Hide Local AI Widget" : "Show Local AI Widget", action: actions.toggleAIWidget)
        Button(Prefs.floatOnTop ? "Send Widgets to Desktop Layer" : "Float Widgets Above Windows", action: actions.toggleFloat)
        Button("Arrange Widgets in a Column", action: actions.arrangeWidgets)
        Button("Settings…", action: actions.openSettings)
        Divider()
        Button("Quit StudioWatt", action: actions.quit)
    }
}

struct WidgetHeader: View {
    let symbol: String
    let gradient: [Color]
    let title: String
    let subtitle: String
    let badge: String
    let badgeColor: Color

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(LinearGradient(colors: gradient, startPoint: .top, endPoint: .bottom))
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Circle()
                .fill(badgeColor)
                .frame(width: 6, height: 6)
                .shadow(color: badgeColor.opacity(0.8), radius: 3)
            Text(badge)
                .font(.system(size: 9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

struct StatTile: View {
    let title: String
    let primary: String
    let secondary: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(primary)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(secondary)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5))
    }
}

/// Auto-scaling area sparkline (power history).
struct Sparkline: View {
    let values: [Double]
    let capacity: Int
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let pts = points(in: geo.size)
            if pts.count > 1 {
                ZStack {
                    Path { p in
                        p.move(to: CGPoint(x: pts[0].x, y: geo.size.height))
                        p.addLines(pts)
                        p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: geo.size.height))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [tint.opacity(0.35), tint.opacity(0.0)], startPoint: .top, endPoint: .bottom))
                    Path { p in p.addLines(pts) }
                        .stroke(tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    Circle().fill(tint).frame(width: 5, height: 5).position(pts[pts.count - 1])
                }
            } else {
                Text("Collecting samples…")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func points(in size: CGSize) -> [CGPoint] {
        guard values.count > 1, size.width > 0 else { return [] }
        let lo = values.min() ?? 0, hi = values.max() ?? 1
        let span = max(hi - lo, max(hi * 0.1, 2))
        let floor = lo - span * 0.15, ceil = hi + span * 0.25
        let step = size.width / CGFloat(max(capacity - 1, 1))
        let offset = capacity - values.count
        return values.enumerated().map { i, v in
            CGPoint(x: CGFloat(offset + i) * step, y: size.height * CGFloat(1 - (v - floor) / (ceil - floor)))
        }
    }
}

/// Fixed 0…1 multi-series line chart (utilization history).
struct UtilizationChart: View {
    let series: [(values: [Double], tint: Color)]
    let capacity: Int

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach([0.25, 0.5, 0.75], id: \.self) { f in
                    Path { p in
                        let y = geo.size.height * CGFloat(1 - f)
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: geo.size.width, y: y))
                    }
                    .stroke(Color.primary.opacity(0.07), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                }
                ForEach(series.indices, id: \.self) { i in
                    let pts = points(series[i].values, in: geo.size)
                    if pts.count > 1 {
                        Path { p in
                            p.move(to: CGPoint(x: pts[0].x, y: geo.size.height))
                            p.addLines(pts)
                            p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: geo.size.height))
                            p.closeSubpath()
                        }
                        .fill(LinearGradient(colors: [series[i].tint.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom))
                        Path { p in p.addLines(pts) }
                            .stroke(series[i].tint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    }
                }
            }
        }
    }

    private func points(_ values: [Double], in size: CGSize) -> [CGPoint] {
        guard values.count > 1 else { return [] }
        let step = size.width / CGFloat(max(capacity - 1, 1))
        let offset = capacity - values.count
        return values.enumerated().map { i, v in
            CGPoint(x: CGFloat(offset + i) * step, y: size.height * CGFloat(1 - min(max(v, 0), 1)))
        }
    }
}

/// Circular gauge drawn as a gradient arc.
struct RingGauge: View {
    let value: Double?
    let title: String
    let caption: String
    let tint: Color

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.10), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: CGFloat(min(max(value ?? 0, 0), 1)))
                    .stroke(AngularGradient(colors: [tint.opacity(0.55), tint], center: .center),
                            style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.smooth(duration: 0.6), value: value ?? 0)
                VStack(spacing: 0) {
                    Text(value.map(Fmt.percent) ?? "—")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: value ?? 0))
                    Text(title)
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 68, height: 68)
            Text(caption)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Per-core activity bars.
struct CoreBars: View {
    let values: [Double]

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(values.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(LoadColor.of(values[i]).gradient)
                    .frame(height: max(2, 20 * CGFloat(min(max(values[i], 0), 1))))
                    .frame(maxWidth: .infinity)
                    .animation(.smooth(duration: 0.5), value: values[i])
            }
        }
        .frame(height: 20, alignment: .bottom)
    }
}

// MARK: - Clipboard & small controls

enum Clipboard {
    /// Copies text. Secrets are marked concealed (clipboard managers skip them) and cleared after 90 s
    /// if nothing else was copied meanwhile.
    static func copy(_ text: String, secret: Bool) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        guard secret else { return }
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        let stamp = pb.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) {
            if NSPasteboard.general.changeCount == stamp { NSPasteboard.general.clearContents() }
        }
    }
}

struct CopyButton: View {
    let value: String
    var secret = false
    var title: String?
    @State private var copied = false

    var body: some View {
        Button {
            Clipboard.copy(value, secret: secret)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                if let title { Text(copied ? "Copied" : title) }
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(copied ? Color.green : Color.secondary)
            .padding(.horizontal, title == nil ? 3 : 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.primary.opacity(title == nil ? 0 : 0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(secret ? "Copy (cleared from the clipboard after 90 s)" : "Copy")
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

enum LoadColor {
    static func of(_ fraction: Double) -> Color {
        switch fraction {
        case ..<0.5: return .mint
        case ..<0.75: return .yellow
        case ..<0.9: return .orange
        default: return .red
        }
    }
}
