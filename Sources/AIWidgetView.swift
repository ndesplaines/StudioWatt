import SwiftUI

struct AIWidgetView: View {
    @ObservedObject var monitor: AIMonitor
    @ObservedObject var power: PowerMonitor
    let actions: WidgetActions

    private var servers: [AIServer] { monitor.servers }
    private var generating: Bool { servers.contains { $0.status == .generating } }
    private var totalW: Double { power.reading?.meteredW ?? 0 }
    private var share: Double { totalW > 0 ? min(monitor.aiWatts / totalW, 1) : 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WidgetHeader(symbol: "brain.head.profile", gradient: [.pink, .purple],
                         title: "Local AI", subtitle: subtitle,
                         badge: generating ? "GENERATING" : (servers.isEmpty ? "NONE" : "IDLE"),
                         badgeColor: generating ? .purple : (servers.isEmpty ? .gray : .green))
            hero
            chart.frame(height: 30)
            serverArea.frame(height: 128, alignment: .top)
            HStack(spacing: 8) {
                StatTile(title: "AI Memory", primary: Fmt.gigabytes(aiMemory),
                         secondary: "of \(Fmt.gigabytes(SystemInfo.memoryBytes))")
                StatTile(title: "Today AI", primary: Fmt.kWh(monitor.today.aiKWh),
                         secondary: Fmt.money(monitor.today.aiCostUSD ?? 0))
                StatTile(title: "Engines", primary: "GPU \(monitor.gpuPowerW.map { Fmt.watts($0) } ?? "—") W",
                         secondary: "ANE \(monitor.anePowerW.map { Fmt.watts($0) } ?? "—") W")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(width: 360)
        .contextMenu { WidgetMenu(actions: actions) }
    }

    private var aiMemory: UInt64 { servers.reduce(0) { $0 + $1.memoryBytes } }

    private var subtitle: String {
        guard !servers.isEmpty else { return SystemInfo.chipShort }
        let kinds = Array(Set(servers.map(\.kind.displayName))).sorted().joined(separator: ", ")
        return "\(servers.count) \(servers.count == 1 ? "server" : "servers") · \(kinds)"
    }

    private var hero: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(Fmt.tokensPerSecond(monitor.tokensPerSecond))
                .font(.system(size: 40, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: monitor.tokensPerSecond))
                .animation(.snappy(duration: 0.35), value: monitor.tokensPerSecond)
            Text("tok/s")
                .font(.system(size: 16, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text("\(Fmt.watts(monitor.aiWatts)) W · \(Fmt.money(monitor.aiWatts / 1000 * monitor.quote.total, digits: 3))/hr")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("\(Fmt.percent(share)) of \(SystemInfo.deviceName) power")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder private var chart: some View {
        let showTokens = (monitor.tokensHistory.max() ?? 0) > 0
        Sparkline(values: showTokens ? monitor.tokensHistory : monitor.wattsHistory,
                  capacity: AIMonitor.historyLength, tint: .purple)
            .overlay(alignment: .topLeading) {
                Text(showTokens ? "TOK/S · 2 MIN" : "AI WATTS · 2 MIN")
                    .font(.system(size: 8, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
            }
    }

    @ViewBuilder private var serverArea: some View {
        if servers.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "sparkles").font(.system(size: 20)).foregroundStyle(.secondary)
                Text("No local AI models running").font(.system(size: 12, weight: .semibold))
                Text("Watching for llama.cpp, Ollama, LM Studio, MLX, vLLM, KoboldCpp, LocalAI, GPT4All, exo, Whisper, ComfyUI, Draw Things and DiffusionBee.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
        } else {
            VStack(spacing: 8) {
                ForEach(Array(servers.prefix(2).enumerated()), id: \.element.id) { index, server in
                    AIServerCard(server: server, more: index == 1 ? servers.count - 2 : 0)
                }
                if servers.count == 1 { shareCard }
            }
        }
    }

    private var shareCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("AI SHARE OF \(SystemInfo.deviceName.uppercased()) POWER")
                    .font(.system(size: 9, weight: .bold)).tracking(0.6).foregroundStyle(.secondary)
                Spacer()
                Text("\(Fmt.watts(monitor.aiWatts)) of \(Fmt.watts(totalW)) W")
                    .font(.system(size: 10, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    Capsule()
                        .fill(LinearGradient(colors: [.pink, .purple], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(4, geo.size.width * CGFloat(share)))
                        .animation(.smooth(duration: 0.6), value: share)
                }
            }
            .frame(height: 6)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

struct AIServerCard: View {
    let server: AIServer
    let more: Int

    private var statusColor: Color {
        switch server.status {
        case .generating: return .purple
        case .idle: return .green
        case .noModel: return .gray
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle().fill(statusColor).frame(width: 6, height: 6)
                    .shadow(color: statusColor.opacity(0.8), radius: server.status == .generating ? 3 : 0)
                Text(server.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Text(server.kind.displayName)
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.purple.opacity(0.18)))
            }
            Text(statusLine)
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(metricsLine)
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5))
    }

    private var statusLine: String {
        var parts = [server.status.label]
        if let tps = server.tokensPerSecond, tps > 0 { parts.append("\(Fmt.tokensPerSecond(tps)) tok/s") }
        if let p = server.promptTokensPerSecond, p > 0 { parts.append("prompt \(Fmt.tokensPerSecond(p)) tok/s") }
        if let busy = server.slotsBusy, let total = server.slotsTotal { parts.append("\(busy)/\(total) slots") }
        if let total = server.generatedTokens, total > 0 { parts.append("\(Fmt.compact(total)) tok total") }
        if server.apiReachable == false { parts.append("API n/a") }
        if more > 0 { parts.append("+\(more) more") }
        return parts.joined(separator: " · ")
    }

    private var metricsLine: String {
        var parts = ["GPU \(Fmt.percent(server.gpuFraction))", "CPU \(Fmt.percent(server.cpuFraction))",
                     Fmt.gigabytes(server.memoryBytes)]
        if let ctx = server.contextLength { parts.append("ctx \(Fmt.count(ctx))") }
        if let port = server.port { parts.append(":\(port)") }
        parts.append("\(Fmt.watts(server.watts)) W")
        return parts.joined(separator: " · ")
    }
}
