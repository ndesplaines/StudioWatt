import AppKit
import SwiftUI

struct AIWidgetView: View {
    @ObservedObject var monitor: AIMonitor
    @ObservedObject var power: PowerMonitor
    @ObservedObject var control: ModelController
    @ObservedObject var share: ShareController
    let actions: WidgetActions

    @AppStorage("apiPanelMode") private var mode = "local"
    @State private var revealed = false
    @State private var revealToken = 0

    private var rows: [AIRow] { control.rows }
    private var servers: [AIServer] { monitor.servers }
    private var generating: Bool { servers.contains { $0.status == .generating } }
    private var totalW: Double { power.reading?.meteredW ?? 0 }
    private var share_: Double { totalW > 0 ? min(monitor.aiWatts / totalW, 1) : 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WidgetHeader(symbol: "brain.head.profile", gradient: [.pink, .purple],
                         title: "Local AI", subtitle: subtitle,
                         badge: generating ? "GENERATING" : (servers.isEmpty ? (rows.isEmpty ? "NONE" : "ASLEEP") : "IDLE"),
                         badgeColor: generating ? .purple : (servers.isEmpty ? .gray : .green))
            hero
            chart.frame(height: 26)
            rowsArea.frame(height: 124, alignment: .top)
            apiPanel
            HStack(spacing: 8) {
                StatTile(title: "AI Memory", primary: Fmt.gigabytes(servers.reduce(0) { $0 + $1.memoryBytes }),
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

    private var subtitle: String {
        var parts: [String] = []
        if !servers.isEmpty {
            let kinds = Array(Set(servers.map(\.kind.displayName))).sorted().joined(separator: ", ")
            parts.append("\(servers.count) \(servers.count == 1 ? "server" : "servers") · \(kinds)")
        } else {
            parts.append(SystemInfo.chipShort)
        }
        if share.isSharing { parts.append("shared") }
        return parts.joined(separator: " · ")
    }

    // MARK: Hero & chart

    private var hero: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(Fmt.tokensPerSecond(monitor.tokensPerSecond))
                .font(.system(size: 36, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: monitor.tokensPerSecond))
                .animation(.snappy(duration: 0.35), value: monitor.tokensPerSecond)
            Text("tok/s")
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text("\(Fmt.watts(monitor.aiWatts)) W · \(Fmt.money(monitor.aiWatts / 1000 * monitor.quote.total, digits: 3))/hr")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("\(Fmt.percent(share_)) of \(SystemInfo.deviceName) power")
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

    // MARK: Model rows

    @ViewBuilder private var rowsArea: some View {
        if rows.isEmpty {
            VStack(spacing: 5) {
                Image(systemName: "sparkles").font(.system(size: 18)).foregroundStyle(.secondary)
                Text("No local AI models").font(.system(size: 12, weight: .semibold))
                Text("Start llama.cpp, Ollama, LM Studio, MLX, vLLM… or add a model under Settings → Model controls to wake it from here.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 8) {
                    ForEach(rows) { row in
                        AIRowCard(row: row, selected: row.id == control.selectedRow?.id,
                                  onSelect: { control.selectedRowID = row.id },
                                  onPower: { control.toggle(row) })
                    }
                }
            }
        }
    }

    // MARK: API panel

    private var isNetwork: Bool { mode == "network" }

    @ViewBuilder private var apiPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("API").font(.system(size: 9, weight: .bold)).tracking(0.6).foregroundStyle(.secondary)
                Text(access?.model ?? "—")
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Picker("", selection: $mode) {
                    Text("Local").tag("local")
                    Text("Network").tag("network")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)
                .frame(width: 128)
                .onChange(of: mode) { hideKey() }
            }

            if let access, let row = control.selectedRow {
                let url = isNetwork ? (share.primaryURL ?? share.hostnameURL) : access.baseURL
                let key: String? = isNetwork ? share.networkKey : access.key
                credentialRow("URL", url, secret: false, dimmed: isNetwork && !share.isSharing)
                    .help(isNetwork ? "Also reachable as \(share.hostnameURL)" : access.baseURL)
                credentialRow("KEY", key, secret: true, dimmed: isNetwork && !share.isSharing,
                              placeholder: "none required – any value works")
                HStack(spacing: 6) {
                    if isNetwork {
                        Toggle("", isOn: Binding(get: { share.isSharing }, set: { share.setSharing($0) }))
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .labelsHidden()
                            .help("Share this model with devices on your network")
                        Text(shareStatus)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .help(shareHelp)
                        Spacer(minLength: 2)
                        IconButton(symbol: "arrow.triangle.2.circlepath", help: "Rotate the network key (disconnects everyone using the old one)") { rotateKey() }
                    } else {
                        Text(row.isAwake ? access.keyNote : "asleep – press ⏻ to wake it")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                    }
                    CopyButton(value: ModelControlLogic.envSnippet(access, keyOverride: key ?? (isNetwork ? nil : access.key),
                                                                  baseOverride: url),
                               secret: key != nil, title: "Copy env")
                        .help("Copies OPENAI_BASE_URL, OPENAI_API_KEY and OPENAI_MODEL for Warp, Hermes or any OpenAI-compatible tool")
                }
            } else {
                Text("Wake or start a model to get its endpoint and key.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 58, alignment: .center)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5))
    }

    private var access: APIAccess? { control.selectedRow.flatMap(ModelControlLogic.access(for:)) }

    private var shareStatus: String {
        guard share.isSharing else { return share.status == "Off" ? "Not shared" : share.status }
        var s = "\(share.stats.recentDevices) \(share.stats.recentDevices == 1 ? "device" : "devices") · \(share.stats.requests) req"
        if !share.upstreamAvailable { s += " · model asleep" }
        return s
    }

    private var shareHelp: String {
        var lines = ["Devices on your network (and Tailscale) can call this model with the network key.",
                     "Only /v1 endpoints are exposed; your local key is never shared."]
        if share.firewallEnabled { lines.append("macOS Firewall is on – allow incoming connections for StudioWatt if asked.") }
        if share.stats.rejected > 0 { lines.append("\(share.stats.rejected) request(s) rejected (bad key or non-local address).") }
        return lines.joined(separator: "\n")
    }

    private func credentialRow(_ label: String, _ value: String?, secret: Bool, dimmed: Bool, placeholder: String = "") -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .leading)
            Text(display(value, secret: secret, placeholder: placeholder))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .opacity(dimmed ? 0.45 : 1)
            Spacer(minLength: 4)
            if let value {
                if secret {
                    IconButton(symbol: revealed ? "eye.slash" : "eye", help: revealed ? "Hide key" : "Show key (hides again after 20 s)") { toggleReveal() }
                }
                CopyButton(value: value, secret: secret)
            }
        }
    }

