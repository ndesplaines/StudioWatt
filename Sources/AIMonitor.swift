import Foundation
import Combine

enum AIStatus: String, Equatable {
    case generating, idle, noModel
    var label: String {
        switch self {
        case .generating: return "generating"
        case .idle: return "idle"
        case .noModel: return "no model loaded"
        }
    }
}

/// One local AI server/app as shown in the widget.
struct AIServer: Identifiable, Equatable {
    var id: String
    var kind: AIRuntimeKind
    var models: [String]
    var pids: [Int32]
    var port: Int?
    var contextLength: Int?
    var modelBytes: UInt64?
    var processMemoryBytes: UInt64 = 0
    var cpuFraction: Double = 0          // share of the whole machine's CPU capacity
    var gpuFraction: Double = 0          // share of wall time the GPU spent on this server
    var watts: Double = 0                // CPU (rusage energy) + attributed GPU power, SoC level
    var tokensPerSecond: Double?
    var promptTokensPerSecond: Double?
    var generatedTokens: Double?
    var activeRequests: Int?
    var slotsBusy: Int?
    var slotsTotal: Int?
    var apiReachable: Bool?
    var apiKey: String?                  // from the server's own --api-key / --api-key-file (never logged)
    var status: AIStatus = .idle

    var title: String { models.isEmpty ? kind.displayName : models.joined(separator: ", ") }
    /// Best estimate of the memory the model occupies (weights are often memory-mapped).
    var memoryBytes: UInt64 { max(processMemoryBytes, modelBytes ?? 0) }
}

/// Discovers local AI runtimes and measures them once per second without root:
/// process CPU/energy/memory (proc_pid_rusage), GPU time (IOAccelerator AppUsage),
/// chip GPU/ANE power (IOReport), and – for servers with an API – throughput over localhost.
final class AIMonitor: ObservableObject {
    static let historyLength = 120

    @Published private(set) var servers: [AIServer] = []
    @Published private(set) var gpuPowerW: Double?
    @Published private(set) var anePowerW: Double?
    @Published private(set) var aiWatts: Double = 0          // metered (same scope as the power widget)
    @Published private(set) var tokensPerSecond: Double = 0
    @Published private(set) var tokensHistory: [Double] = []
    @Published private(set) var wattsHistory: [Double] = []
    @Published private(set) var today: DayRecord
    @Published private(set) var quote: RateQuote

    /// Query server APIs over localhost (tokens/s, loaded models). Set by AppDelegate.
    var enrichAPIs = true

