import SwiftUI
import WebKit

struct AnswerBody: View {
    let text: String
    let fontSize: Double
    @RCState private var height: CGFloat = 36
    @RCState private var failed = false
    var body: some View {
        if !failed && ["$", "\\(", "\\[", "\\begin{", "~~~plot", "```plot", "```math", "```latex", "```tex", "|--","| :-", "| --"].contains(where:text.contains) {
            FormulaView(text:text,size:fontSize,height:$height,failed:$failed)
                .frame(maxWidth:.infinity).frame(height:height)
        } else {
            MarkdownText(text:text,fontSize:fontSize)
        }
    }
}

private final class AnswerWebView: WKWebView {
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) { super.scrollWheel(with:event) }
        else { nextResponder?.scrollWheel(with:event) }
    }
}
private struct FormulaView: NSViewRepresentable {
    let text: String
    let size: Double
    @Binding var height: CGFloat
    @Binding var failed: Bool
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context:Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator,name:"height")
        let web = AnswerWebView(frame:.zero,configuration:config)
        web.setValue(false,forKey:"drawsBackground")
        web.navigationDelegate = context.coordinator
        if let url = Bundle.main.url(forResource:"answer",withExtension:"html",subdirectory:"Math") {
            web.loadFileURL(url,allowingReadAccessTo:url.deletingLastPathComponent())
        } else { DispatchQueue.main.async { failed = true } }
        return web
    }
    func updateNSView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.refresh(web)
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.pending?.cancel()
        view.configuration.userContentController.removeScriptMessageHandler(forName:"height")
        view.stopLoading()
    }
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: FormulaView
        var ready = false
        var pending: Task<Void,Never>?
        var last = ""
        var size: Double = 0
        init(_ view: FormulaView) { parent = view }
        @MainActor func refresh(_ web: WKWebView) {
            guard ready, pending == nil, last != parent.text || size != parent.size else { return }
            pending = Task { @MainActor [weak self, weak web] in
                guard let self, let web else { return }
                if !last.isEmpty { try? await Task.sleep(for:.milliseconds(110)) }
                guard !Task.isCancelled else { return }
                last = parent.text
                size = parent.size
                pending = nil
                web.callAsyncJavaScript("updateAnswer(source, size); return true",
                    arguments:["source":last,"size":size],in:nil,in:.page) { [weak self] result in
                    if case .failure = result { self?.parent.failed = true }
                }
            }
        }
        func webView(_ web:WKWebView, didFinish navigation:WKNavigation!) { ready = true; refresh(web) }
        func webView(_ web:WKWebView,didFail navigation:WKNavigation!,withError error:Error) { parent.failed = true }
        func webViewWebContentProcessDidTerminate(_ web:WKWebView) { parent.failed = true }
        func userContentController(_ controller:WKUserContentController, didReceive message:WKScriptMessage) {
            if let value = message.body as? NSNumber, value.doubleValue > 2 {
                parent.height = CGFloat(value.doubleValue)
            }
        }
    }
}
