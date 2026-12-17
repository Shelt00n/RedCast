import SwiftUI
import Combine

@MainActor
final class ModelDirectory: ObservableObject {
    static let shared = ModelDirectory()
    @Published var busy = false
    @Published var message = ""
    private var token = UUID()
    private var task: Task<Void,Never>?

    func update(_ s: AppSettings, force: Bool = false) {
        task?.cancel()
        token = UUID()
        let current = token
        let backend = s.backend
        message = ""
        busy = false
        if !force && !s.choices.isEmpty { return }
        if backend.isLogin {
            guard AccountClient(backend:backend).executable != nil else {
                message = "Сначала установите клиент и войдите в аккаунт."
                return
            }
        } else if let provider = backend.provider {
            guard !provider.needsKey || !s.providerKey.isEmpty else {
                message = "Введите ключ и нажмите «Обновить»."
                return
            }
            if !force && s.providerModel.isEmpty && !provider.local { message = "Нажмите «Обновить», чтобы загрузить список."; return }
        } else { return }
        let url = s.providerURL
        let key = s.providerKey
        busy = true
        task = Task {
            defer { if current == token { busy = false } }
            do {
                let rows: [AvailableModel]
                if let provider = backend.provider {
                    let ids = try await OpenAICompatClient(provider:provider,key:key,baseURL:url).listModels()
                    rows = ids.map { AvailableModel(id:$0, title:$0, efforts:[], vision:false, primary:false) }
                } else {
                    rows = try await CodexWorker.catalog(for:AccountClient(backend:backend))
                }
                try Task.checkCancellation()
                guard current == token, backend == s.backend, key == s.providerKey, url == s.providerURL else { return }
                s.loginModels[backend.rawValue] = rows
                if rows.isEmpty {
                    message = "Нет доступных моделей. Проверьте подключение."
                } else if !s.providerModel.isEmpty && !rows.contains(where: { $0.id == s.providerModel }) {
                    message = "Сохранённая модель недоступна. Выберите другую."
                }
            } catch {
                if current == token && !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }
}

struct ModelChoices: View {
    init() {}
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var directory = ModelDirectory.shared
    var body: some View {
        if settings.backend == .api || settings.backend == .claudeCode {
            Picker("Модель", selection:$settings.model) {
                ForEach(Catalog.claudeModels) { m in
                    Text(m.title.components(separatedBy:" —").first ?? m.title).tag(m.id)
                }
            }.pickerStyle(.inline)
        } else if settings.backend != .veniceWeb {
            if settings.backend.isLogin || !settings.choices.isEmpty {
                Picker("Модель",selection:$settings.providerModel) {
                    if settings.backend.isLogin {
                        Text("По умолчанию").tag("")
                    } else if settings.providerModel.isEmpty {
                        Text("Выберите модель").tag("")
                    }
                    if !settings.providerModel.isEmpty && !settings.choices.contains(where:{ $0.id == settings.providerModel }) {
                        Text(settings.providerModel).tag(settings.providerModel)
                    }
                    ForEach(settings.choices) { row in
                        if settings.backend == .chatGPT && row.vision {
                            Label(row.menuLabel,systemImage:"display").tag(row.id)
                        } else {
                            Text(row.menuLabel).tag(row.id)
                        }
                    }
                }.pickerStyle(.inline)
                Divider()
            }
            Button(directory.busy ? "Загрузка…" : "Обновить список") {
                directory.update(settings,force:true)
            }.disabled(directory.busy)
        }
    }
}

/// The same selected model and effort are shown above the chat and in Settings.
struct ModelMenu: View {
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var directory = ModelDirectory.shared
    let header: Bool
    init(header: Bool = false) { self.header = header }
    private var title: String {
        settings.modelTitle.isEmpty ? "Выберите модель" : settings.modelTitle
    }
    var body: some View {
        if header {
            Menu {
                if settings.backend != .veniceWeb {
                    ModelChoices()
                    Divider()
                }
                Picker("Глубина",selection:$settings.effort) {
                    ForEach(Catalog.efforts) { row in Text(row.title).tag(row.id) }
                }.pickerStyle(.inline)
                Divider()
                Button("Настройки ИИ…") { OverlayController.shared.showSettings(.model) }
            } label: {
                HStack(spacing:4) {
                    Text(settings.backend.shortTitle + " · " + title).lineLimit(1).truncationMode(.middle)
                    Text("· " + settings.effortTitle).fixedSize()
                }.font(.system(size:11.5,weight:.medium)).foregroundStyle(Theme.fg2)
            }
            .menuStyle(.borderlessButton)
            .help("Выбрать модель и глубину для следующего ответа")
            .task(id:settings.backend) { directory.update(settings) }
        } else {
            HStack(spacing:8) {
                Menu {
                    ModelChoices()
                } label: {
                    Text(title).lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth:.infinity)
                if settings.backend.isLogin || settings.backend.provider != nil {
                    if directory.busy { ProgressView().controlSize(.small) }
                    Button("Обновить") { directory.update(settings,force:true) }
                        .buttonStyle(RCButtonStyle(height:28,padding:9,fontSize:12))
                        .disabled(directory.busy)
                }
            }
            if !directory.message.isEmpty && (settings.backend.isLogin || settings.backend.provider != nil) {
                Hint(text:directory.message,warning:true)
            }
            if settings.backend == .chatGPT, let row = settings.choice, !row.vision {
                Hint(text:"Эта модель работает только с текстом. Для снимков выберите модель со значком экрана.",warning:true)
            }
        }
    }
}

