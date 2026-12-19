import SwiftUI

struct SettingsView: View {
    @ObservedObject var rates: RateEngine
    @ObservedObject var peripherals = PeripheralStore.shared
    @ObservedObject var share: ShareController
    @ObservedObject var profiles = ProfileStore.shared
    var showWelcome = false

    @AppStorage(Prefs.Key.sharePort) private var sharePort = 8790
    @AppStorage(Prefs.Key.shareAllowTailscale) private var shareAllowTailscale = true
    @AppStorage(Prefs.Key.shareWakeOnRequest) private var shareWakeOnRequest = true

    @AppStorage(Prefs.Key.deviceName) private var deviceName = ""
    @AppStorage(Prefs.Key.measurementScope) private var scope = MeasurementScope.wall.rawValue
    @AppStorage(Prefs.Key.psuEfficiency) private var psuEfficiency = 0.88
    @AppStorage(Prefs.Key.ratePlan) private var ratePlan = RatePlan.flat
    @AppStorage(Prefs.Key.flatRate) private var flatRate = 0.17
    @AppStorage(Prefs.Key.summerRate) private var summerRate = 0.11
    @AppStorage(Prefs.Key.winterRate) private var winterRate = 0.18
    @AppStorage(Prefs.Key.summerStartMonth) private var summerStart = 6
    @AppStorage(Prefs.Key.summerEndMonth) private var summerEnd = 9
    @AppStorage(Prefs.Key.peakRate) private var peakRate = 0.30
    @AppStorage(Prefs.Key.offPeakRate) private var offPeakRate = 0.12
    @AppStorage(Prefs.Key.peakStartHour) private var peakStart = 16
    @AppStorage(Prefs.Key.peakEndHour) private var peakEnd = 21
    @AppStorage(Prefs.Key.peakWeekdaysOnly) private var peakWeekdaysOnly = true
    @AppStorage(Prefs.Key.deliveryAdder) private var deliveryAdder = 0.0
    @AppStorage(Prefs.Key.currencySymbol) private var currency = "$"
    @AppStorage(Prefs.Key.utilityName) private var utilityName = ""
    @AppStorage(Prefs.Key.businessUsePercent) private var businessUse = 100.0
    @AppStorage(Prefs.Key.showPowerWidget) private var showPower = true
    @AppStorage(Prefs.Key.showUtilizationWidget) private var showUtilization = true
    @AppStorage(Prefs.Key.showAIWidget) private var showAI = true
    @AppStorage(Prefs.Key.queryAIServers) private var queryAIServers = true
    @AppStorage(Prefs.Key.floatOnTop) private var floatOnTop = false
    @AppStorage(Prefs.Key.showMenuBarItem) private var showMenuBarItem = true

    private let months = Calendar.current.monthSymbols

