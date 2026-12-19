import Foundation
import IOKit
import Combine

// MARK: - Time (local time zone; follows the system if it changes)

enum Clock {
    static var timeZone: TimeZone { .autoupdatingCurrent }

    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .autoupdatingCurrent
        return c
    }()

    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.timeZone = .autoupdatingCurrent
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func dayKey(_ d: Date, calendar: Calendar = Clock.calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func monthKey(_ d: Date, calendar: Calendar = Clock.calendar) -> String {
        let c = calendar.dateComponents([.year, .month], from: d)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    static func date(fromDayKey k: String, calendar: Calendar = Clock.calendar) -> Date? {
        let parts = k.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

// MARK: - Storage (Application Support is not TCC-protected). Override with STUDIOWATT_DATA_DIR.

enum AppPaths {
    static let support: URL = {
        if let custom = ProcessInfo.processInfo.environment["STUDIOWATT_DATA_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        return FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StudioWatt", isDirectory: true)
    }()
    static var minuteLogs: URL { support.appendingPathComponent("minute-logs", isDirectory: true) }
    static var ledger: URL { support.appendingPathComponent("ledger.json") }
    static func rateCache(providerID: String) -> URL {
        support.appendingPathComponent("rate-cache-\(providerID).json")
    }

    static func ensure() {
        try? FileManager.default.createDirectory(at: minuteLogs, withIntermediateDirectories: true)
    }
}

// MARK: - Formatting

enum Fmt {
    static func watts(_ w: Double) -> String {
        w >= 100 ? String(format: "%.0f", w) : String(format: "%.1f", w)
    }
    static func kWh(_ v: Double) -> String {
        v < 10 ? String(format: "%.2f kWh", v) : String(format: "%.1f kWh", v)
    }
    static func money(_ v: Double, digits: Int = 2, symbol: String = Prefs.currencySymbol) -> String {
        symbol + String(format: "%.\(digits)f", v)
    }
    /// US-style "17.029¢" when the currency is dollars, otherwise "€0.2500".
    static func rate(_ perKWh: Double, symbol: String = Prefs.currencySymbol) -> String {
        symbol == "$" ? String(format: "%.3f¢", perKWh * 100) : symbol + String(format: "%.4f", perKWh)
    }
    static func percent(_ fraction: Double) -> String {
        String(format: "%.0f%%", min(max(fraction, 0), 1) * 100)
    }
    static func bytes(_ b: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = max(b, 0), i = 0
        while v >= 1000, i < units.count - 1 { v /= 1000; i += 1 }
        return i == 0 ? String(format: "%.0f %@", v, units[i]) : String(format: v < 10 ? "%.1f %@" : "%.0f %@", v, units[i])
    }
    static func bytesPerSecond(_ bps: Double) -> String { bytes(bps) + "/s" }
    static func gigabytes(_ b: UInt64) -> String { String(format: "%.1f GB", Double(b) / 1_073_741_824) }
    /// 65536 → "64k", 4000 → "4k", 512 → "512"
    static func count(_ n: Int) -> String {
        if n >= 1024 && n % 1024 == 0 { return "\(n / 1024)k" }
        return n >= 1000 ? String(format: "%.0fk", Double(n) / 1000) : "\(n)"
    }
    static func tokensPerSecond(_ v: Double) -> String {
        v < 10 ? String(format: "%.1f", v) : String(format: "%.0f", v)
    }
    static func compact(_ v: Double) -> String {
        switch v {
        case 1_000_000_000...: return String(format: "%.1fB", v / 1_000_000_000)
        case 1_000_000...: return String(format: "%.1fM", v / 1_000_000)
        case 1_000...: return String(format: "%.1fk", v / 1_000)
        default: return String(format: "%.0f", v)
        }
    }
}

// MARK: - What gets metered

enum MeasurementScope: String, CaseIterable, Identifiable {
    case wall, dcInput, system
    var id: String { rawValue }
    var title: String {
        switch self {
        case .wall: return "Whole computer at the outlet (estimated)"
        case .dcInput: return "Logic-board DC input (SMC PDTR)"
        case .system: return "System rails / SoC (SMC PSTR)"
        }
    }
    var shortLabel: String {
        switch self {
        case .wall: return "≈ wall"
        case .dcInput: return "DC in"
        case .system: return "system"
        }
    }
    var methodDescription: String {
        switch self {
        case .wall: return "SMC PDTR (DC input) divided by PSU efficiency"
        case .dcInput: return "SMC PDTR (DC input to logic board)"
        case .system: return "SMC PSTR (system rails total)"
        }
    }
}

// MARK: - Preferences (UserDefaults; bound via @AppStorage in SettingsView)

enum Prefs {
    enum Key {
        static let deviceName = "deviceName"
        static let measurementScope = "measurementScope"
        static let psuEfficiency = "psuEfficiency"
        static let peripherals = "peripherals"
        static let ratePlan = "ratePlan"
        static let flatRate = "flatRate"
        static let summerRate = "summerRate"
        static let winterRate = "winterRate"
        static let summerStartMonth = "summerStartMonth"
        static let summerEndMonth = "summerEndMonth"
        static let peakRate = "peakRate"
        static let offPeakRate = "offPeakRate"
        static let peakStartHour = "peakStartHour"
        static let peakEndHour = "peakEndHour"
        static let peakWeekdaysOnly = "peakWeekdaysOnly"
        static let deliveryAdder = "deliveryAdder"
        static let currencySymbol = "currencySymbol"
        static let utilityName = "utilityName"
        static let businessUsePercent = "businessUsePercent"
        static let showPowerWidget = "showPowerWidget"
        static let showUtilizationWidget = "showUtilizationWidget"
        static let showAIWidget = "showAIWidget"
        static let queryAIServers = "queryAIServers"
        static let shareEnabled = "shareEnabled"
        static let sharePort = "sharePort"
        static let shareAllowTailscale = "shareAllowTailscale"
        static let shareWakeOnRequest = "shareWakeOnRequest"
        static let floatOnTop = "floatOnTop"
        static let showMenuBarItem = "showMenuBarItem"
        static let didOnboard = "didOnboard"
    }

    static let defaults: [String: Any] = [
        Key.deviceName: "",
        Key.measurementScope: MeasurementScope.wall.rawValue,
        Key.psuEfficiency: 0.88,
        Key.ratePlan: "flat",
        Key.flatRate: 0.17,
        Key.summerRate: 0.11,
        Key.winterRate: 0.18,
        Key.summerStartMonth: 6,
        Key.summerEndMonth: 9,
        Key.peakRate: 0.30,
        Key.offPeakRate: 0.12,
        Key.peakStartHour: 16,
        Key.peakEndHour: 21,
        Key.peakWeekdaysOnly: true,
        Key.deliveryAdder: 0.0,
        Key.currencySymbol: "$",
        Key.utilityName: "",
        Key.businessUsePercent: 100.0,
        Key.showPowerWidget: true,
        Key.showUtilizationWidget: true,
        Key.showAIWidget: true,
        Key.queryAIServers: true,
        Key.shareEnabled: false,
        Key.sharePort: 8790,
        Key.shareAllowTailscale: true,
        Key.shareWakeOnRequest: true,
        Key.floatOnTop: false,
        Key.showMenuBarItem: true,
        Key.didOnboard: false,
    ]

    static func register() { UserDefaults.standard.register(defaults: defaults) }

    private static var d: UserDefaults { .standard }
    private static func double(_ k: String) -> Double {
        d.object(forKey: k) == nil ? (defaults[k] as? Double ?? 0) : d.double(forKey: k)
    }
    private static func int(_ k: String) -> Int {
        d.object(forKey: k) == nil ? (defaults[k] as? Int ?? 0) : d.integer(forKey: k)
    }
    private static func bool(_ k: String) -> Bool {
        d.object(forKey: k) == nil ? (defaults[k] as? Bool ?? false) : d.bool(forKey: k)
    }
    private static func string(_ k: String) -> String {
        d.string(forKey: k) ?? (defaults[k] as? String ?? "")
    }

    static var deviceName: String { string(Key.deviceName).trimmingCharacters(in: .whitespaces) }
    static var measurementScope: MeasurementScope { MeasurementScope(rawValue: string(Key.measurementScope)) ?? .wall }
    static var psuEfficiency: Double { min(max(double(Key.psuEfficiency), 0.5), 1.0) }
    static var ratePlan: String { string(Key.ratePlan) }
    static var flatRate: Double { max(double(Key.flatRate), 0) }
    static var summerRate: Double { max(double(Key.summerRate), 0) }
    static var winterRate: Double { max(double(Key.winterRate), 0) }
    static var summerStartMonth: Int { min(max(int(Key.summerStartMonth), 1), 12) }
    static var summerEndMonth: Int { min(max(int(Key.summerEndMonth), 1), 12) }
    static var peakRate: Double { max(double(Key.peakRate), 0) }
    static var offPeakRate: Double { max(double(Key.offPeakRate), 0) }
    static var peakStartHour: Int { min(max(int(Key.peakStartHour), 0), 23) }
    static var peakEndHour: Int { min(max(int(Key.peakEndHour), 0), 24) }
    static var peakWeekdaysOnly: Bool { bool(Key.peakWeekdaysOnly) }
    static var deliveryAdder: Double { max(double(Key.deliveryAdder), 0) }
    static var currencySymbol: String { let s = string(Key.currencySymbol); return s.isEmpty ? "$" : s }
    static var utilityName: String { string(Key.utilityName).trimmingCharacters(in: .whitespaces) }
    static var businessUsePercent: Double { min(max(double(Key.businessUsePercent), 0), 100) }
    static var showPowerWidget: Bool { bool(Key.showPowerWidget) }
    static var showUtilizationWidget: Bool { bool(Key.showUtilizationWidget) }
    static var showAIWidget: Bool { bool(Key.showAIWidget) }
    static var queryAIServers: Bool { bool(Key.queryAIServers) }
    static var shareEnabled: Bool { bool(Key.shareEnabled) }
    static var sharePort: Int { min(max(int(Key.sharePort), 1024), 65535) }
    static var shareAllowTailscale: Bool { bool(Key.shareAllowTailscale) }
    static var shareWakeOnRequest: Bool { bool(Key.shareWakeOnRequest) }
    static var floatOnTop: Bool { bool(Key.floatOnTop) }
    static var showMenuBarItem: Bool { bool(Key.showMenuBarItem) }
    static var didOnboard: Bool { bool(Key.didOnboard) }
}

// MARK: - Peripherals (the user-selected subset of external hardware to include)

struct Peripheral: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var watts: Double
    var enabled = true
}

final class PeripheralStore: ObservableObject {
    static let shared = PeripheralStore()

    /// Typical *estimates* only – measure your own devices with a plug-in meter for accuracy.
    static let presets: [(name: String, watts: Double)] = [
        ("Apple Studio Display", 30),
        ("Apple Pro Display XDR", 65),
        ("27-inch 4K monitor", 35),
        ("External SSD", 5),
        ("External HDD / RAID", 15),
        ("Powered speakers", 10),
        ("Audio interface", 8),
        ("Router + modem", 12),
    ]

    @Published var items: [Peripheral] { didSet { save() } }

    init() {
        if let data = UserDefaults.standard.data(forKey: Prefs.Key.peripherals),
           let decoded = try? JSONDecoder().decode([Peripheral].self, from: data) {
            items = decoded
        } else {
            items = []
        }
    }

    var enabledWatts: Double { items.filter(\.enabled).reduce(0) { $0 + max($1.watts, 0) } }

    func add(name: String = "New device", watts: Double = 10) {
        items.append(Peripheral(name: name, watts: watts))
    }

    func remove(_ id: UUID) { items.removeAll { $0.id == id } }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: Prefs.Key.peripherals)
        }
    }
}

