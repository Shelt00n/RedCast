import Foundation
import AppKit

/// The provider CLI owns authorization. Credentials are never read by RedCast.
struct AccountClient: LLMClient {
    let backend: Backend
    #if DEBUG
    var testTool: String? = nil
    #endif
    var google: Bool { backend == .googleAI }
    var tool: String { google ? "agy" : "codex" }
    var path: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin", "\(home)/.antigravity/antigravity/bin", "\(home)/.antigravity/bin",
                "/opt/homebrew/bin", "/usr/local/bin", "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin",
                "/Applications/Codex.app/Contents/Resources", "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
    }
    var executable: String? {
        #if DEBUG
        if let testTool { return testTool }
        #endif
        return path.split(separator: ":").map { "\($0)/\(tool)" }.first {
            FileManager.default.isExecutableFile(atPath: $0)
        }
    }
    var installURL: URL {
        URL(string: google ? "https://antigravity.google/docs/install/?tab=cli" : "https://developers.openai.com/codex/cli/")!
    }
    func process(_ args: [String], in folder: URL) throws -> Process {
        guard let file = executable else { throw LLMError.message("Установите \(tool) в разделе «ИИ».") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: file)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        for k in ["OPENAI_API_KEY","CODEX_API_KEY","CODEX_ACCESS_TOKEN","OPENAI_BASE_URL","GEMINI_API_KEY",
                  "GOOGLE_API_KEY","GOOGLE_APPLICATION_CREDENTIALS","GOOGLE_GENAI_USE_VERTEXAI","ANTIGRAVITY_API_KEY"] {
            env.removeValue(forKey:k)
        }
        env["PATH"] = path
        p.environment = env
        p.currentDirectoryURL = folder
        p.standardInput = FileHandle.nullDevice
        return p
    }

    func login() async throws {
        let p = try process(["login"], in: FileManager.default.temporaryDirectory)
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        try await withTaskCancellationHandler {
            defer { if p.isRunning { p.terminate() } }
            for _ in 0..<480 {
                if !p.isRunning {
                    guard p.terminationStatus == 0 else { break }
                    return
                }
                try await Task.sleep(for: .milliseconds(500))
            }
            throw LLMError.message("Войдите в Терминале командой \(tool) login.")
        } onCancel: { if p.isRunning { p.terminate() } }
    }

    static func isChatGPT(_ status: String) -> Bool {
        let s = status.lowercased()
        return s.contains("logged in") && s.contains("chatgpt") && !s.contains("api key")
    }
    func checkLogin() async throws {
        let p = try process(google ? ["login", "--status"] : ["login", "status"], in: FileManager.default.temporaryDirectory)
        let output = Pipe()
        p.standardOutput = output
        p.standardError = output
        try p.run()
        let timer = Task { try await Task.sleep(for: .seconds(12)); if p.isRunning { p.terminate() } }
        defer { timer.cancel() }
        // Off the cooperative pool: these calls block until the CLI exits (up to 12 s).
        let data = await Task.detached {
            let d = output.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return d
        }.value
        guard p.terminationStatus == 0, google || Self.isChatGPT(String(decoding:data,as:UTF8.self)) else {
            throw LLMError.message("Войдите через \(google ? "Google" : "ChatGPT") в настройках ИИ (\(tool) login).")
        }
    }
    static func response(_ obj: [String:Any]) throws -> String? {
        if obj["type"] as? String == "item.completed", let item = obj["item"] as? [String:Any],
           item["type"] as? String == "agent_message", item["phase"] as? String != "commentary" {
            return item["text"] as? String
        }
        if obj["type"] as? String == "turn.failed" {
            throw LLMError.message((obj["error"] as? [String:Any])?["message"] as? String ?? "Codex прервал запрос.")
        }
        if obj["event"] as? String == "result", let result = obj["result"] as? [String:Any] {
            if result["status"] as? String == "ERROR" {
                throw LLMError.message(result["error"] as? String ?? "Ошибка Antigravity")
            }
            return result["response"] as? String
        }
        return nil
    }
    func stream(_ r: LLMRequest, onText: @escaping @MainActor (String) -> Void) async throws {
        var useBridge = !google && CodexWorker.installed
        #if DEBUG
        if testTool != nil { useBridge = false }
        #endif
        if useBridge, let worker = CodexPool.shared.take() {
            defer {
                Task { @MainActor in
                    if AppSettings.shared.backend == .chatGPT {
                        DispatchQueue.global(qos:.utility).async { CodexPool.shared.prewarm() }
                    }
                }
            }
            if try await worker.run(r,onText:onText) { return }
            try Task.checkCancellation()
            await r.onModel?(r.model.isEmpty ? "Codex CLI" : r.model + " · CLI", r.effort)
        }
        try await checkLogin()
        try Task.checkCancellation()
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("RedCast-" + UUID().uuidString, isDirectory:true)
        try fm.createDirectory(at:folder, withIntermediateDirectories:false, attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:folder) }
        let prompt = r.system + "\n\n" + r.text
        var args: [String]
        var payload: Data
        if google {
            args = ["--input-format","stream-json","--output-format","stream-json","--mode","plan",
                    "--disable-slash-commands","--sandbox","--print-timeout","180s"]
            payload = try JSONSerialization.data(withJSONObject:["event":"user","message":["content":prompt]]) + Data([10])
        } else {
            args = ["exec","--json","--skip-git-repo-check","--ephemeral","--ignore-user-config",
                    "--sandbox","read-only","-c","model_reasoning_effort=\"\(r.effort)\"",
                    "-c","forced_login_method=\"chatgpt\"","-c","features.shell_tool=false"]
            if let data = r.imageJPEG {
                let file = folder.appendingPathComponent("screen.jpg")
                try data.write(to:file,options:.atomic)
                args += ["--image", file.path]
            }
            payload = Data(prompt.utf8)
        }
        if !r.model.isEmpty { args += ["--model",r.model] }
        if !google { args += ["--", "-"] }
        let p = try process(args,in:folder)
        let input = Pipe(), out = Pipe(), err = Pipe()
        p.standardInput = input
        p.standardOutput = out
        p.standardError = err
        try p.run()
        let diagnostic = Task.detached { err.fileHandleForReading.readDataToEndOfFile().suffix(1600) }
        let timer = Task { try await Task.sleep(for:.seconds(190)); if p.isRunning { p.terminate() } }
        defer { timer.cancel(); if p.isRunning { p.terminate() } }
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try input.fileHandleForWriting.write(contentsOf:payload)
            try input.fileHandleForWriting.close()
            var sent = false
            var googleText = ""
            for try await line in out.fileHandleForReading.bytes.lines {
                try Task.checkCancellation()
                guard let obj = try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? [String:Any] else { continue }
                if google, let step = obj["step_update"] as? [String:Any],
                   step["step_type"] as? String == "agent_response",
                   let delta = step["text_delta"] as? String, !delta.isEmpty {
                    googleText += delta
                    await onText(delta)
                    sent = true
                    continue
                }
                if let answer = try Self.response(obj), !answer.isEmpty {
                    if google && sent {
                        if answer.hasPrefix(googleText), answer.count > googleText.count {
                            await onText(String(answer.dropFirst(googleText.count)))
                        }
                        continue
                    }
                    await onText((sent ? "\n\n" : "") + answer)
                    sent = true
                }
            }
            p.waitUntilExit()
            try Task.checkCancellation()
            guard sent && p.terminationStatus == 0 else {
                let details = String(decoding:await diagnostic.value, as:UTF8.self)
                throw LLMError.message("\(tool) не вернул полный ответ. Проверьте вход, модель и лимит. \(details.prefix(400))")
            }
        } onCancel: { if p.isRunning { p.terminate() } }
    }
}
