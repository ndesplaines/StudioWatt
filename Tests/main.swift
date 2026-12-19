import Foundation
import Network

// StudioWatt self-tests. Run with ./scripts/test.sh (uses a temporary STUDIOWATT_DATA_DIR).

var failures = 0
var passes = 0

func check(_ condition: @autoclosure () -> Bool, _ name: String, line: Int = #line) {
    if condition() {
        passes += 1
        print("  ✓ \(name)")
    } else {
        failures += 1
        print("  ✗ \(name)  (Tests/main.swift:\(line))")
    }
}

func approx(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) <= tol }

let fixtures = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Tests/Fixtures"
var eastern = Calendar(identifier: .gregorian)
eastern.timeZone = TimeZone(identifier: "America/New_York")!

func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
    eastern.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
}

// MARK: Formatting
print("Formatting")
check(Fmt.rate(0.17029, symbol: "$") == "17.029¢", "US rate shown in cents")
check(Fmt.rate(0.25, symbol: "€") == "€0.2500", "non-USD rate shown in currency units")
check(Fmt.money(1.5, symbol: "£") == "£1.50", "money formatting")
check(Fmt.bytes(1500) == "1.5 KB", "byte formatting")
check(Fmt.percent(0.426) == "43%", "percent formatting")
check(Clock.dayKey(date(2026, 3, 7), calendar: eastern) == "2026-03-07", "day key")

// MARK: Rate plans
print("Rate plans")
var cfg = RateConfig()
cfg.flatRate = 0.2
cfg.deliveryAdder = 0.05
var q = RateCalculator.quote(config: cfg, at: date(2026, 12, 18), calendar: eastern, live: nil)
check(approx(q.supply, 0.2) && approx(q.total, 0.25) && q.label == "Flat", "flat rate + delivery adder")

cfg.plan = RatePlan.seasonal
check(RateCalculator.quote(config: cfg, at: date(2026, 7, 4), calendar: eastern, live: nil).label == "Summer", "seasonal: July is summer")
check(approx(RateCalculator.quote(config: cfg, at: date(2026, 12, 18), calendar: eastern, live: nil).supply, cfg.winterRate), "seasonal: December uses winter rate")
check(RateCalculator.month(1, isWithin: 11, 3) && !RateCalculator.month(6, isWithin: 11, 3), "season range wraps year end")

cfg.plan = RatePlan.timeOfUse
check(RateCalculator.quote(config: cfg, at: date(2026, 12, 16, 17), calendar: eastern, live: nil).label == "Peak", "TOU: Wednesday 17:00 is peak")
check(RateCalculator.quote(config: cfg, at: date(2026, 12, 16, 22), calendar: eastern, live: nil).label == "Off-peak", "TOU: Wednesday 22:00 is off-peak")
check(RateCalculator.quote(config: cfg, at: date(2026, 12, 19, 17), calendar: eastern, live: nil).label == "Off-peak", "TOU: weekend off-peak when weekdays-only")
cfg.peakWeekdaysOnly = false
check(RateCalculator.quote(config: cfg, at: date(2026, 12, 19, 17), calendar: eastern, live: nil).label == "Peak", "TOU: weekend peak when not weekdays-only")
check(RateCalculator.hour(23, isWithin: 22, 6) && RateCalculator.hour(3, isWithin: 22, 6) && !RateCalculator.hour(12, isWithin: 22, 6), "TOU hours wrap midnight")

// MARK: Rhode Island Energy provider
print("Rhode Island Energy provider")
cfg = RateConfig()
cfg.plan = RatePlan.utility("ri-energy")
q = RateCalculator.quote(config: cfg, at: date(2026, 12, 18), calendar: eastern, live: nil)
check(approx(q.supply, 0.17029) && q.label == "Winter" && q.source.hasSuffix("published"), "published winter 2026-27 rate")
q = RateCalculator.quote(config: cfg, at: date(2026, 7, 1), calendar: eastern, live: nil)
check(approx(q.supply, 0.11092) && q.label == "Summer", "published summer 2026 rate")
q = RateCalculator.quote(config: cfg, at: date(2030, 12, 1), calendar: eastern, live: nil)
check(q.isEstimate && approx(q.supply, 0.17029), "unknown future winter falls back to latest winter rate")
let live = LiveRate(providerID: "ri-energy",
                    period: RatePeriod(startDay: "2026-10-01", endDay: "2027-03-31", supplyPerKWh: 0.165),
                    fetchedAt: Date(), sourceURL: "test")
