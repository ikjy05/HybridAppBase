import Foundation
import OSLog
import WebKit

/// 웹 ↔ 네이티브 통신 브리지
///
/// 웹 → 네이티브 (Promise 로 결과 수신):
/// ```js
/// const info = await window.NativeBridge.call("getAppInfo");
/// ```
///
/// 네이티브 → 웹 (이벤트):
/// ```js
/// window.NativeBridge.on("appDidBecomeActive", payload => { ... });
/// ```
/// ```swift
/// bridge.emit("appDidBecomeActive", payload: ["at": Date().timeIntervalSince1970])
/// ```
final class JSBridge {
    /// 액션 핸들러. `params` 는 JS 에서 넘긴 값(딕셔너리/배열/문자열/숫자/nil),
    /// 반환값은 JSON 으로 표현 가능한 값이어야 합니다.
    typealias Handler = (_ params: Any?) async throws -> Any?

    weak var webView: WKWebView?
    private var handlers: [String: Handler] = [:]

    init() {
        BridgeActions.registerDefaults(on: self)
    }

    /// 새 액션을 등록합니다. 같은 이름이 있으면 덮어씁니다.
    func register(_ action: String, handler: @escaping Handler) {
        handlers[action] = handler
    }

    /// 웹으로 이벤트를 보냅니다.
    func emit(_ event: String, payload: Any? = nil) {
        guard let webView else { return }
        Task {
            _ = try? await webView.callAsyncJavaScript(
                "window.\(AppConfig.bridgeGlobalName)?._emit(event, payload)",
                arguments: ["event": event, "payload": payload ?? NSNull()],
                contentWorld: .page
            )
        }
    }

    // MARK: 설치

    func install(into controller: WKUserContentController) {
        controller.addScriptMessageHandler(
            WeakMessageHandler(target: self),
            contentWorld: .page,
            name: AppConfig.bridgeHandlerName
        )
        controller.addUserScript(
            WKUserScript(source: Self.shimScript, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )
        #if DEBUG
        controller.add(WeakConsoleHandler(), contentWorld: .page, name: Self.consoleHandlerName)
        controller.addUserScript(
            WKUserScript(source: Self.consoleScript, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )
        #endif
    }

    // MARK: 메시지 처리

    fileprivate func handle(_ message: WKScriptMessage, reply: @escaping (Any?, String?) -> Void) {
        // 보안: 메인 프레임에서 온 메시지만 처리 (iframe 의 제3자 코드 차단)
        guard message.frameInfo.isMainFrame else {
            reply(nil, "Bridge is only available in the main frame")
            return
        }
        guard
            let body = message.body as? [String: Any],
            let action = body["action"] as? String
        else {
            reply(nil, "Invalid message: expected { action, params }")
            return
        }
        guard let handler = handlers[action] else {
            reply(nil, "Unknown action: \(action)")
            return
        }

        let params = body["params"].flatMap { $0 is NSNull ? nil : $0 }
        Task {
            do {
                let result = try await handler(params)
                reply(result, nil)
            } catch {
                reply(nil, error.localizedDescription)
            }
        }
    }

    /// 페이지 로드 시 주입되는 JS. `window.NativeBridge` 를 정의합니다.
    private static let shimScript = """
    (function () {
      if (window.\(AppConfig.bridgeGlobalName)) return;
      var handler = window.webkit && window.webkit.messageHandlers
        && window.webkit.messageHandlers.\(AppConfig.bridgeHandlerName);
      var listeners = {};
      window.\(AppConfig.bridgeGlobalName) = {
        isAvailable: !!handler,
        call: function (action, params) {
          if (!handler) return Promise.reject(new Error("Native bridge unavailable"));
          return handler.postMessage({ action: action, params: params === undefined ? null : params });
        },
        on: function (event, callback) {
          (listeners[event] = listeners[event] || []).push(callback);
          return function () { window.\(AppConfig.bridgeGlobalName).off(event, callback); };
        },
        off: function (event, callback) {
          listeners[event] = (listeners[event] || []).filter(function (cb) { return cb !== callback; });
        },
        _emit: function (event, payload) {
          (listeners[event] || []).slice().forEach(function (cb) {
            try { cb(payload); } catch (e) { console.error(e); }
          });
        }
      };
      window.dispatchEvent(new Event("nativebridgeready"));
    })();
    """

    // MARK: DEBUG: 웹 console / 에러를 Xcode 콘솔로 전달

    fileprivate static let consoleHandlerName = "nativeConsole"

    private static let consoleScript = """
    (function () {
      var h = window.webkit.messageHandlers.\(consoleHandlerName);
      function send(level, args) {
        try {
          h.postMessage({ level: level, message: Array.prototype.map.call(args, function (a) {
            if (a instanceof Error) return a.stack || a.message;
            if (typeof a === "object") { try { return JSON.stringify(a); } catch (e) {} }
            return String(a);
          }).join(" ") });
        } catch (e) {}
      }
      ["log", "info", "warn", "error", "debug"].forEach(function (level) {
        var original = console[level];
        console[level] = function () { send(level, arguments); original.apply(console, arguments); };
      });
      window.addEventListener("error", function (e) {
        send("error", [e.message + " (" + e.filename + ":" + e.lineno + ")"]);
      });
      window.addEventListener("unhandledrejection", function (e) { send("error", ["Unhandled rejection:", e.reason]); });
    })();
    """
}

private final class WeakConsoleHandler: NSObject, WKScriptMessageHandler {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "HybridAppBase", category: "WebConsole")

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        let level = body["level"] as? String ?? "log"
        let text = body["message"] as? String ?? ""
        switch level {
        case "error": Self.logger.error("[JS] \(text, privacy: .public)")
        case "warn": Self.logger.warning("[JS] \(text, privacy: .public)")
        default: Self.logger.info("[JS] \(text, privacy: .public)")
        }
    }
}

/// WKUserContentController 가 핸들러를 강하게 잡기 때문에 순환 참조를 피하기 위한 래퍼
private final class WeakMessageHandler: NSObject, WKScriptMessageHandlerWithReply {
    weak var target: JSBridge?

    init(target: JSBridge) {
        self.target = target
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor (Any?, String?) -> Void
    ) {
        guard let target else {
            replyHandler(nil, "Bridge released")
            return
        }
        target.handle(message, reply: replyHandler)
    }
}
