import AppKit
import ScreenCaptureKit
import Vision
import Combine
import ImageIO
import UniformTypeIdentifiers

struct ScreenFrame: Sendable {
    let jpeg: Data
    let text: String
    let time: Date
    let display: CGDirectDisplayID
    var signature: [UInt8] = []

    /// A small grey thumbnail: equal thumbnails mean the screen did not change, so no new JPEG or OCR is needed.
    static func signature(_ image: CGImage) -> [UInt8] {
        let w = 160, h = 90
        var pixels = [UInt8](repeating: 0, count: w * h)
        let ok = pixels.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? pixels : []
    }

    static func read(_ image: CGImage, id: CGDirectDisplayID, fastImage: Bool) throws -> Self {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw LLMError.message("Не удалось подготовить изображение.") }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality:(fastImage ? 0.84 : 0.91)] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw LLMError.message("Ошибка сохранения кадра в памяти.") }
        if fastImage {
            return Self(jpeg:data as Data, text:"", time:Date(), display:id)
        }
        let ocr = VNRecognizeTextRequest()
        ocr.recognitionLevel = .accurate
        ocr.usesLanguageCorrection = false
        let supported = (try? ocr.supportedRecognitionLanguages()) ?? []
        let languages = ["ru","uk","en"].compactMap { prefix in supported.first { $0.hasPrefix(prefix) } }
        if !languages.isEmpty { ocr.recognitionLanguages = languages }
        try? VNImageRequestHandler(cgImage: image).perform([ocr])
        let lines = (ocr.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return Self(jpeg:data as Data, text:String(lines.joined(separator:"\n").prefix(10000)), time:Date(), display:id)
    }
}

@MainActor
final class ScreenContext: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var frames: [ScreenFrame] = []
    @Published private(set) var name = ""
    var onStop: (() -> Void)?
    private var observer: Task<Void,Never>?
    private var generation = UUID()
    private var display: CGDirectDisplayID?
    static func id(_ s: NSScreen) -> CGDirectDisplayID? {
        s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
    func start(_ screen: NSScreen) {
        stop()
        guard let id = Self.id(screen) else { return }
        display = id
        name = screen.localizedName
        active = true
        let token = generation
        observer = Task {
            while !Task.isCancelled {
                do {
                    let frame = try await Self.capture(id, unless: frames.last?.signature)
                    guard generation == token else { return }
                    if let frame, frames.last?.text != frame.text || frames.last?.jpeg != frame.jpeg {
                        frames.append(frame)
                        if frames.count > 6 { frames.removeFirst() }
                    }
                    try await Task.sleep(for:.seconds(3))
                } catch {
                    guard generation == token else { return }
                    stop()
                    AppState.shared.showScreenError(error)
                    return
                }
            }
        }
    }
    func stop() {
        generation = UUID()
        observer?.cancel()
        observer = nil
        frames.removeAll()
        onStop?()
        active = false
        display = nil
        name = ""
    }
    func snapshot(previous: Bool, selected: Date? = nil, fastImage: Bool = false) async throws -> ScreenFrame {
        if let selected {
            guard let frame = frames.first(where: { $0.time == selected }) else {
                throw LLMError.message("Кадр уже вышел из буфера. Выберите другой.")
            }
            return frame
        }
        let token = generation
        if previous {
            guard frames.count > 1 else { throw LLMError.message("Ещё нет предыдущего кадра.") }
            return frames[frames.count - 2]
        }
        let pointer = NSEvent.mouseLocation
        let current = NSScreen.screens.first { NSMouseInRect(pointer,$0.frame,false) } ?? NSScreen.main
        guard let id = display ?? current.flatMap(Self.id) else { throw LLMError.message("Экран недоступен.") }
        guard let frame = try await Self.capture(id, fastImage:fastImage) else { throw LLMError.message("Экран недоступен.") }
        guard token == generation else { throw CancellationError() }
        return frame
    }
    /// nil when the screen still matches `unless` (the last kept frame's signature).
    private static func capture(_ id: CGDirectDisplayID, fastImage: Bool = false, unless previous: [UInt8]? = nil) async throws -> ScreenFrame? {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly:true)
        guard let display = content.displays.first(where: { $0.displayID == id }) else {
            throw LLMError.message("Дисплей отключён. Выберите другой экран.")
        }
        let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display:display, excludingApplications:me, exceptingWindows:[])
        let config = SCStreamConfiguration()
        let scale = min(2, (fastImage ? 1920.0 : 2400.0) / Double(max(display.width,display.height)))
        config.width = Int(Double(display.width)*scale)
        config.height = Int(Double(display.height)*scale)
        config.showsCursor = false
        let cg = try await SCScreenshotManager.captureImage(contentFilter:filter, configuration:config)
        try Task.checkCancellation()
        return try await Task.detached(priority:.utility) { () throws -> ScreenFrame? in
            let signature = ScreenFrame.signature(cg)
            if let previous, !signature.isEmpty, signature == previous { return nil }
            var frame = try ScreenFrame.read(cg,id:id,fastImage:fastImage)
            frame.signature = signature
            return frame
        }.value
    }
}
