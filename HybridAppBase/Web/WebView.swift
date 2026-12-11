import SwiftUI
import WebKit

/// WebViewModel 이 소유한 WKWebView 를 SwiftUI 에 붙이는 래퍼
#if canImport(UIKit)
struct WebView: UIViewRepresentable {
    let model: WebViewModel
    /// 로딩 상태가 바뀔 때 updateUIView 가 호출되도록 전달 (당겨서 새로고침 종료용)
    let isLoading: Bool

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> WKWebView {
        let webView = model.webView
        #if os(iOS)
        let refresh = UIRefreshControl()
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.refresh(_:)), for: .valueChanged)
        webView.scrollView.refreshControl = refresh
        #endif
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        #if os(iOS)
        if !isLoading, webView.scrollView.refreshControl?.isRefreshing == true {
            webView.scrollView.refreshControl?.endRefreshing()
        }
        #endif
    }

    final class Coordinator: NSObject {
        let model: WebViewModel
        init(model: WebViewModel) { self.model = model }

        @objc func refresh(_ sender: UIRefreshControl) {
            model.reload()
        }
    }
}
#elseif canImport(AppKit)
struct WebView: NSViewRepresentable {
    let model: WebViewModel
    let isLoading: Bool

    func makeNSView(context: Context) -> WKWebView { model.webView }
    func updateNSView(_ webView: WKWebView, context: Context) {}
}
#endif
