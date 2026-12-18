import SwiftUI

struct UtilizationWidgetView: View {
    @ObservedObject var monitor: UtilizationMonitor
    let actions: WidgetActions

    private var s: UtilizationSnapshot { monitor.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WidgetHeader(symbol: "cpu.fill", gradient: [.cyan, .blue],
                         title: "Utilization", subtitle: "\(SystemInfo.deviceName) · \(SystemInfo.chipShort)",
                         badge: thermal.label, badgeColor: thermal.color)

            HStack(spacing: 4) {
                RingGauge(value: s.cpu, title: "CPU", caption: coresCaption, tint: LoadColor.of(s.cpu))
                RingGauge(value: s.gpu, title: "GPU", caption: s.gpuTempC.map { tempString($0) } ?? "GPU", tint: s.gpu.map(LoadColor.of) ?? .gray)
                RingGauge(value: s.memoryFraction, title: "MEM",
                          caption: "\(Fmt.gigabytes(s.memoryUsedBytes)) / \(Fmt.gigabytes(s.memoryTotalBytes))",
                          tint: pressureColor)
            }

            CoreBars(values: s.cores)

            UtilizationChart(series: [(monitor.cpuHistory, .cyan), (monitor.gpuHistory, .purple)],
                             capacity: UtilizationMonitor.historyLength)
                .frame(height: 34)
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 8) {
                        legend("CPU", .cyan)
                        legend("GPU", .purple)
                    }
                }

            HStack(spacing: 8) {
                StatTile(title: "Disk", primary: "R \(Fmt.bytesPerSecond(s.diskReadBps))",
                         secondary: "W \(Fmt.bytesPerSecond(s.diskWriteBps))")
                StatTile(title: "Network", primary: "↓ \(Fmt.bytesPerSecond(s.netInBps))",
                         secondary: "↑ \(Fmt.bytesPerSecond(s.netOutBps))")
                StatTile(title: "Thermals", primary: s.cpuTempC.map { "CPU \(tempString($0))" } ?? "CPU —",
                         secondary: s.fanRPM.map { String(format: "%.0f rpm", $0) } ?? (s.gpuTempC.map { "GPU \(tempString($0))" } ?? "fanless"))
            }

            HStack(spacing: 5) {
                Image(systemName: "memorychip")
                Text("Pressure \(Fmt.percent(s.memoryPressure)) · swap \(Fmt.bytes(Double(s.swapUsedBytes)))")
                Spacer(minLength: 4)
                Text(String(format: "load %.2f", s.load1))
            }
            .font(.system(size: 10, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(width: 360)
        .contextMenu { WidgetMenu(actions: actions) }
    }

    private var coresCaption: String {
        let p = SystemInfo.performanceCores, e = SystemInfo.efficiencyCores
        if p > 0 && e > 0 { return "\(p)P + \(e)E cores" }
        return "\(s.cores.count) cores"
    }

    private var pressureColor: Color {
        switch s.memoryPressure {
        case ..<0.6: return .green
        case ..<0.85: return .yellow
        default: return .red
        }
    }

    private var thermal: (label: String, color: Color) {
        switch s.thermalState {
        case .nominal: return ("NOMINAL", .green)
        case .fair: return ("FAIR", .yellow)
        case .serious: return ("SERIOUS", .orange)
        case .critical: return ("CRITICAL", .red)
        @unknown default: return ("—", .gray)
        }
    }

    private func tempString(_ c: Double) -> String { String(format: "%.0f°C", c) }

    private func legend(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(text).font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
        }
    }
}