// MARK: - Hardware identity

enum SystemInfo {
    static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }

    /// Reads an integer sysctl of 4 or 8 bytes (little-endian) into UInt64.
    static func sysctlUInt64(_ name: String) -> UInt64? {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return size == 4 ? value & 0xFFFF_FFFF : value
    }

    static let modelIdentifier = sysctlString("hw.model") ?? "Mac"
    static let chip = sysctlString("machdep.cpu.brand_string") ?? "Apple silicon"
    static var chipShort: String {
        chip.replacingOccurrences(of: "Apple ", with: "")
            .replacingOccurrences(of: "(R)", with: "")
            .replacingOccurrences(of: "(TM)", with: "")
    }
    static let memoryBytes = sysctlUInt64("hw.memsize") ?? 0
    static let performanceCores = Int(sysctlUInt64("hw.perflevel0.logicalcpu") ?? 0)
    static let efficiencyCores = Int(sysctlUInt64("hw.perflevel1.logicalcpu") ?? 0)

    /// Marketing name, e.g. "Mac Studio (M5 Max)", from the Apple silicon device tree.
    static let productName: String = {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        if entry != 0 {
            defer { IOObjectRelease(entry) }
            if let cf = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
               let data = cf as? Data,
               let s = String(data: data, encoding: .utf8)?
                   .trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespaces)),
               !s.isEmpty {
                return s
            }
        }
        return familyName(for: modelIdentifier)
    }()

    /// "Mac Studio (M5 Max)" → "Mac Studio".
    static var productShortName: String {
        productName.components(separatedBy: " (").first ?? productName
    }

    /// Name shown in the widgets: the user's override, else the detected model.
    static var deviceName: String {
        let custom = Prefs.deviceName
        return custom.isEmpty ? productShortName : custom
    }

    static var isLaptop: Bool { modelIdentifier.hasPrefix("MacBook") || productName.hasPrefix("MacBook") }

    static func familyName(for identifier: String) -> String {
        let families: [(String, String)] = [
            ("MacBookPro", "MacBook Pro"), ("MacBookAir", "MacBook Air"), ("MacBook", "MacBook"),
            ("Macmini", "Mac mini"), ("MacPro", "Mac Pro"), ("iMacPro", "iMac Pro"), ("iMac", "iMac"),
        ]
        return families.first { identifier.hasPrefix($0.0) }?.1 ?? "Mac"
    }

    static let serialNumber: String = {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return "unknown" }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "IOPlatformSerialNumber" as CFString, kCFAllocatorDefault, 0)
        return (value?.takeRetainedValue() as? String) ?? "unknown"
    }()
}
