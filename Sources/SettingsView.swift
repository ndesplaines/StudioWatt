import SwiftUI

struct SettingsView: View {
    @ObservedObject var rates: RateEngine
    @ObservedObject var peripherals = PeripheralStore.shared
    var showWelcome = false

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