q = RateCalculator.quote(config: cfg, at: date(2026, 12, 18), calendar: eastern, live: live)
check(approx(q.supply, 0.165) && q.source.hasSuffix("live"), "live rate takes precedence")

let provider = RhodeIslandEnergyProvider()
if let html = try? String(contentsOfFile: "\(fixtures)/empowerri-rate-card.html", encoding: .utf8) {
    let p = provider.parse(html: html, today: date(2026, 12, 18), calendar: eastern)
    check(p == RatePeriod(startDay: "2026-10-01", endDay: "2027-03-31", supplyPerKWh: 0.17029), "parses EmpowerRI standard offer row")
} else {
    check(false, "fixture empowerri-rate-card.html readable")
}
let inputOnly = #"<input class="string optional" type="text" value="0.12345" name="rate_card[current_rate]" id="rate_card_current_rate" />"#
check(provider.parse(html: inputOnly, today: date(2026, 7, 1), calendar: eastern)
      == RatePeriod(startDay: "2026-04-01", endDay: "2026-09-30", supplyPerKWh: 0.12345), "falls back to input value + current season window")
check(provider.parse(html: "<html>maintenance</html>", today: Date(), calendar: eastern) == nil, "rejects pages without a rate")

// MARK: Energy ledger
print("Energy ledger")
let ledger = EnergyLedger()
let flatQuote = RateQuote(label: "Flat", symbol: "", supply: 0.15, delivery: 0.05, source: "test", isEstimate: false)
let now = Date()
for i in 0..<3600 {
    ledger.record(wallW: 100, dcW: 90, peakWallW: i == 10 ? 250 : 100, seconds: 1,
                  at: now.addingTimeInterval(Double(i) - 3600), quote: flatQuote)
}
ledger.flush()
let total = ledger.allDays().reduce(0) { $0 + $1.kWh }
let cost = ledger.allDays().reduce(0) { $0 + $1.costUSD }
check(approx(total, 0.1, 1e-9), "100 W for one hour = 0.1 kWh")
check(approx(cost, 0.02, 1e-9), "0.1 kWh × 0.20/kWh = 0.02")
check(ledger.allDays().contains { $0.peakWallW == 250 }, "peak watts recorded")
let logs = (try? FileManager.default.contentsOfDirectory(atPath: AppPaths.minuteLogs.path)) ?? []
check(!logs.isEmpty, "per-minute audit CSV written")
check(FileManager.default.fileExists(atPath: AppPaths.ledger.path), "ledger.json persisted")

// MARK: Report
print("Tax report")
let report = ReportExporter.makeCSV(days: [DayRecord(date: "2026-12-01", wallWh: 2000, costUSD: 10, trackedSeconds: 86400)],
                                    year: 2026, businessUsePercent: 50)
check(report.contains("2026-12-01,24.00,2.0000"), "daily row")
check(report.contains("TOTAL,24.00,2.000,10.00,5.00"), "totals with 50% business use")
check(!report.contains("North Kingstown"), "report has no hard-coded location")

// MARK: Local AI
print("Local AI runtimes")
let llamaArgs = ["/Users/me/models/bin/llama-server", "-m", "/Users/me/models/q/Qwen4-35B-A3B-IQ3_S-00001-of-00002.gguf",
                 "-ngl", "99", "-c", "65536", "-np", "2", "--host", "127.0.0.1", "--port", "8091", "--metrics"]
