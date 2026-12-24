import Foundation
import os

/// JSON that keeps its key order, which matters for both prompts and schemas.
public indirect enum J {
    case s(String), n(Double), b(Bool), a([J]), o([(String, J)])
    public var text: String {
        switch self {
        case .s(let v): return J.quote(v)
        case .n(let v): return v == v.rounded() ? String(Int(v)) : String(v)
        case .b(let v): return v ? "true" : "false"
        case .a(let v): return "[" + v.map(\.text).joined(separator: ",") + "]"
        case .o(let v): return "{" + v.map { J.quote($0.0) + ":" + $0.1.text }.joined(separator: ",") + "}"
        }
    }
    static func quote(_ s: String) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: s, options: [.fragmentsAllowed, .withoutEscapingSlashes]), encoding: .utf8)!
    }
}

public struct Settings: Sendable {
    public var decider = "d3.1-nano"
    public var thinker = "ahmadwaqar/holo-3.1:4b-q4"
    /// The community Holo package that was tested. A different build is refused until this is updated.
    public var thinkerDigest: String? = "5df62511559dd301d8409da375560c318a409d6d4966f2517d521d405a9aedc4"
    public init() {}
}

public struct Choice: Sendable { public let key: String; public let confidence: Double }

public enum Question {
    case choice(String, [(String, String)])
    case yesNo(String)
    var json: J {
        switch self {
        case .choice(let i, let c): return .o([("type", .s("choice")), ("instructions", .s(i)), ("criteria", .o(c.map { ($0.0, .s($0.1)) }))])
        case .yesNo(let i): return .o([("type", .s("noul")), ("instructions", .s(i))])
        }
    }
}

public struct Answers {
    let raw: [String: Any]
    public func choice(_ k: String) -> Choice? {
        guard let a = raw[k] as? [String: Any], let c = a["choice"] as? String else { return nil }
        return Choice(key: c, confidence: a["confidence"] as? Double ?? 0)
    }
    public func yes(_ k: String) -> Double { (raw[k] as? [String: Any])?["noul"] as? Double ?? 0 }
}

/// Talks only to Ollama on this Mac.
public final class Ollama: Sendable {
    public let settings: Settings
    let session: URLSession
    private let loads = OSAllocatedUnfairLock(initialState: 0)
    /// True when the thinker keeps being reloaded, meaning both models don't fit in memory right now.
    public var crowded: Bool { loads.withLock { $0 >= 2 } }
    public func begin() { loads.withLock { $0 = 0 } }
    /// Prints timings only, never content.
    static let trace = ProcessInfo.processInfo.environment["HASKAP_TRACE"] != nil
    static let base = "http://127.0.0.1:11434"

    public init(_ settings: Settings = Settings()) {
        self.settings = settings
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 90; c.connectionProxyDictionary = [:]
        session = URLSession(configuration: c)
    }

    func post(_ path: String, _ body: J) async throws -> [String: Any] {
        var r = URLRequest(url: URL(string: Self.base + path)!)
        r.httpMethod = "POST"; r.httpBody = Data(body.text.utf8)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let data: Data, t = Date()
        do { data = try await session.data(for: r).0 } catch let e as URLError {
            if e.code == .cancelled { throw CancellationError() }
            throw Stopped(e.code == .timedOut ? "The model took too long to answer." : "Ollama isn't running. Open the Ollama app, then try again.")
        }
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let l = o["load_duration"] as? Double, l > 1e9, o["eval_count"] != nil { loads.withLock { $0 += 1 } }
        if Self.trace {
            func f(_ k: String) -> String { String(format: "%.1f", (o[k] as? Double ?? 0) / 1e9) }
            print("   ·", path, String(format: "%.1fs", Date().timeIntervalSince(t)), "load", f("load_duration"), "read", o["prompt_eval_count"] ?? "-", f("prompt_eval_duration"), "write", o["eval_count"] ?? "-", f("eval_duration"), o["done_reason"] ?? "")
        }
        if let e = o["error"] as? String { throw Stopped("Ollama said: \(e.prefix(160))") }
        return o
    }

    /// What's missing before Haskap can run, or nil when ready.
    public func problem() async -> String? {
        guard !settings.thinker.contains("cloud"), !settings.decider.contains("cloud") else { return "Cloud models are turned off in Haskap." }
        guard let (d, _) = try? await session.data(from: URL(string: Self.base + "/api/tags")!),
              let list = ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["models"] as? [[String: Any]]
        else { return "Ollama isn't running. Open the Ollama app." }
        for name in [settings.decider, settings.thinker] {
            guard let m = list.first(where: { ($0["name"] as? String) == name || ($0["name"] as? String) == name + ":latest" })
            else { return "Missing model. In Terminal, run: ollama pull \(name)" }
            if name == settings.thinker, let want = settings.thinkerDigest, m["digest"] as? String != want {
                return "The Holo model has changed since it was tested, so Haskap won't use it."
            }
        }
        return nil
    }

    public func warm() async {
        async let a = try? decide("ready", ["q": .yesNo("Is this ready?")])
        async let b = try? post("/api/generate", .o([("model", .s(settings.thinker)), ("stream", .b(false)), ("keep_alive", .s("5m")), ("options", .o([("num_ctx", .n(4096))]))]))
        _ = await (a, b)
    }

    public func unloadThinker() async {
        _ = try? await post("/api/generate", .o([("model", .s(settings.thinker)), ("keep_alive", .n(0))]))
    }

    public func decide(_ state: String, _ questions: KeyValuePairs<String, Question>, images: [Data] = []) async throws -> Answers {
        var body: [(String, J)] = [("model", .s(settings.decider)), ("state", .s(state)), ("keep_alive", .s("30m")),
                                   ("questions", .o(questions.map { ($0.key, $0.value.json) }))]
        if !images.isEmpty { body.append(("images", .a(images.map { .s($0.base64EncodedString()) }))) }
        return Answers(raw: try await post("/v1/systemone", .o(body))["answers"] as? [String: Any] ?? [:])
    }

    /// One reply from the thinker. Without `think`, the prompt carries an already closed thinking
    /// section, because this model ignores Ollama's normal "off" setting.
    public func write(system: String, user: String, schema: J?, think: Bool, limit: Int, image: Data? = nil) async throws -> String {
        let opts = J.o([("temperature", .n(0)), ("num_predict", .n(Double(limit))), ("num_ctx", .n(4096))])
        var body: [(String, J)] = [("model", .s(settings.thinker)), ("stream", .b(false)), ("keep_alive", .s("5m")), ("options", opts)]
        if let schema { body.append(("format", schema)) }
        if think || image != nil {
            var m: [(String, J)] = [("role", .s("user")), ("content", .s(user))]
            if let image { m.append(("images", .a([.s(image.base64EncodedString())]))) }
            body += [("think", .b(false)), ("messages", .a((system.isEmpty ? [] : [.o([("role", .s("system")), ("content", .s(system))])]) + [.o(m)]))]
            let r = try await post("/api/chat", .o(body))
            return (r["message"] as? [String: Any])?["content"] as? String ?? ""
        }
        // Screen text must not be able to fake the end of a turn.
        func clean(_ s: String) -> String { s.replacingOccurrences(of: "<|", with: "< |").replacingOccurrences(of: "<think>", with: "").replacingOccurrences(of: "</think>", with: "") }
        body += [("raw", .b(true)), ("prompt", .s("<|im_start|>system\n\(clean(system))<|im_end|>\n<|im_start|>user\n\(clean(user))<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"))]
        return try await post("/api/generate", .o(body))["response"] as? String ?? ""
    }
}
