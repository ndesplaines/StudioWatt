import Foundation

/// Local AI runtimes StudioWatt recognizes.
enum AIRuntimeKind: String, CaseIterable, Codable {
    case llamaCpp, ollama, lmStudio, mlx, vllm, koboldcpp, localAI, gpt4all, exo, whisper, comfyUI, drawThings, diffusionBee

    var displayName: String {
        switch self {
        case .llamaCpp: return "llama.cpp"
        case .ollama: return "Ollama"
        case .lmStudio: return "LM Studio"
        case .mlx: return "MLX"
        case .vllm: return "vLLM"
        case .koboldcpp: return "KoboldCpp"
        case .localAI: return "LocalAI"
        case .gpt4all: return "GPT4All"
        case .exo: return "exo"
        case .whisper: return "Whisper"
        case .comfyUI: return "ComfyUI"
        case .drawThings: return "Draw Things"
        case .diffusionBee: return "DiffusionBee"
        }
    }

    /// One widget row per process (servers) vs. one row per application (multi-process apps).
    var oneRowPerProcess: Bool {
        switch self {
        case .llamaCpp, .mlx, .vllm, .koboldcpp, .whisper: return true
        default: return false
        }
    }

    var defaultPort: Int? {
        switch self {
        case .llamaCpp, .mlx, .localAI: return 8080
        case .ollama: return 11434
        case .lmStudio: return 1234
        case .vllm: return 8000
        case .koboldcpp: return 5001
        case .exo: return 52415
        case .comfyUI: return 8188
        default: return nil
        }
    }

    /// Prometheus metric names: (generated tokens counter, prompt tokens counter, running requests gauge).
    var prometheusNames: (generated: String, prompt: String, running: String)? {
        switch self {
        case .llamaCpp: return ("llamacpp:tokens_predicted_total", "llamacpp:prompt_tokens_total", "llamacpp:requests_processing")
        case .vllm: return ("vllm:generation_tokens_total", "vllm:prompt_tokens_total", "vllm:num_requests_running")
        default: return nil
        }
    }
}

/// Pure helpers (unit-tested in Tests/main.swift).
enum AIRuntimes {
    /// Substrings that make a process worth inspecting further (cheap pre-filter on the executable path).
    static let pathHints = ["llama", "ollama", "lm studio", ".lmstudio", "/lms", "python", "mlx", "vllm", "kobold",
                            "local-ai", "localai", "gpt4all", "/exo", "whisper", "comfy", "draw things", "diffusionbee"]

    static func classify(path: String, args: [String]) -> AIRuntimeKind? {
        let lowerPath = path.lowercased()
        let base = (path as NSString).lastPathComponent.lowercased()
        let tokens = args.dropFirst().map { $0.lowercased() }
        let joined = tokens.joined(separator: " ")

        if lowerPath.contains("/ollama.app/") || base == "ollama" || base.hasPrefix("ollama_llama_server") { return .ollama }
        if lowerPath.contains("/lm studio.app/") || lowerPath.contains("/.lmstudio/") || base == "lms" { return .lmStudio }
        if lowerPath.contains("/draw things.app/") { return .drawThings }
        if lowerPath.contains("/diffusionbee.app/") { return .diffusionBee }
        if base.hasPrefix("llama-server") || base == "llama-cli" || base == "llama-run" || base == "llamafile" || base.hasSuffix(".llamafile") {
            return .llamaCpp
        }
        if base.contains("koboldcpp") || joined.contains("koboldcpp") { return .koboldcpp }
        if base == "local-ai" || base == "localai" { return .localAI }
        if base.contains("gpt4all") || lowerPath.contains("/gpt4all") { return .gpt4all }
        if base.hasPrefix("whisper-server") || base == "whisper-cli" { return .whisper }

        let isScripted = base.hasPrefix("python") || base == "uv" || base.hasPrefix("mlx")
        guard isScripted else { return nil }
        let names = tokens.map { ($0 as NSString).lastPathComponent }
        if joined.contains("mlx_lm") || joined.contains("mlx-lm") || joined.contains("mlx_vlm") || joined.contains("mlx_whisper")
            || base.hasPrefix("mlx_lm") { return .mlx }
        if names.contains("vllm") || joined.contains("vllm.entrypoints") { return .vllm }
        if names.contains("exo") || joined.contains("-m exo") { return .exo }
        if lowerPath.contains("comfyui") || joined.contains("comfyui") { return .comfyUI }
        if names.contains(where: { $0.hasPrefix("whisper") }) { return .whisper }
        return nil
    }

    /// Value of the first matching flag, supporting "--flag value" and "--flag=value".
    static func value(of flags: [String], in args: [String]) -> String? {
        for (i, arg) in args.enumerated() {
            for flag in flags {
                if arg == flag, i + 1 < args.count { return args[i + 1] }
                if arg.hasPrefix(flag + "=") { return String(arg.dropFirst(flag.count + 1)) }
            }
        }
        return nil
    }

    static func modelPath(kind: AIRuntimeKind, args: [String]) -> String? {
        switch kind {
        case .vllm:
            if let i = args.firstIndex(of: "serve"), i + 1 < args.count, !args[i + 1].hasPrefix("-") { return args[i + 1] }
            return value(of: ["--model"], in: args)
        default:
            return value(of: ["-m", "--model", "--model-path", "-hf", "--hf-repo"], in: args)
        }
    }

