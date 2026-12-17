import AppKit
import Foundation
import ScreenCaptureKit

/// tccutil must always receive the full bundle identifier. There is no global fallback.
enum PermissionReset: String, CaseIterable, Sendable {
    case screen = "ScreenCapture"
    case microphone = "Microphone"
    case audio = "AudioCapture"
    case all = "All"

    var title: String {
        switch self {
        case .screen: return "Сбросить запись экрана"
        case .microphone: return "Сбросить микрофон"
        case .audio: return "Сбросить системный звук"
        case .all: return "Сбросить все разрешения"
        }
    }

    var detail: String {
        switch self {
        case .screen: return "Сбросится доступ RedCast к записи экрана и связанному системному звуку. После запуска macOS снова запросит доступ к экрану."
        case .microphone: return "Сбросится только доступ RedCast к микрофону. После запуска приложение запросит его заново."
        case .audio: return "Сбросится отдельное разрешение RedCast «Только системный звук». Если не работает захват через ScreenCaptureKit, используйте сброс записи экрана."
        case .all: return "macOS забудет все решения о доступе для RedCast. Другие приложения, настройки RedCast и сохранённые записи не изменятся. Разрешения будут запрошены при использовании функций."
        }
    }

    func arguments(bundleID: String?) throws -> [String] {
        guard let id = bundleID, id == "com.redcast.app" else {
            throw UpdateError.command("Не удалось подтвердить идентификатор локальной сборки RedCast. Запустите приложение из RedCast.app.")
        }
        return ["reset", rawValue, id]
    }

    static let flag = "--redcast-after-reset"
    static func completed(in args: [String]) -> Self? {
        guard let i = args.firstIndex(of:flag), args.indices.contains(i+1) else { return nil }
        return Self(rawValue:args[i+1])
    }

    // Wait for the exact old instance, then open this copy, never a different installed build.
    static let restartScript = #"""
    for ((i=0; i<150; ++i)); do
        if ! kill -0 "$1" 2>/dev/null; then
            exec /usr/bin/open -n "$2" --args "$3" "$4"
        fi
        /bin/sleep 0.1
    done
    exit 1
    """#

    @MainActor
    func confirm() {
        let state = AppState.shared
        guard !state.resetInProgress else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title + "?"
        alert.informativeText = detail + "\n\nRedCast перезапустится. Текущий чат закроется, запись остановится."
        alert.addButton(withTitle:"Сбросить и перезапустить")
        alert.addButton(withTitle:"Отмена")
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        guard OverlayController.shared.runModal({ alert.runModal() }) == .alertFirstButtonReturn else { return }
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app" else {
            state.showError("Для сброса запустите RedCast.app.")
            return
        }
        state.resetInProgress = true
        state.errorMessage = nil
        state.resetNotice = nil
        let id = Bundle.main.bundleIdentifier
        Task { @MainActor in
            do {
                let args = try arguments(bundleID:id)
                try await Task.detached(priority:.userInitiated) {
                    _ = try Updater.run("/usr/bin/tccutil", args, timeout:12)
                }.value
            } catch {
                state.resetInProgress = false
                let hint = self == .audio ? "Если macOS не поддерживает отдельный сброс звука, выберите «Сбросить запись экрана». " : ""
                state.showError("Не удалось сбросить разрешения RedCast. " + hint + error.localizedDescription)
                return
            }
            let restart = Process()
            restart.executableURL = URL(fileURLWithPath:"/bin/bash")
            restart.arguments = ["-c",Self.restartScript,"redcast-restart",
                                 String(ProcessInfo.processInfo.processIdentifier),app.path,Self.flag,rawValue]
            restart.standardInput = FileHandle.nullDevice
            restart.standardOutput = FileHandle.nullDevice
            restart.standardError = FileHandle.nullDevice
            do {
                try restart.run()
                NSApp.terminate(nil)
            } catch {
                state.resetInProgress = false
                state.showError("Разрешение сброшено. Закройте RedCast и откройте его вручную. " + error.localizedDescription)
            }
        }
    }

    /// This path only reports a previous reset. It never repeats the command.
    @MainActor
    func didRestart() {
        let state = AppState.shared
        OverlayController.shared.showSettings(.about)
        switch self {
        case .screen:
            state.resetNotice = "Доступ к записи экрана сброшен. Разрешите запись и выберите дисплей заново в меню «Экран»."
            if !CGPreflightScreenCaptureAccess() {
                _ = CGRequestScreenCaptureAccess()
            }
        case .microphone:
            state.resetNotice = "Доступ к микрофону сброшен. Подтвердите запрос macOS."
            Task { @MainActor in
                let allowed = await MicCapture.requestAccess()
                state.resetNotice = allowed ? "Микрофон доступен." : "Разрешите микрофон в настройках macOS."
            }
        case .audio:
            state.resetNotice = "Разрешение на системный звук сброшено. Запустите прослушивание заново."
        case .all:
            state.resetNotice = "Все разрешения RedCast сброшены. Выберите дисплей или включите прослушивание, чтобы запросить нужный доступ."
        }
    }
}
