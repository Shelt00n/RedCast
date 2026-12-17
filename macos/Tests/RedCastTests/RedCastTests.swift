import Testing
import Foundation
@testable import RedCast

@Test func contextRetainsBothRoles() {
    var a = AnswerItem(question:"Пусть x равен 8")
    a.text = "Принял x=8"
    var b = AnswerItem(question:"Умножь на два")
    b.text = "16"
    let t = Prompts.history([a,b])
    #expect(t.contains("x=8"))
    #expect(t.hasSuffix("Ассистент: 16"))
    #expect(t.hasPrefix("Пользователь: Пусть"))
}
@Test func contextBoundAndExclusions() {
    var item = AnswerItem(question:"помни")
    item.text = String(repeating:"ю",count:9000)
    item.screenText = "sensitive"
    var test = AnswerItem(question:"ping")
    test.isTest = true
    var web = AnswerItem(question:"не отправлено")
    web.webPrompt = "request"
    let t = Prompts.history([item,test,web],budget:1200,includeScreen:false)
    #expect(t.count <= 1200)
    #expect(!t.contains("sensitive") && !t.contains("ping") && !t.contains("не отправлено"))
}
@Test func accountIsolation() {
    #expect(AccountClient.isChatGPT("Logged in using ChatGPT"))
    #expect(!AccountClient.isChatGPT("Logged in using an API key"))
    #expect(!AccountClient.isChatGPT("Not logged in"))
    #expect(Backend.chatGPT.provider == nil && Backend.googleAI.provider == nil)
    #expect(Backend.venice.provider?.baseURL == "https://api.venice.ai/api/v1")
}
@Test func codexEvents() throws {
    let msg = try AccountClient.response(["type":"item.completed","item":["type":"agent_message","text":"ответ"]])
    #expect(msg == "ответ")
    let tool = try AccountClient.response(["type":"item.completed","item":["type":"command_execution","text":"ignored"]])
    #expect(tool == nil)
    #expect(throws: LLMError.self) { try AccountClient.response(["type":"turn.failed"]) }
}
@Test func googleEvents() throws {
    let msg = try AccountClient.response(["event":"result","result":["status":"SUCCESS","response":"2"]])
    #expect(msg == "2")
    #expect(throws:LLMError.self) { try AccountClient.response(["event":"result","result":["status":"ERROR","error":"bad"]]) }
}
@Test func repeatHandling() {
    #expect(Transcriber.joinPieces(["Модель OSI включает", "OSI включает семь уровней"]) == "Модель OSI включает семь уровней")
    #expect(Transcriber.collapseRepeats("код 1 1 1 2 2 2") == "код 1 1 1 2 2 2")
    #expect(Transcriber.collapseRepeats("вот так вот так вот так") == "вот так")
    #expect(!Transcriber.isHallucination("Как работают субтитры?"))
    #expect(Transcriber.isHallucination("Спасибо за просмотр!"))
}
private final class TallyBox: @unchecked Sendable { var count = 0; var samples = 0 }
@Test func voiceDetection() {
    let seg = SpeechSegmenter(), hits = TallyBox()
    seg.silenceMs = 450
    seg.onFinal = { _,tail,voice in if voice { hits.count += 1; hits.samples = tail.count } }
    seg.append(Array(repeating:0.0003,count:480*20))
    seg.append(Array(repeating:0.25,count:480*2))
    seg.append(Array(repeating:0,count:480*17))
    #expect(hits.count == 0)
    seg.append(Array(repeating:0.006,count:480*20))
    seg.append(Array(repeating:0,count:480*14))
    #expect(hits.count == 0)
    seg.append(Array(repeating:0,count:480))
    #expect(hits.count == 1 && hits.samples > 9600)
}
@Test func manualTail() {
    let rec = ManualRecorder(), tally = TallyBox()
    rec.onPiece = { _, _ in tally.count += 1 }
    rec.start(id:1)
    rec.append(Array(repeating:0.025,count:480*55))
    rec.append(Array(repeating:0,count:480*12))
    rec.append(Array(repeating:0.03,count:480*10))
    let stopped = rec.stop()
    #expect(tally.count == 1)
    #expect(stopped.piecesSent && stopped.hasVoice && stopped.tail.count < 480*20)
}
@Test func attachmentEncoding() {
    let r = LLMRequest(system:"test",text:"строка 2",imageJPEG:Data([1,2,3]),model:"test",effort:"low",fastMode:false)
    #expect(r.contentBlocks.count == 2)
    #expect(r.contentBlocks.last?["text"] as? String == "строка 2")
}

#if DEBUG
@MainActor @Test func accountProcesses() async throws {
    // No network or real logins. Verify stdin, image, stream events and exit status with two CLI fixtures.
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:tmp) }
    for backend in [Backend.chatGPT,.googleAI] {
        var client = AccountClient(backend:backend)
        let executable = tmp.appendingPathComponent(client.tool)
        let script = #"""
        #!/bin/sh
        set -eu
        if [ "$1" = login ]; then echo 'Logged in using ChatGPT' >&2; exit 0; fi
        /usr/bin/grep -q 'question' || exit 5
        case "$0" in
        *codex)
          test -s screen.jpg
          echo '{"type":"item.completed","item":{"type":"agent_message","text":"codex-ok"}}'
          ;;
        *agy)
          echo '{"event":"result","result":{"status":"SUCCESS","response":"agy-ok"}}'
          ;;
        esac
        """#
        try script.write(to:executable,atomically:true,encoding:.utf8)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:executable.path)
        client.testTool = executable.path
        let req = LLMRequest(system:"system",text:"question",imageJPEG:Data([1,2]),model:"",effort:"low",fastMode:false)
        var reply = ""
        try await client.stream(req) { reply += $0 }
        #expect(reply == client.tool + "-ok")
    }
}
#endif

@Test func modelDepthMapping() {
    let m = AvailableModel(id:"m",title:"Model",efforts:["minimal","medium","high","xhigh"],vision:true,primary:true)
    #expect(m.effective("low") == "minimal")
    #expect(m.effective("medium") == "medium")
    #expect(m.effective("high") == "xhigh")
    let fixed = AvailableModel(id:"fixed",title:"Fixed",efforts:["medium"],vision:false,primary:false)
    #expect(fixed.effective("low") == fixed.effective("high"))
}
@Test func depthIsIndependentFromFormatting() {
    for depth in AnswerDepth.allCases {
        let rules = Set(Catalog.efforts.map { Prompts.strategy(effort:$0.id,depth:depth) })
        #expect(rules.count == 3)
    }
}

@Test func resetsOnlyApplyToRedCast() throws {
    let id = "com.redcast.local"
    for (kind, service) in [(PermissionReset.screen, "ScreenCapture"), (.audio,"AudioCapture"),
                            (.microphone,"Microphone"), (.all,"All")] {
        let command = try kind.arguments(bundleID:id)
        #expect(command == ["reset",service,id])
        for invalid: String? in [nil, "", "com.apple.Safari", "com.redcast.app"] {
            #expect(throws: UpdateError.self) { try kind.arguments(bundleID:invalid) }
        }
        #expect(PermissionReset.completed(in:["RedCast",PermissionReset.flag,service]) == kind)
    }
}
@Test func incompleteResetArgumentsAreIgnored() {
    #expect(PermissionReset.completed(in:[]) == nil)
    #expect(PermissionReset.completed(in:[PermissionReset.flag]) == nil)
    #expect(PermissionReset.completed(in:[PermissionReset.flag,"unknown"]) == nil)
}