    /// Human-readable model name: alias, else the weights file/repo name without extension or shard suffix.
    static func modelName(kind: AIRuntimeKind, args: [String]) -> String? {
        if let alias = value(of: ["--alias", "-a", "--served-model-name"], in: args), !alias.isEmpty { return alias }
        guard let raw = modelPath(kind: kind, args: args) else { return nil }
        var name = (raw as NSString).lastPathComponent
        for ext in [".gguf", ".bin", ".safetensors"] where name.lowercased().hasSuffix(ext) { name = String(name.dropLast(ext.count)) }
        if let r = name.range(of: #"-\d{5}-of-\d{5}$"#, options: .regularExpression) { name.removeSubrange(r) }
        return name.isEmpty ? nil : name
    }

    static func port(kind: AIRuntimeKind, args: [String]) -> Int? {
        value(of: ["--port"], in: args).flatMap(Int.init) ?? kind.defaultPort
    }

    static func contextLength(args: [String]) -> Int? {
        value(of: ["-c", "--ctx-size", "--max-model-len", "--contextsize", "--num-ctx"], in: args).flatMap(Int.init)
    }

    /// Loopback host to query, or nil if the server listens only on a non-local address.
    static func loopbackHost(args: [String]) -> String? {
        let host = value(of: ["--host"], in: args) ?? "127.0.0.1"
        switch host {
        case "127.0.0.1", "localhost", "0.0.0.0", "::", "[::]": return "127.0.0.1"
        case "::1", "[::1]": return "[::1]"
        default: return nil
        }
    }

    /// API key referenced on the server's own command line (--api-key or --api-key-file).
    static func apiKey(args: [String]) -> String? {
        if let key = value(of: ["--api-key"], in: args) {
            return key.split(separator: ",").first.map(String.init)
        }
        if let file = value(of: ["--api-key-file"], in: args),
           let contents = try? String(contentsOfFile: (file as NSString).expandingTildeInPath, encoding: .utf8) {
            return contents.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    /// On-disk size of the model weights, summing split GGUF shards or a model directory.
    static func modelBytes(path: String?) -> UInt64? {
        guard let raw = path else { return nil }
        let path = (raw as NSString).expandingTildeInPath
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir) else { return nil }
        func size(_ p: String) -> UInt64 { (try? fm.attributesOfItem(atPath: p)[.size] as? NSNumber)?.uint64Value ?? 0 }
        if isDir.boolValue {
            let files = (try? fm.contentsOfDirectory(atPath: path)) ?? []
            let weights = files.filter { $0.hasSuffix(".safetensors") || $0.hasSuffix(".gguf") || $0.hasSuffix(".bin") }
            let total = weights.reduce(UInt64(0)) { $0 + size((path as NSString).appendingPathComponent($1)) }
            return total > 0 ? total : nil
        }
        let file = (path as NSString).lastPathComponent
        if let r = file.range(of: #"-\d{5}-of-\d{5}\.gguf$"#, options: .regularExpression) {
            let prefix = String(file[..<r.lowerBound])
            let dir = (path as NSString).deletingLastPathComponent
            let shards = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter {
                $0.hasPrefix(prefix) && $0.range(of: #"-\d{5}-of-\d{5}\.gguf$"#, options: .regularExpression) != nil
            }
            return shards.reduce(UInt64(0)) { $0 + size((dir as NSString).appendingPathComponent($1)) }
        }
        return size(path)
    }

    // MARK: API response parsers

    /// Prometheus text exposition → metric name (labels stripped, duplicates summed) → value.
    static func parsePrometheus(_ text: String) -> [String: Double] {
        var out: [String: Double] = [:]
        for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 2, let value = Double(parts[1]) else { continue }
            let name = String(parts[0].split(separator: "{").first ?? parts[0])
            out[name, default: 0] += value
        }
        return out
    }

    struct LoadedModel: Equatable {
        var name: String
        var bytes: UInt64?
        var vramBytes: UInt64?
        var context: Int?
    }

    /// Ollama GET /api/ps
    static func parseOllamaPS(_ data: Data) -> [LoadedModel]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["models"] as? [[String: Any]] else { return nil }
        return models.map {
            LoadedModel(name: ($0["name"] as? String) ?? ($0["model"] as? String) ?? "model",
                        bytes: ($0["size"] as? NSNumber)?.uint64Value,
                        vramBytes: ($0["size_vram"] as? NSNumber)?.uint64Value,
                        context: ($0["context_length"] as? NSNumber)?.intValue)
        }
    }

    /// LM Studio GET /api/v0/models (only models whose state is "loaded").
    static func parseLMStudioModels(_ data: Data) -> [LoadedModel]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["data"] as? [[String: Any]] else { return nil }
        return models.filter { ($0["state"] as? String) == "loaded" }.map {
            LoadedModel(name: ($0["id"] as? String) ?? "model", bytes: nil, vramBytes: nil,
                        context: ($0["loaded_context_length"] as? NSNumber)?.intValue ?? ($0["max_context_length"] as? NSNumber)?.intValue)
        }
    }

    /// llama.cpp GET /slots → (busy, total, per-slot context).
    static func parseLlamaSlots(_ data: Data) -> (busy: Int, total: Int, slotContext: Int?)? {
        guard let slots = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        let busy = slots.filter { ($0["is_processing"] as? Bool) == true }.count
        return (busy, slots.count, (slots.first?["n_ctx"] as? NSNumber)?.intValue)
    }
}