    private func display(_ value: String?, secret: Bool, placeholder: String) -> String {
        guard let value else { return placeholder }
        return secret && !revealed ? String(repeating: "•", count: 22) : value
    }

    private func toggleReveal() {
        revealed.toggle()
        revealToken += 1
        let token = revealToken
        if revealed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                if revealToken == token { revealed = false }
            }
        }
    }

    private func hideKey() {
        revealed = false
        revealToken += 1
    }

    private func rotateKey() {
        let alert = NSAlert()
        alert.messageText = "Rotate the network key?"
        alert.informativeText = "Everyone using the current key (for example your cofounder's laptop) loses access until you send them the new one."
        alert.addButton(withTitle: "Rotate Key")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            share.rotateKey()
            hideKey()
        }
    }
}

// MARK: - Row card

struct AIRowCard: View {
    let row: AIRow
    let selected: Bool
    let onSelect: () -> Void
    let onPower: () -> Void

    private var transitioning: Bool {
        switch row.state {
        case .waking, .sleeping: return true
        default: return false
        }
    }

    private var statusColor: Color {
        if transitioning { return .orange }
        if case .failed = row.state { return .red }
        guard let s = row.server else { return .gray }
        switch s.status {
        case .generating: return .purple
        case .idle: return .green
        case .noModel: return .gray
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle().fill(statusColor).frame(width: 6, height: 6)
                    .shadow(color: statusColor.opacity(0.8), radius: row.server?.status == .generating ? 3 : 0)
                Text(row.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Text(row.server?.kind.displayName ?? row.profile?.kind.badge ?? "")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.purple.opacity(0.18)))
                if row.canControl { powerButton }
            }
            Text(statusLine)
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(statusIsError ? Color.red : Color.secondary)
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
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(selected ? 0.10 : 0.06)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(selected ? Color.purple.opacity(0.7) : Color.white.opacity(0.10), lineWidth: selected ? 1 : 0.5))
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }

    private var powerButton: some View {
        Button(action: onPower) {
            ZStack {
                if transitioning {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "power").font(.system(size: 10, weight: .bold))
                }
            }
            .frame(width: 22, height: 22)
            .background(Circle().fill(row.isAwake ? Color.green.opacity(0.25) : Color.primary.opacity(0.12)))
            .foregroundStyle(row.isAwake ? Color.green : Color.secondary)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(transitioning)
        .help(row.isAwake ? "Put this model to sleep (frees its memory)" : "Wake this model")
    }

    private var statusIsError: Bool {
        if case .failed = row.state { return true }
        return false
    }

    private var statusLine: String {
        switch row.state {
        case .waking(let since): return "waking… \(Int(Date().timeIntervalSince(since))) s"
        case .sleeping: return "going to sleep…"
        case .failed(let message): return "failed: \(message)"
        case .ready: break
        }
        guard let s = row.server else { return "asleep · press ⏻ to wake" }
        var parts = [s.status.label]
        if let tps = s.tokensPerSecond, tps > 0 { parts.append("\(Fmt.tokensPerSecond(tps)) tok/s") }
        if let p = s.promptTokensPerSecond, p > 0 { parts.append("prompt \(Fmt.tokensPerSecond(p)) tok/s") }
        if let busy = s.slotsBusy, let total = s.slotsTotal { parts.append("\(busy)/\(total) slots") }
        if let total = s.generatedTokens, total > 0 { parts.append("\(Fmt.compact(total)) tok total") }
        if s.apiReachable == false { parts.append("API n/a") }
        return parts.joined(separator: " · ")
    }

    private var metricsLine: String {
        guard let s = row.server else {
            var parts = ["memory freed"]
            if let port = row.profile?.port { parts.append(":\(port)") }
            if let label = row.profile?.launchLabel, !label.isEmpty { parts.append(label) }
            return parts.joined(separator: " · ")
        }
        var parts = ["GPU \(Fmt.percent(s.gpuFraction))", "CPU \(Fmt.percent(s.cpuFraction))", Fmt.gigabytes(s.memoryBytes)]
        if let ctx = s.contextLength { parts.append("ctx \(Fmt.count(ctx))") }
        if let port = s.port { parts.append(":\(port)") }
        parts.append("\(Fmt.watts(s.watts)) W")
        return parts.joined(separator: " · ")
    }
}