    var body: some View {
        Form {
            if showWelcome {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Welcome to StudioWatt").font(.title3.bold())
                        Text("Choose what to meter and how your electricity is priced. You can change this any time from the ⚡ menu bar item or by right-clicking a widget.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }

            Section("Device") {
                TextField("Display name", text: $deviceName, prompt: Text(SystemInfo.productShortName))
                LabeledContent("Detected", value: "\(SystemInfo.productName) · \(SystemInfo.modelIdentifier)")
                Picker("Meter", selection: $scope) {
                    ForEach(MeasurementScope.allCases) { Text($0.title).tag($0.rawValue) }
                }
                if scope == MeasurementScope.wall.rawValue {
                    VStack(alignment: .leading) {
                        Slider(value: $psuEfficiency, in: 0.75...0.98, step: 0.01) {
                            Text("PSU efficiency \(Int(psuEfficiency * 100))%")
                        }
                        Text("Outlet watts ≈ SMC DC-input ÷ efficiency. Calibrate against a plug-in power meter for audit-grade numbers.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                ForEach($peripherals.items) { $item in
                    HStack {
                        Toggle("", isOn: $item.enabled).labelsHidden()
                        TextField("Device", text: $item.name)
                        TextField("W", value: $item.watts, format: .number)
                            .frame(width: 60)
                            .multilineTextAlignment(.trailing)
                        Text("W").foregroundStyle(.secondary)
                        Button { peripherals.remove(item.id) } label: { Image(systemName: "minus.circle.fill") }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.red)
                    }
                }
                HStack {
                    Button("Add device") { peripherals.add() }
                    Menu("Add typical device") {
                        ForEach(PeripheralStore.presets, id: \.name) { preset in
                            Button("\(preset.name) (~\(Int(preset.watts)) W)") { peripherals.add(name: preset.name, watts: preset.watts) }
                        }
                    }
                    .fixedSize()
                }
            } header: {
                Text("Peripherals to include")
            } footer: {
                Text("Only checked devices are added to the metered total. Wattages are estimates – measure yours for accuracy.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Electricity rate") {
                Picker("Plan", selection: $ratePlan) {
                    Text("Flat rate").tag(RatePlan.flat)
                    Text("Seasonal (summer / winter)").tag(RatePlan.seasonal)
                    Text("Time-of-use (peak / off-peak)").tag(RatePlan.timeOfUse)
                    ForEach(UtilityProviders.all.indices, id: \.self) { i in
                        Text(UtilityProviders.all[i].displayName).tag(RatePlan.utility(UtilityProviders.all[i].id))
                    }
                }
                switch ratePlan {
                case RatePlan.seasonal:
                    rateField("Summer rate", $summerRate)
                    rateField("Winter rate", $winterRate)
                    Picker("Summer starts", selection: $summerStart) { monthOptions }
                    Picker("Summer ends", selection: $summerEnd) { monthOptions }
                case RatePlan.timeOfUse:
                    rateField("Peak rate", $peakRate)
                    rateField("Off-peak rate", $offPeakRate)
                    Picker("Peak starts", selection: $peakStart) { hourOptions(0...23) }
                    Picker("Peak ends", selection: $peakEnd) { hourOptions(1...24) }
                    Toggle("Peak applies on weekdays only", isOn: $peakWeekdaysOnly)
                case RatePlan.flat:
                    rateField("Rate", $flatRate)
                default:
                    Text(rates.status).font(.caption).foregroundStyle(.secondary)
                    Button("Refresh now") { rates.refresh() }
                }
                rateField("Delivery & other per-kWh charges", $deliveryAdder)
                Text("Many utilities split supply and delivery. Add delivery per kWh (delivery total ÷ kWh on your bill) for a full-cost figure.")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("Currency symbol", text: $currency)
            }

            Section("Records & tax report") {
                TextField("Utility / account label (optional)", text: $utilityName)
                VStack(alignment: .leading) {
                    Slider(value: $businessUse, in: 0...100, step: 5) {
                        Text("Business use \(Int(businessUse))%")
                    }
                    Text("Reports include a business-use column. This is not tax advice – confirm the percentage with your tax professional.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                ForEach($profiles.items) { $p in
                    DisclosureGroup {
                        TextField("Name", text: $p.name)
                        Picker("Control", selection: $p.kind) {
                            ForEach(ModelProfile.Kind.allCases) { Text($0.title).tag($0) }
                        }
                        switch p.kind {
                        case .launchAgent:
                            TextField("launchd label", text: $p.launchLabel, prompt: Text("com.example.llama"))
                            TextField("Plist path", text: $p.plistPath, prompt: Text("~/Library/LaunchAgents/com.example.llama.plist"))
                        case .command:
                            TextField("Start command", text: $p.startCommand,
                                      prompt: Text("llama-server -m ~/models/m.gguf --port {PORT} --api-key {API_KEY}"), axis: .vertical)
                            TextField("Stop command (optional)", text: $p.stopCommand, prompt: Text("leave empty to stop the started process"))
                        case .ollama:
                            TextField("Ollama model", text: $p.ollamaModel, prompt: Text("llama3.2:3b"))
                        }
                        TextField("Port", value: $p.port, format: .number.grouping(.never))
                        TextField("API base URL override", text: $p.baseURL, prompt: Text("http://127.0.0.1:PORT/v1"))
                        TextField("Model id override", text: $p.modelID, prompt: Text("name clients send as \"model\""))
                        Picker("API key", selection: $p.keySource) {
                            ForEach(ModelProfile.KeySource.allCases) { Text($0.title).tag($0) }
                        }
                        if p.keySource == .file {
                            TextField("Key file", text: $p.keyFile, prompt: Text("~/models/.api_key"))
                        }
                        if p.keySource == .generated {
                            HStack {
                                Text("Pass {API_KEY} to your server's start command.").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("Regenerate key") { _ = KeyVault.generatedKey(profileID: p.id, regenerate: true) }
                            }
                        }
                        Button("Remove \(p.name)", role: .destructive) { profiles.remove(p.id) }
                    } label: {
                        HStack {
                            Text(p.name)
                            if p.autoDiscovered {
                                Text("auto").font(.caption2.bold()).padding(.horizontal, 5)
                                    .background(Capsule().fill(Color.purple.opacity(0.2)))
                            }
                            Spacer()
                            Text(p.kind.badge).foregroundStyle(.secondary)
                        }
                    }
                }
                HStack {
                    Button("Add shell command") { profiles.add(kind: .command) }
                    Button("Add Ollama model") { profiles.add(kind: .ollama) }
                    Button("Add launchd service") { profiles.add(kind: .launchAgent) }
                }
            } header: {
                Text("Model controls (wake / sleep)")
            } footer: {
                Text("Servers managed by a launchd LaunchAgent are added automatically. Sleeping a model stops it and frees its memory; waking starts it again.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Share the selected model on my network", isOn: Binding(get: { share.isSharing }, set: { share.setSharing($0) }))
                LabeledContent("Status", value: share.status)
                TextField("Port", value: $sharePort, format: .number.grouping(.never))
                Toggle("Allow Tailscale devices (100.64.0.0/10)", isOn: $shareAllowTailscale)
                Toggle("Wake the model when a network request arrives", isOn: $shareWakeOnRequest)
                if let url = share.primaryURL { LabeledContent("Network URL", value: url) }
                LabeledContent("Bonjour URL", value: share.hostnameURL)
                HStack {
                    Text("Network key")
                    Spacer()
                    CopyButton(value: share.networkKey, secret: true, title: "Copy key")
                    Button("Rotate") { share.rotateKey() }
                }
                if share.firewallEnabled {
                    Text("macOS Firewall is on. When asked, allow StudioWatt to accept incoming connections (System Settings › Network › Firewall).")
                        .font(.caption).foregroundStyle(.orange)
                }
            } header: {
                Text("Network sharing")
            } footer: {
                Text("Other devices on your local network or Tailscale reach the selected model through StudioWatt's gateway, using a separate network key. Only the OpenAI-compatible /v1 API is exposed, and your server keeps listening on 127.0.0.1. Traffic on a LAN is plain HTTP – use Tailscale for access from outside your home or office.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Widgets") {
                Toggle("Power & cost widget", isOn: $showPower)
                Toggle("Hardware utilization widget", isOn: $showUtilization)
                Toggle("Local AI models widget", isOn: $showAI)
                Toggle("Query local AI server APIs for tokens/s and loaded models", isOn: $queryAIServers)
                Text("Localhost only. Uses the API key passed on the server's own command line (--api-key / --api-key-file) when present.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Float widgets above other windows", isOn: $floatOnTop)
                Toggle("Show live watts in menu bar", isOn: $showMenuBarItem)
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 680)
    }

    private func rateField(_ title: String, _ value: Binding<Double>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                Text(currency).foregroundStyle(.secondary)
                TextField("", value: value, format: .number.precision(.fractionLength(0...5)))
                    .frame(width: 90)
                    .multilineTextAlignment(.trailing)
                Text("/ kWh").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var monthOptions: some View {
        ForEach(1...12, id: \.self) { m in Text(months[m - 1]).tag(m) }
    }

    private func hourOptions(_ range: ClosedRange<Int>) -> some View {
        ForEach(Array(range), id: \.self) { h in Text(String(format: "%02d:00", h)).tag(h) }
    }
}
