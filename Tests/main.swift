import Foundation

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
