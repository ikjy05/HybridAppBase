import Foundation
import Observation
import WebKit
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// JS alert / confirm / prompt 를 SwiftUI 대화상자로 보여주기 위한 모델
struct JSDialog: Identifiable {
    enum Kind {
        case alert(completion: () -> Void)
        case confirm(completion: (Bool) -> Void)
        case prompt(defaultText: String?, completion: (String?) -> Void)
    }

    let id = UUID()
    let message: String
    let kind: Kind
}

/// WKWebView 를 소유하고 상태(로딩, 진행률, 에러, 대화상자)를 SwiftUI 에 노출합니다.
@Observable
final class WebViewModel: NSObject {
    // MARK: 화면에 노출되는 상태

    private(set) var isLoading = false
    private(set) var progress: Double = 0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var title: String?
    private(set) var loadError: Error?
    var dialog: JSDialog?

    // MARK: 내부

    @ObservationIgnored let webView: WKWebView
    @ObservationIgnored let bridge: JSBridge
    @ObservationIgnored private let source: WebContentSource
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    init(source: WebContentSource = AppConfig.startSource) {
        self.source = source

        let bridge = JSBridge()
        let configuration = WKWebViewConfiguration()
        configuration.applicationNameForUserAgent = AppConfig.userAgentSuffix
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        #if os(iOS)
        configuration.allowsInlineMediaPlayback = true
        #endif
        bridge.install(into: configuration.userContentController)

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsBackForwardNavigationGestures = true
        #if DEBUG
        webView.isInspectable = true // Safari 개발자 메뉴에서 디버깅 가능
        #endif

        self.webView = webView
        self.bridge = bridge
        super.init()

        bridge.webView = webView
        webView.navigationDelegate = self
        webView.uiDelegate = self
        observeWebView()
    }

    // MARK: 동작

    func loadStart() {
        loadError = nil
        switch source {
        case .remote(let url):
            webView.load(URLRequest(url: url))
        case .local(let fileName):
            guard let url = Bundle.main.url(forResource: fileName, withExtension: "html") else {
                loadError = URLError(.fileDoesNotExist)
                return
            }
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
    }

    func reload() {
        loadError = nil
        if webView.url == nil {
            loadStart()
        } else {
            webView.reload()
        }
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    // MARK: 내부 구현

    private func observeWebView() {
        // KVO 콜백은 메인 스레드에서 오므로 MainActor 로 간주합니다.
        observations = [
            webView.observe(\.estimatedProgress, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.progress = webView.estimatedProgress }
            },
            webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.isLoading = webView.isLoading }
            },
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.canGoBack = webView.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.canGoForward = webView.canGoForward }
            },
            webView.observe(\.title, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.title = webView.title }
            },
        ]
    }

    /// 앱 안에서 열어도 되는 호스트인지
    private func isAllowedInApp(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        var allowed = AppConfig.allowedHosts
        if allowed.isEmpty, case .remote(let start) = source, let startHost = start.host {
            allowed.insert(startHost.lowercased())
        }
        return allowed.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func openExternally(_ url: URL) {
        #if canImport(UIKit)
        UIApplication.shared.open(url)
        #elseif canImport(AppKit)
        NSWorkspace.shared.open(url)
        #endif
    }

    private func handle(error: Error) {
        let nsError = error as NSError
        // 취소(-999)나 정책에 의한 중단(102)은 에러로 보여주지 않습니다.
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled { return }
        if nsError.domain == "WebKitErrorDomain", nsError.code == 102 { return }
        loadError = error
    }
}

// MARK: - WKNavigationDelegate

extension WebViewModel: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else {
            decisionHandler(.cancel)
            return
        }

        switch scheme {
        case "file", "about", "data", "blob":
            decisionHandler(.allow)

        case "http", "https":
            // 하위 프레임(iframe 등)이나 허용된 호스트는 앱 안에서 로드
            let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
            if !isMainFrame || isAllowedInApp(url) {
                decisionHandler(.allow)
            } else {
                Self.openExternally(url)
                decisionHandler(.cancel)
            }

        default:
            // tel:, mailto:, sms:, 앱 스킴 등은 시스템에 맡김
            Self.openExternally(url)
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loadError = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handle(error: error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handle(error: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // 메모리 부족 등으로 웹 프로세스가 죽으면 다시 로드
        webView.reload()
    }
}

// MARK: - WKUIDelegate

extension WebViewModel: WKUIDelegate {
    /// target="_blank" / window.open 처리: 같은 웹뷰에서 열거나 외부로 보냄
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            if url.isFileURL || isAllowedInApp(url) {
                webView.load(navigationAction.request)
            } else {
                Self.openExternally(url)
            }
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor () -> Void
    ) {
        dialog = JSDialog(message: message, kind: .alert(completion: completionHandler))
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor (Bool) -> Void
    ) {
        dialog = JSDialog(message: message, kind: .confirm(completion: completionHandler))
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor (String?) -> Void
    ) {
        dialog = JSDialog(message: prompt, kind: .prompt(defaultText: defaultText, completion: completionHandler))
    }
}