check(AIRuntimes.classify(path: "/Users/me/models/bin/llama-server", args: llamaArgs) == .llamaCpp, "classifies llama-server")
check(AIRuntimes.modelName(kind: .llamaCpp, args: llamaArgs) == "Qwen4-35B-A3B-IQ3_S", "model name strips .gguf and shard suffix")
check(AIRuntimes.modelName(kind: .llamaCpp, args: llamaArgs + ["--alias", "qwen4"]) == "qwen4", "alias wins over file name")
check(AIRuntimes.port(kind: .llamaCpp, args: llamaArgs) == 8091 && AIRuntimes.contextLength(args: llamaArgs) == 65536, "port and context from args")
check(AIRuntimes.port(kind: .llamaCpp, args: ["llama-cli", "-p", "hello"]) == 8080, "-p is a prompt, not a port")
check(AIRuntimes.value(of: ["--port"], in: ["x", "--port=9000"]) == "9000", "--flag=value form")
check(AIRuntimes.loopbackHost(args: ["x", "--host", "0.0.0.0"]) == "127.0.0.1", "0.0.0.0 queried via loopback")
check(AIRuntimes.loopbackHost(args: ["x", "--host", "192.168.1.20"]) == nil, "non-loopback hosts are never queried")
check(AIRuntimes.classify(path: "/Applications/Ollama.app/Contents/Resources/ollama", args: ["ollama", "serve"]) == .ollama, "classifies Ollama")
check(AIRuntimes.classify(path: "/Users/me/.lmstudio/bin/lms", args: ["lms"]) == .lmStudio, "classifies LM Studio")
check(AIRuntimes.classify(path: "/opt/homebrew/bin/python3.12",
                          args: ["python3.12", "/Users/me/.venv/bin/mlx_lm.server", "--model", "mlx-community/Llama-3.2-3B-Instruct-4bit"]) == .mlx,
      "classifies MLX server")
check(AIRuntimes.modelName(kind: .mlx, args: ["python", "mlx_lm.server", "--model", "mlx-community/Llama-3.2-3B-Instruct-4bit"])
      == "Llama-3.2-3B-Instruct-4bit", "MLX model name from repo id")
check(AIRuntimes.classify(path: "/usr/bin/python3", args: ["python3", "-m", "vllm.entrypoints.openai.api_server"]) == .vllm, "classifies vLLM")
check(AIRuntimes.classify(path: "/Users/me/models/.venv/bin/python",
                          args: ["python", "/Users/me/models/.venv/bin/litellm", "--port", "4010"]) == nil, "ignores LiteLLM gateway")
check(AIRuntimes.classify(path: "/Users/me/models/.venv/bin/python",
                          args: ["python", "uvicorn", "router.router:app"]) == nil, "ignores generic uvicorn apps")
check(AIRuntimes.classify(path: "/usr/bin/python3", args: ["python3", "exodus.py"]) == nil, "no false positive on 'exo' substrings")

let prom = AIRuntimes.parsePrometheus("""
# HELP llamacpp:tokens_predicted_total Number of generation tokens processed.
# TYPE llamacpp:tokens_predicted_total counter
llamacpp:tokens_predicted_total 274
llamacpp:prompt_tokens_total 254
llamacpp:requests_processing 1
vllm:num_requests_running{model_name="a"} 2
vllm:num_requests_running{model_name="b"} 3
""")
check(prom["llamacpp:tokens_predicted_total"] == 274 && prom["llamacpp:requests_processing"] == 1, "Prometheus counters")
check(prom["vllm:num_requests_running"] == 5, "Prometheus labels stripped and summed")

