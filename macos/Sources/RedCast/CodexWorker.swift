import Foundation

struct AvailableModel: Codable, Identifiable, Sendable {
    let id: String
    let title: String
    let efforts: [String]
    let vision: Bool
    let primary: Bool

    var menuLabel: String { title + (primary ? "  ·  по умолчанию" : "") }
    func effective(_ selected: String) -> String {
        guard let first = efforts.first, let last = efforts.last else { return selected }
        switch selected {
        case "low": return first
        case "high": return last
        default:
            let order = ["none","minimal","low","medium","high","xhigh","max"]
            func distance(_ id: String) -> Int { abs((order.firstIndex(of:id) ?? 3) - 3) }
            return efforts.min { distance($0) < distance($1) } ?? selected
        }
    }
}

private struct BridgeEvent: Decodable {
    struct Meta: Decodable { let title: String; let effort: String }
    var models: [AvailableModel]?
    var meta: Meta?
    var error: String?
    var fallback: Bool?
    var done: Bool?
    var delta: String?
}

/// Only an idle process is cached. Every question gets a fresh ephemeral thread.
final class CodexWorker: @unchecked Sendable {
    let process: Process
    let input = Pipe()
    let output = Pipe()
    let folder: URL
    let created = Date()

    /// /usr/bin/python3 is only a stub until Command Line Tools or Xcode are installed:
    /// running it would pop up the installer, so look for the real interpreter behind it.
    static var installed: Bool {
        guard Bundle.main.url(forResource:"account_bridge", withExtension:"py") != nil,
              FileManager.default.isExecutableFile(atPath:"/usr/bin/python3") else { return false }
        let fm = FileManager.default
        if fm.isExecutableFile(atPath:"/Library/Developer/CommandLineTools/usr/bin/python3") { return true }
        let apps = (try? fm.contentsOfDirectory(atPath:"/Applications")) ?? []
        return apps.contains { $0.hasPrefix("Xcode") && $0.hasSuffix(".app")
            && fm.isExecutableFile(atPath:"/Applications/\($0)/Contents/Developer/usr/bin/python3") }
    }

    init(_ client: AccountClient, mode: String) throws {
        guard let script = Bundle.main.url(forResource:"account_bridge", withExtension:"py"),
              let executable = client.executable else {
            throw LLMError.message("Проверьте установку \(client.tool) и сборку RedCast.")
        }
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("RedCast-" + UUID().uuidString, isDirectory:true)
        folder = work
        let p = try client.process([], in:work)
        process = p
        try fm.createDirectory(at:work, withIntermediateDirectories:false, attributes:[.posixPermissions:0o700])
        do {
            p.executableURL = URL(fileURLWithPath:"/usr/bin/python3")
            p.arguments = ["-I", "-B", "-X", "utf8", "-u", script.path, mode, executable]
            var env = p.environment ?? [:]
            env["LC_CTYPE"] = "UTF-8"
            env["TMPDIR"] = folder.path
            p.environment = env
            p.standardInput = input
            p.standardOutput = output
            p.standardError = FileHandle.nullDevice
            try p.run()
        } catch {
            try? fm.removeItem(at:folder)
            throw error
        }
    }

    func stop() {
        if process.isRunning { process.terminate() }
    }
    deinit {
        try? input.fileHandleForWriting.close()
        stop()
        try? FileManager.default.removeItem(at:folder)
    }

    static func catalog(for client: AccountClient) async throws -> [AvailableModel] {
        let worker = try CodexWorker(client, mode:client.google ? "google" : "list")
        return try await withTaskCancellationHandler {
            try worker.input.fileHandleForWriting.close()
            for try await line in worker.output.fileHandleForReading.bytes.lines {
                try Task.checkCancellation()
                let event = try JSONDecoder().decode(BridgeEvent.self,from:Data(line.utf8))
                if let error = event.error { throw LLMError.message(error) }
                if let list = event.models { return list }
            }
            throw LLMError.message("Список моделей недоступен. Проверьте вход и Command Line Tools.")
        } onCancel: { worker.stop() }
    }

    /// false is only returned if no billable turn has been submitted.
    func run(_ r: LLMRequest, onText: @escaping @MainActor (String) -> Void) async throws -> Bool {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            var body = ["system":r.system, "prompt":r.text, "model":r.model, "effort":r.effort]
            if let data = r.imageJPEG {
                let file = folder.appendingPathComponent("screen.jpg")
                try data.write(to:file, options:.atomic)
                body["image"] = file.path
            }
            let payload = try JSONSerialization.data(withJSONObject:body) + Data([10])
            try input.fileHandleForWriting.write(contentsOf:payload)
            try input.fileHandleForWriting.close()
            var started = false
            var received = false
            for try await line in output.fileHandleForReading.bytes.lines {
                try Task.checkCancellation()
                let event = try JSONDecoder().decode(BridgeEvent.self,from:Data(line.utf8))
                if let error = event.error { throw LLMError.message(error) }
                if event.fallback == true && !started && !received { return false }
                if let meta = event.meta {
                    started = true
                    await r.onModel?(meta.title, meta.effort)
                }
                if let delta = event.delta, !delta.isEmpty {
                    received = true
                    await onText(delta)
                }
                if event.done == true { return true }
            }
            // The bridge died before a turn was submitted (Python missing or broken): use `codex exec`.
            if !started && !received { return false }
            throw LLMError.message("Связь с Codex прервалась. Повторите вопрос.")
        } onCancel: { self.stop() }
    }
}

final class CodexPool: @unchecked Sendable {
    static let shared = CodexPool()
    private let lock = NSLock()
    private var idle: CodexWorker?

    func prewarm() {
        guard CodexWorker.installed else { return }
        lock.lock()
        defer { lock.unlock() }
        if let current = idle, current.process.isRunning, Date().timeIntervalSince(current.created) < 300 { return }
        idle = try? CodexWorker(AccountClient(backend:.chatGPT), mode:"ask")
    }
    func take() -> CodexWorker? {
        lock.lock()
        defer { idle = nil; lock.unlock() }
        if let worker = idle, worker.process.isRunning, Date().timeIntervalSince(worker.created) < 300 {
            return worker
        }
        return try? CodexWorker(AccountClient(backend:.chatGPT), mode:"ask")
    }
    func shutdown() {
        lock.lock()
        idle = nil
        lock.unlock()
    }
}