    let rates: RateEngine
    let ledger: EnergyLedger
    private let energy = EnergyModelSampler()
    private var timer: Timer?
    private var ticks = 0
    private var forceRescan = false
    private var lastTick: Date?
    private var lastGPU: [Int32: UInt64] = [:]
    private var lastUsage: [Int32: ProcessInspector.Usage] = [:]
    private var tracked: [String: Tracked] = [:]
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 1.5
        c.connectionProxyDictionary = [:]   // never route localhost probes through a proxy
        return URLSession(configuration: c)
    }()

    private struct Tracked {
        var kind: AIRuntimeKind
        var pids: [Int32]
        var args: [String]
        var argModel: String?
        var port: Int?
        var host: String?
        var context: Int?
        var modelBytes: UInt64?
        var apiKey: String?
        var api = APIState()
    }

    private struct APIState {
        var inFlight = false
        var reachable: Bool?
        var models: [AIRuntimes.LoadedModel] = []
        var lastCounters: (generated: Double, prompt: Double, at: Date)?
        var tokensPerSecond: Double?
        var promptTokensPerSecond: Double?
        var generated: Double?
        var running: Int?
        var slotsBusy: Int?
        var slotsTotal: Int?
        var slotContext: Int?
    }

    init(rates: RateEngine, ledger: EnergyLedger) {
        self.rates = rates
        self.ledger = ledger
        self.today = ledger.day(for: Date())
        self.quote = rates.quote(at: Date())
    }

    var energyModelAvailable: Bool { energy != nil }

    func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.15
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        lastTick = nil
    }

    /// Forget the integration window (sleep/wake).
    func resume() { lastTick = nil }

    /// Re-discover processes on the next tick (after a model was started or stopped).
    func rescanSoon() { forceRescan = true }

    /// Synchronous discovery + sample (tests and --diagnose).
    @discardableResult
    func sampleNow() -> [AIServer] {
        tick()
        return servers
    }

    // MARK: - Tick

    private func tick() {
        let now = Date()
        if forceRescan || ticks % 5 == 0 { forceRescan = false; rescanProcesses() }
        ticks += 1
        quote = rates.quote(at: now)

        let power = energy?.sample()
        gpuPowerW = power?.gpuW
        anePowerW = power?.aneW
        let dt = lastTick.map { now.timeIntervalSince($0) } ?? 0

        // GPU time deltas for every client, so GPU power can be split proportionally.
        let gpuNow = ProcessInspector.gpuTimeByPID()
        var gpuDelta: [Int32: Double] = [:]
        for (pid, ns) in gpuNow { if let prev = lastGPU[pid], ns >= prev { gpuDelta[pid] = Double(ns - prev) } }
        let gpuDeltaTotal = gpuDelta.values.reduce(0, +)
        lastGPU = gpuNow

        var result: [AIServer] = []
        var socWatts = 0.0
        for (key, t) in tracked.sorted(by: { $0.key < $1.key }) {
            var s = AIServer(id: key, kind: t.kind, models: [], pids: t.pids, port: t.port,
                             contextLength: t.api.slotContext.map { $0 * max(t.api.slotsTotal ?? 1, 1) } ?? t.context,
                             modelBytes: t.modelBytes)
            var cpuNs = 0.0, energyJ = 0.0, gpuNs = 0.0
            for pid in t.pids {
                if let u = ProcessInspector.usage(pid) {
                    s.processMemoryBytes += u.memoryBytes
                    if let prev = lastUsage[pid], dt > 0 {
                        if u.cpuNanoseconds >= prev.cpuNanoseconds { cpuNs += Double(u.cpuNanoseconds - prev.cpuNanoseconds) }
                        if u.energyNanojoules >= prev.energyNanojoules { energyJ += Double(u.energyNanojoules - prev.energyNanojoules) / 1e9 }
                    }
                    lastUsage[pid] = u
                }
                gpuNs += gpuDelta[pid] ?? 0
            }
            if dt > 0 {
                s.cpuFraction = min(cpuNs / (dt * 1e9 * Double(ProcessInspector.logicalCPUCount)), 1)
                s.gpuFraction = min(gpuNs / (dt * 1e9), 1)
                let gpuShareW = (gpuDeltaTotal > 0 ? gpuNs / gpuDeltaTotal : 0) * (power?.gpuW ?? 0)
                s.watts = energyJ / dt + gpuShareW
            }

            // API-derived details
            let api = t.api
            s.apiReachable = api.reachable
            s.apiKey = t.apiKey
            s.tokensPerSecond = api.tokensPerSecond
            s.promptTokensPerSecond = api.promptTokensPerSecond
            s.generatedTokens = api.generated
            s.activeRequests = api.running
            s.slotsBusy = api.slotsBusy
            s.slotsTotal = api.slotsTotal
            if !api.models.isEmpty {
                s.models = api.models.map(\.name)
                let bytes = api.models.compactMap(\.bytes).reduce(0, +)
                if bytes > 0 { s.modelBytes = bytes }
                if let ctx = api.models.compactMap(\.context).max() { s.contextLength = ctx }
            } else if let m = t.argModel {
                s.models = [m]
            }

            let busy = (api.running ?? 0) > 0 || (api.slotsBusy ?? 0) > 0 || (api.tokensPerSecond ?? 0) > 0.5
            if busy || s.gpuFraction > (api.reachable == true ? 0.15 : 0.05) {
                s.status = .generating
            } else if api.reachable == true, (t.kind == .ollama || t.kind == .lmStudio), api.models.isEmpty {
                s.status = .noModel
            } else {
                s.status = .idle
            }

            socWatts += s.watts
            result.append(s)
        }
        // Neural Engine work on this Mac is essentially always ML; attribute it to AI when a runtime is active.
        if !result.isEmpty, let ane = power?.aneW, ane > 0.05 { socWatts += ane }

        servers = result.sorted { $0.memoryBytes > $1.memoryBytes }
        let metered = Prefs.measurementScope == .wall ? socWatts / Prefs.psuEfficiency : socWatts
        aiWatts = metered
        tokensPerSecond = result.compactMap(\.tokensPerSecond).reduce(0, +)
        append(&tokensHistory, tokensPerSecond)
        append(&wattsHistory, metered)

        if dt > 0, dt <= PowerMonitor.maxIntegrationGap { ledger.recordAI(watts: metered, seconds: dt, at: now, quote: quote) }
        today = ledger.day(for: now)
        lastTick = now

        if enrichAPIs, ticks % 2 == 0 { pollAPIs() }
    }

    private func append(_ history: inout [Double], _ v: Double) {
        history.append(v)
        if history.count > Self.historyLength { history.removeFirst(history.count - Self.historyLength) }
    }

    // MARK: - Discovery

    private func rescanProcesses() {
        var found: [String: Tracked] = [:]
        for pid in ProcessInspector.allPIDs() where pid != getpid() {
            guard let path = ProcessInspector.path(pid) else { continue }
            let lower = path.lowercased()
            guard AIRuntimes.pathHints.contains(where: { lower.contains($0) }) else { continue }
            let args = ProcessInspector.arguments(pid) ?? [path]
            guard let kind = AIRuntimes.classify(path: path, args: args) else { continue }
            let key = kind.oneRowPerProcess ? "\(kind.rawValue):\(pid)" : kind.rawValue
            if var existing = found[key] {
                existing.pids.append(pid)
                // Prefer the process that carries model/port arguments.
                if existing.argModel == nil, let m = AIRuntimes.modelName(kind: kind, args: args) { existing.argModel = m }
                found[key] = existing
                continue
            }
            let modelPath = AIRuntimes.modelPath(kind: kind, args: args)
            var t = tracked[key] ?? Tracked(kind: kind, pids: [], args: args,
                                            argModel: AIRuntimes.modelName(kind: kind, args: args),
                                            port: AIRuntimes.port(kind: kind, args: args),
                                            host: AIRuntimes.loopbackHost(args: args),
                                            context: AIRuntimes.contextLength(args: args),
                                            modelBytes: AIRuntimes.modelBytes(path: modelPath),
                                            apiKey: AIRuntimes.apiKey(args: args))
            t.pids = [pid]
            found[key] = t
        }
        tracked = found
        let live = Set(found.values.flatMap(\.pids))
        lastUsage = lastUsage.filter { live.contains($0.key) }
    }

    // MARK: - Localhost API enrichment

    private func pollAPIs() {
        for (key, t) in tracked where !t.api.inFlight {
            guard let host = t.host, let port = t.port, let base = URL(string: "http://\(host):\(port)") else { continue }
            switch t.kind {
            case .llamaCpp, .vllm:
                tracked[key]?.api.inFlight = true
                let wantsSlots = t.kind == .llamaCpp
                fetch(base.appendingPathComponent("metrics"), key: t.apiKey) { [weak self] data in
                    guard let self else { return }
                    self.applyMetrics(data, key: key)
                    if wantsSlots {
                        self.fetch(base.appendingPathComponent("slots"), key: t.apiKey) { [weak self] slots in
                            self?.applySlots(slots, key: key)
                            self?.tracked[key]?.api.inFlight = false
                        }
                    } else {
                        self.tracked[key]?.api.inFlight = false
                    }
                }
            case .ollama:
                tracked[key]?.api.inFlight = true
                fetch(URL(string: "http://127.0.0.1:\(port)/api/ps")!, key: nil) { [weak self] data in
                    self?.applyModels(data.flatMap(AIRuntimes.parseOllamaPS), key: key)
                }
            case .lmStudio:
                tracked[key]?.api.inFlight = true
                fetch(URL(string: "http://127.0.0.1:\(port)/api/v0/models")!, key: nil) { [weak self] data in
                    self?.applyModels(data.flatMap(AIRuntimes.parseLMStudioModels), key: key)
                }
            default:
                continue
            }
        }
    }

    /// GET on loopback only; completion runs on the main queue with the body for HTTP 200, else nil.
    private func fetch(_ url: URL, key: String?, completion: @escaping (Data?) -> Void) {
        guard let host = url.host, ["127.0.0.1", "::1", "localhost"].contains(host) else { completion(nil); return }
        var req = URLRequest(url: url)
        if let key { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        session.dataTask(with: req) { data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async { completion(ok ? data : nil) }
        }.resume()
    }

    private func applyMetrics(_ data: Data?, key: String) {
        guard var t = tracked[key] else { return }
        guard let data, let names = t.kind.prometheusNames,
              let text = String(data: data, encoding: .utf8) else {
            t.api.reachable = data != nil ? true : false
            tracked[key] = t
            return
        }
        let m = AIRuntimes.parsePrometheus(text)
        let now = Date()
        let generated = m[names.generated] ?? 0
        let prompt = m[names.prompt] ?? 0
        if let prev = t.api.lastCounters {
            let dt = max(now.timeIntervalSince(prev.at), 0.001)
            t.api.tokensPerSecond = generated >= prev.generated ? (generated - prev.generated) / dt : 0
            t.api.promptTokensPerSecond = prompt >= prev.prompt ? (prompt - prev.prompt) / dt : 0
        }
        t.api.lastCounters = (generated, prompt, now)
        t.api.generated = generated
        t.api.running = m[names.running].map { Int($0) }
        t.api.reachable = true
        tracked[key] = t
    }

    private func applySlots(_ data: Data?, key: String) {
        guard let data, let slots = AIRuntimes.parseLlamaSlots(data) else { return }
        tracked[key]?.api.slotsBusy = slots.busy
        tracked[key]?.api.slotsTotal = slots.total
        tracked[key]?.api.slotContext = slots.slotContext
    }

    private func applyModels(_ models: [AIRuntimes.LoadedModel]?, key: String) {
        tracked[key]?.api.inFlight = false
        tracked[key]?.api.reachable = models != nil
        tracked[key]?.api.models = models ?? []
    }
}