let ollama = AIRuntimes.parseOllamaPS(#"{"models":[{"name":"llama3.2:3b","size":3400000000,"size_vram":3400000000,"context_length":8192}]}"#.data(using: .utf8)!)
check(ollama == [AIRuntimes.LoadedModel(name: "llama3.2:3b", bytes: 3_400_000_000, vramBytes: 3_400_000_000, context: 8192)], "Ollama /api/ps")
check(AIRuntimes.parseOllamaPS(#"{"models":[]}"#.data(using: .utf8)!)?.isEmpty == true, "Ollama with no models loaded")
let lms = AIRuntimes.parseLMStudioModels(#"{"data":[{"id":"qwen2.5-7b","state":"loaded","max_context_length":32768},{"id":"phi-4","state":"not-loaded"}]}"#.data(using: .utf8)!)
check(lms?.map(\.name) == ["qwen2.5-7b"] && lms?.first?.context == 32768, "LM Studio loaded models only")
let slots = AIRuntimes.parseLlamaSlots(#"[{"id":0,"n_ctx":32768,"is_processing":true},{"id":1,"n_ctx":32768,"is_processing":false}]"#.data(using: .utf8)!)
check(slots?.busy == 1 && slots?.total == 2 && slots?.slotContext == 32768, "llama.cpp /slots")
check(ProcessInspector.parsePID("pid 5598, llama-server") == 5598 && ProcessInspector.parsePID("kernel") == nil, "GPU client pid parsing")
check(Fmt.count(65536) == "64k" && Fmt.count(4000) == "4k" && Fmt.compact(1_260_000) == "1.3M", "context / token formatting")
check(EnergyModelSampler.joules(per: "nJ") == 1e-9 && EnergyModelSampler.joules(per: "mJ") == 1e-3, "IOReport unit conversion")

let aiLedger = EnergyLedger()
let aiQuote = RateQuote(label: "Flat", symbol: "", supply: 0.2, delivery: 0, source: "test", isEstimate: false)
aiLedger.recordAI(watts: 50, seconds: 3600, at: now, quote: aiQuote)
check(approx(aiLedger.day(for: now).aiKWh, 0.05, 1e-9) && approx(aiLedger.day(for: now).aiCostUSD ?? 0, 0.01, 1e-9), "AI energy and cost recorded per day")
let aiReport = ReportExporter.makeCSV(days: [DayRecord(date: "2026-12-02", wallWh: 1000, costUSD: 1, trackedSeconds: 3600, aiWh: 400, aiCostUSD: 0.4)],
                                      year: 2026, businessUsePercent: 100)
check(aiReport.contains("TOTAL,1.00,1.000,1.00,1.00,0.400,0.40"), "report includes AI kWh and cost")

let aiMonitor = AIMonitor(rates: RateEngine(), ledger: EnergyLedger())
aiMonitor.enrichAPIs = false
aiMonitor.sampleNow()
Thread.sleep(forTimeInterval: 0.5)
let detected = aiMonitor.sampleNow()
check(detected.allSatisfy { (0...1).contains($0.gpuFraction) && (0...1).contains($0.cpuFraction) && $0.watts >= 0 }, "live AI servers have sane metrics (\(detected.map(\.title).joined(separator: ", ")))")

// MARK: Model control
print("Model control (wake / sleep)")
let launchList = "PID\tStatus\tLabel\n5598\t0\tcom.local-models.qwen4\n-\t0\tcom.example.idle\n10112\t0\tcom.local-models.router\n"
let labels = ModelControlLogic.parseLaunchctlList(launchList)
check(labels["com.local-models.qwen4"] == 5598 && labels["com.example.idle"] == nil, "parses launchctl list (running services only)")
check(ModelControlLogic.parseLaunchctlPrintPath("gui/501/x = {\n\tactive count = 1\n\tpath = /Users/me/Library/LaunchAgents/x.plist\n\tstate = running\n}")
      == "/Users/me/Library/LaunchAgents/x.plist", "parses launchctl print path")

var qwenServer = AIServer(id: "llamaCpp:5598", kind: .llamaCpp, models: ["qwen4-35b-a3b"], pids: [5598], port: 8091)
qwenServer.apiKey = "local-secret"
let qwenProfile = ModelProfile(name: "qwen4-35b-a3b", kind: .launchAgent, launchLabel: "com.local-models.qwen4", port: 8091, autoDiscovered: true)
let ollamaProfile = ModelProfile(name: "llama3.2", kind: .ollama, ollamaModel: "llama3.2", port: 11434, keySource: .none)
let ollamaServer = AIServer(id: "ollama", kind: .ollama, models: ["llama3.2:latest"], pids: [77], port: 11434)
var rowsOut = ModelControlLogic.rows(servers: [qwenServer], profiles: [ollamaProfile, qwenProfile], states: [:], labelPIDs: labels)
check(rowsOut.count == 2 && rowsOut[0].profile?.id == qwenProfile.id && rowsOut[0].isAwake && !rowsOut[1].isAwake,
      "profiles match servers by launchd pid; awake rows first")
rowsOut = ModelControlLogic.rows(servers: [qwenServer, ollamaServer], profiles: [ollamaProfile], states: [:], labelPIDs: [:])
check(rowsOut.count == 2 && rowsOut.contains { $0.profile?.id == ollamaProfile.id && $0.isAwake }, "Ollama profile matches a loaded model (:latest normalized)")
check(ModelControlLogic.rows(servers: [], profiles: [qwenProfile], states: [:], labelPIDs: [:]).first?.isAwake == false, "sleeping profile stays listed")

let qwenRow = AIRow(id: "q", server: qwenServer, profile: qwenProfile, state: .ready)
let qwenAccess = ModelControlLogic.access(for: qwenRow)
check(qwenAccess?.baseURL == "http://127.0.0.1:8091/v1" && qwenAccess?.key == "local-secret" && qwenAccess?.model == "qwen4-35b-a3b",
      "local endpoint, server key and model id")
var routed = qwenProfile
routed.baseURL = "http://127.0.0.1:4000/v1"
routed.modelID = "auto"
let routedAccess = ModelControlLogic.access(for: AIRow(id: "r", server: qwenServer, profile: routed, state: .ready))
check(routedAccess?.baseURL == "http://127.0.0.1:4000/v1" && routedAccess?.upstreamPort == 4000 && routedAccess?.model == "auto",
      "base URL override (e.g. a local router) changes the shared upstream")
check(ModelControlLogic.access(for: AIRow(id: "o", server: nil, profile: ollamaProfile, state: .ready))?.baseURL == "http://127.0.0.1:11434/v1",
      "Ollama endpoint")
let env = ModelControlLogic.envSnippet(qwenAccess!, keyOverride: "sk-lan-x", baseOverride: "http://192.168.1.20:8790/v1")
check(env.contains("OPENAI_BASE_URL=\"http://192.168.1.20:8790/v1\"") && env.contains("OPENAI_API_KEY=\"sk-lan-x\"") && env.contains("OPENAI_MODEL=\"qwen4-35b-a3b\""),
      "env snippet for harnesses")
check(ModelControlLogic.substitute("llama-server --port {PORT} --api-key {API_KEY}", key: "k1", port: 9000)
      == "llama-server --port 9000 --api-key k1", "start command placeholders")

let pid1 = UUID()
let k1 = KeyVault.generatedKey(profileID: pid1)
check(k1.hasPrefix("sk-local-") && k1.count > 40 && KeyVault.generatedKey(profileID: pid1) == k1, "generated key is stable")
check(KeyVault.generatedKey(profileID: pid1, regenerate: true) != k1, "regenerated key differs")
let perms = (try? FileManager.default.attributesOfItem(atPath: KeyVault.directory.appendingPathComponent("\(pid1.uuidString).key").path)[.posixPermissions] as? NSNumber)?.intValue
check(perms == 0o600, "key files are 0600")
let netKey = KeyVault.networkKey()
check(netKey.hasPrefix("sk-lan-") && KeyVault.networkKey() == netKey && KeyVault.networkKey(regenerate: true) != netKey, "network key generate / rotate")

// MARK: Network sharing
print("Network sharing")
func v4(_ s: String) -> [UInt8] { s.split(separator: ".").compactMap { UInt8($0) } }
check(ShareLogic.isPrivate(v4("192.168.1.5"), allowTailscale: false) && ShareLogic.isPrivate(v4("10.0.0.1"), allowTailscale: false)
      && ShareLogic.isPrivate(v4("172.20.1.1"), allowTailscale: false), "RFC 1918 addresses allowed")
check(!ShareLogic.isPrivate(v4("172.32.0.1"), allowTailscale: true) && !ShareLogic.isPrivate(v4("8.8.8.8"), allowTailscale: true), "public addresses rejected")
check(ShareLogic.isPrivate(v4("100.101.1.1"), allowTailscale: true) && !ShareLogic.isPrivate(v4("100.101.1.1"), allowTailscale: false), "Tailscale range is opt-in")
let loop6: [UInt8] = Array(repeating: 0, count: 15) + [1]
let ula: [UInt8] = [0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0] + Array(repeating: 0, count: 9) + [1]
let public6: [UInt8] = [0x20, 0x01, 0x48, 0x60] + Array(repeating: 0, count: 11) + [0x88]
let mapped: [UInt8] = Array(repeating: 0, count: 10) + [0xff, 0xff, 192, 168, 1, 2]
check(ShareLogic.isPrivate(loop6, allowTailscale: false) && ShareLogic.isPrivate(ula, allowTailscale: false)
      && ShareLogic.isPrivate(mapped, allowTailscale: false) && !ShareLogic.isPrivate(public6, allowTailscale: true), "IPv6 rules")
check(ShareLogic.isAllowedPath(method: "POST", path: "/v1/chat/completions") && ShareLogic.isAllowedPath(method: "GET", path: "/v1/models")
      && ShareLogic.isAllowedPath(method: "GET", path: "/health"), "OpenAI-compatible paths allowed")
check(!ShareLogic.isAllowedPath(method: "POST", path: "/slots?action=save") && !ShareLogic.isAllowedPath(method: "GET", path: "/props")
      && !ShareLogic.isAllowedPath(method: "POST", path: "/api/generate") && !ShareLogic.isAllowedPath(method: "GET", path: "/v1/../slots")
      && !ShareLogic.isAllowedPath(method: "DELETE", path: "/v1/models"), "admin endpoints and traversal blocked")
let rawHead = Data("POST /v1/chat/completions HTTP/1.1\r\nHost: studio.local:8790\r\nAuthorization: Bearer sk-lan-abc\r\nContent-Type: application/json\r\nConnection: keep-alive".utf8)
let parsed = ShareLogic.parseHead(rawHead)
check(parsed?.method == "POST" && parsed?.target == "/v1/chat/completions" && parsed.flatMap(ShareLogic.presentedKey) == "sk-lan-abc", "parses request head and bearer key")
check(ShareLogic.presentedKey(ShareLogic.parseHead(Data("POST /v1/messages HTTP/1.1\r\nx-api-key: k2".utf8))!) == "k2", "x-api-key accepted")
check(ShareLogic.constantTimeEquals("abc", "abc") && !ShareLogic.constantTimeEquals("abc", "abd") && !ShareLogic.constantTimeEquals("abc", "abcd"), "constant-time key compare")
let rewritten = String(decoding: ShareLogic.upstreamHead(parsed!, port: 8091, key: "local-secret"), as: UTF8.self)
check(rewritten.contains("Authorization: Bearer local-secret") && !rewritten.contains("sk-lan-abc") && rewritten.contains("Host: 127.0.0.1:8091")
      && rewritten.contains("Connection: close") && rewritten.contains("Content-Type: application/json") && !rewritten.contains("keep-alive"),
      "upstream request swaps keys, pins host, one request per connection")

/// Minimal streaming upstream: echoes the Authorization header it received as two SSE events.
final class FakeUpstream {
    let listener: NWListener
    var port: UInt16 = 0
    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { c in
            c.start(queue: .global())
            FakeUpstream.serve(c, Data())
        }
        listener.start(queue: .global())
        _ = ready.wait(timeout: .now() + 5)
        port = listener.port?.rawValue ?? 0
    }
    static func serve(_ c: NWConnection, _ buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, _ in
            var b = buffer
            if let data { b.append(data) }
            guard let r = b.range(of: Data("\r\n\r\n".utf8)) else { if !done { serve(c, b) }; return }
            let head = String(decoding: b[..<r.lowerBound], as: UTF8.self)
            let auth = head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("authorization:") } ?? "no-auth"
            let first = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\ndata: \(auth)\n\n"
            c.send(content: Data(first.utf8), completion: .contentProcessed { _ in
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
                    c.send(content: Data("data: [DONE]\n\n".utf8), contentContext: .finalMessage, isComplete: true,
                           completion: .contentProcessed { _ in c.cancel() })
                }
            })
        }
    }
}

func http(_ method: String, _ url: String, key: String?) -> (status: Int, body: String) {
    var req = URLRequest(url: URL(string: url)!, timeoutInterval: 10)
    req.httpMethod = method
    if let key { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
    if method == "POST" {
        req.httpBody = Data("{\"model\":\"m\",\"stream\":true}".utf8)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    let cfg = URLSessionConfiguration.ephemeral
    cfg.connectionProxyDictionary = [:]
    let sem = DispatchSemaphore(value: 0)
    var result = (status: -1, body: "")
    URLSession(configuration: cfg).dataTask(with: req) { data, response, error in
        result = ((response as? HTTPURLResponse)?.statusCode ?? -1,
                  data.map { String(decoding: $0, as: UTF8.self) } ?? (error?.localizedDescription ?? ""))
        sem.signal()
    }.resume()
    _ = sem.wait(timeout: .now() + 15)
    return result
}

if let fake = try? FakeUpstream(), fake.port != 0 {
    let proxy = ShareProxy()
    proxy.configure(upstream: .init(port: Int(fake.port), key: "upstream-secret"), key: "net-key", allowTailscale: true)
    try? proxy.start(port: 0)
    var bound: UInt16?
    for _ in 0..<50 where bound == nil { Thread.sleep(forTimeInterval: 0.05); bound = proxy.currentPort() }
    if let bound {
        let base = "http://127.0.0.1:\(bound)"
        let ok = http("POST", "\(base)/v1/chat/completions", key: "net-key")
        check(ok.status == 200 && ok.body.contains("Bearer upstream-secret") && ok.body.contains("[DONE]") && !ok.body.contains("net-key"),
              "proxy streams the full response and swaps the network key for the server key")
        check(http("GET", "\(base)/v1/models", key: "wrong").status == 401, "wrong key → 401")
        check(http("GET", "\(base)/v1/models", key: nil).status == 401, "missing key → 401")
        check(http("POST", "\(base)/slots", key: "net-key").status == 403, "admin endpoint → 403")
        proxy.configure(upstream: nil, key: "net-key", allowTailscale: true)
        check(http("GET", "\(base)/v1/models", key: "net-key").status == 503, "asleep model → 503 with retry")
        proxy.configure(upstream: .init(port: 1, key: nil), key: "net-key", allowTailscale: true)
        check(http("GET", "\(base)/v1/models", key: "net-key").status == 503, "unreachable upstream → 503")
    } else {
        check(false, "share proxy binds a port")
    }
    proxy.stop()
    fake.listener.cancel()
} else {
    check(false, "fake upstream server starts")
}

// MARK: Hardware
print("Hardware")
check(SystemInfo.familyName(for: "MacBookPro18,1") == "MacBook Pro", "family name: MacBook Pro")
check(SystemInfo.familyName(for: "Macmini9,1") == "Mac mini", "family name: Mac mini")
check(!SystemInfo.productName.isEmpty, "product name detected (\(SystemInfo.productName))")

let util = UtilizationMonitor()
util.sampleNow()
Thread.sleep(forTimeInterval: 0.5)
let s = util.sampleNow()
check((0...1).contains(s.cpu), "CPU utilization in range (\(Fmt.percent(s.cpu)))")
check(s.cores.count == Int(SystemInfo.sysctlUInt64("hw.logicalcpu") ?? 0), "one bar per logical core (\(s.cores.count))")
check(s.memoryTotalBytes > 0 && s.memoryUsedBytes <= s.memoryTotalBytes, "memory used ≤ total")
check(s.diskReadBps >= 0 && s.netInBps >= 0, "throughput non-negative")

if let smc = SMC() {
    let w = smc.readDouble("PDTR") ?? smc.readDouble("PSTR")
    check(w.map { $0.isFinite && $0 >= 0 } ?? true, "SMC power reads sane (\(w.map { String(format: "%.1f W", $0) } ?? "no power keys"))")
} else {
    print("  – SMC unavailable (virtual machine?) – skipping sensor test")
}

print("\n\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
