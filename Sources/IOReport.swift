import Foundation

/// Whole-chip CPU / GPU / Neural Engine power from IOReport's "Energy Model" group.
///
/// libIOReport is a system library (in the dyld shared cache) without public headers. It is
/// loaded with dlopen and needs no root or entitlements. If anything is missing, `init` fails and
/// callers fall back gracefully.
final class EnergyModelSampler {
    struct Power: Equatable {
        var cpuW: Double?
        var gpuW: Double?
        var aneW: Double?
    }

    private typealias CopyChannels = @convention(c) (CFString, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFDictionary>?
    private typealias CreateSubscription = @convention(c) (UnsafeMutableRawPointer?, CFMutableDictionary,
                                                          UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>,
                                                          UInt64, CFTypeRef?) -> OpaquePointer?
    private typealias CreateSamples = @convention(c) (OpaquePointer, CFMutableDictionary?, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias CreateDelta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias ChannelString = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias SimpleInteger = @convention(c) (CFDictionary, Int32) -> Int64

    private let createSamples: CreateSamples
    private let createDelta: CreateDelta
    private let channelName: ChannelString
    private let unitLabel: ChannelString
    private let integerValue: SimpleInteger
    private let subscription: OpaquePointer
    private let subscribed: CFMutableDictionary?
    private var previous: (sample: CFDictionary, at: Date)?

    init?() {
        guard let handle = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return nil }
        func load<T>(_ name: String, as: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: T.self) }
        }
        guard let copyChannels = load("IOReportCopyChannelsInGroup", as: CopyChannels.self),
              let createSubscription = load("IOReportCreateSubscription", as: CreateSubscription.self),
              let createSamples = load("IOReportCreateSamples", as: CreateSamples.self),
              let createDelta = load("IOReportCreateSamplesDelta", as: CreateDelta.self),
              let channelName = load("IOReportChannelGetChannelName", as: ChannelString.self),
              let unitLabel = load("IOReportChannelGetUnitLabel", as: ChannelString.self),
              let integerValue = load("IOReportSimpleGetIntegerValue", as: SimpleInteger.self),
              let channels = copyChannels("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue(),
              let mutable = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, channels) else { return nil }
        var subscribedOut: Unmanaged<CFMutableDictionary>?
        guard let subscription = createSubscription(nil, mutable, &subscribedOut, 0, nil) else { return nil }
        self.createSamples = createSamples
        self.createDelta = createDelta
        self.channelName = channelName
        self.unitLabel = unitLabel
        self.integerValue = integerValue
        self.subscription = subscription
        self.subscribed = subscribedOut?.takeRetainedValue()
    }

    /// Average power since the previous call (nil on the first call).
    func sample() -> Power? {
        guard let current = createSamples(subscription, subscribed, nil)?.takeRetainedValue() else { return nil }
        let now = Date()
        defer { previous = (current, now) }
        guard let prev = previous,
              let delta = createDelta(prev.sample, current, nil)?.takeRetainedValue() as NSDictionary?,
              let channels = delta["IOReportChannels"] as? [CFDictionary] else { return nil }
        let dt = max(now.timeIntervalSince(prev.at), 0.001)

        var cpuJ = 0.0, gpuJ = 0.0, aneJ = 0.0
        var sawCPU = false, sawGPU = false, sawANE = false
        for channel in channels {
            guard let name = channelName(channel)?.takeUnretainedValue() as String? else { continue }
            let joules = Double(integerValue(channel, 0)) * Self.joules(per: unitLabel(channel)?.takeUnretainedValue() as String?)
            if name == "CPU Energy" { cpuJ += joules; sawCPU = true }
            else if name == "GPU Energy" { gpuJ += joules; sawGPU = true }
            else if name.hasPrefix("ANE") { aneJ += joules; sawANE = true }
        }
        return Power(cpuW: sawCPU ? cpuJ / dt : nil,
                     gpuW: sawGPU ? gpuJ / dt : nil,
                     aneW: sawANE ? aneJ / dt : nil)
    }

    static func joules(per unit: String?) -> Double {
        switch unit?.trimmingCharacters(in: .whitespaces) {
        case "mJ": return 1e-3
        case "uJ", "µJ": return 1e-6
        case "nJ": return 1e-9
        case "J": return 1
        default: return 1e-3
        }
    }
}
