import SwiftUI
import AppKit

struct AccountPanel: View {
    @EnvironmentObject var settings: AppSettings
    let account: AccountClient
    @RCState private var status = ""
    @RCState private var busy = false
    @RCState private var job: Task<Void,Never>?
    private func run(_ login: Bool) {
        job?.cancel()
        busy = true
        status = login ? "Завершите вход в браузере…" : "Проверяю вход…"
        job = Task {
            defer { busy = false }
            do {
                if login { try await account.login() }
                try await account.checkLogin()
                try Task.checkCancellation()
                guard account.backend == settings.backend else { return }
                if !account.google {
                    CodexPool.shared.shutdown()
                    DispatchQueue.global(qos:.utility).async { CodexPool.shared.prewarm() }
                }
                ModelDirectory.shared.update(settings,force:true)
                status = account.google ? "Google подключён" : "Вход через ChatGPT подтверждён"
            } catch {
                if !Task.isCancelled { status = error.localizedDescription }
            }
        }
    }
    var body: some View {
        HStack {
            if account.executable == nil {
                Link("Установить " + account.tool, destination:account.installURL)
                Button("Проверить") { run(false) }
            } else {
                Button(account.google ? "Войти через Google" : "Войти через ChatGPT") { run(true) }
                    .buttonStyle(RCButtonStyle(kind:.primary,height:30,padding:10))
                    .disabled(busy)
                Button(busy ? "Отмена" : "Проверить вход") {
                    if busy { job?.cancel(); status = "" } else { run(false) }
                }.buttonStyle(RCButtonStyle(height:30,padding:10))
            }
        }.onDisappear { job?.cancel() }
        if !status.isEmpty { Hint(text:status) }
        Hint(text:account.google
            ? "Через agy и доступный лимит аккаунта Google. Для экрана отправляется распознанный текст. Выберите вариант Gemini из списка или оставьте выбор CLI."
            : "Используется лимит Codex в ChatGPT. Ключ API не нужен. Если браузер не открылся, выполните codex login в Терминале.")
        ModelMenu()
    }
}

struct VeniceHandoff: View {
    let id: UUID
    let prompt: String
    @EnvironmentObject var state: AppState
    @RCState private var show = false
    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            Text("Вставьте запрос в веб-чат Venice (⌘V). Скопируйте ответ и вернитесь сюда.").font(.system(size:13))
            DisclosureGroup("Проверить текст перед копированием",isExpanded:$show) {
                Text(prompt).font(.system(size:12)).textSelection(.enabled)
            }.font(.system(size:12)).foregroundStyle(Theme.fg2)
            HStack {
                Button("Копировать и открыть") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(prompt,forType:.string)
                    NSWorkspace.shared.open(URL(string:"https://venice.ai/chat")!)
                }.buttonStyle(RCButtonStyle(kind:.primary,height:28,padding:8,fontSize:12))
                Button("Вставить ответ") { state.importWebAnswer(id) }
                    .buttonStyle(RCButtonStyle(height:28,padding:8,fontSize:12))
            }
        }
    }
}

struct ScreenIndicator: View {
    @ObservedObject var screen: ScreenContext
    var body: some View {
        if screen.active {
            Button { screen.stop() } label: {
                Image(systemName:"display").foregroundStyle(Theme.warning)
            }.buttonStyle(.plain).help("Остановить захват · " + screen.name)
        }
    }
}

struct ChatOptions: View {
    @ObservedObject var screen: ScreenContext
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: AppSettings
    @Binding var question: String
    var body: some View {
        HStack(spacing:6) {
            Segmented(selection:settings.depth,items:AnswerDepth.allCases.map { ($0,$0.rawValue) },height:25) { settings.depth = $0 }
                .fixedSize()
            Spacer(minLength:0)
            Menu {
                if screen.active {
                    Button("Остановить и очистить кадры") { screen.stop() }
                    Button("Спросить о предыдущем кадре") {
                        state.askManual(question,previous:true)
                        question = ""
                    }.disabled(screen.frames.count < 2 || question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    Menu("Выбрать кадр для вопроса") {
                        ForEach(Array(screen.frames.reversed()),id:\.time) { frame in
                            Button(frame.time.formatted(date:.omitted,time:.standard)) {
                                state.askManual(question,selected:frame.time)
                                question = ""
                            }
                        }
                    }.disabled(question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    Divider()
                }
                Text("Снимок каждые 3 с · отправка с вопросом в чате")
                ForEach(NSScreen.screens.indices,id:\.self) { i in
                    Button("Наблюдать · " + NSScreen.screens[i].localizedName) {
                        if NSScreen.screens.indices.contains(i) { screen.start(NSScreen.screens[i]) }
                    }
                }
            } label: {
                Label(screen.active ? "Экран вкл." : "Экран",systemImage:screen.active ? "record.circle.fill" : "display")
                    .font(.system(size:12,weight:.medium)).foregroundStyle(screen.active ? Theme.warning : Theme.fg2)
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help(screen.active ? screen.name + " · каждый текстовый запрос включает экран" : "Выберите дисплей, чтобы добавить его к вопросам в чате")
            if screen.active {
                IconButton(symbol:"stop.fill",help:"Остановить захват",size:10,box:23,tint:Theme.warning) { screen.stop() }
            }
        }
    }
}
