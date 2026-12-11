import Foundation

/// 기본 제공 브리지 액션. 새 기능은 여기에 `bridge.register(...)` 로 추가하세요.
enum BridgeActions {
    struct BridgeError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func registerDefaults(on bridge: JSBridge) {
        // 연결 확인: 받은 값을 그대로 돌려줌
        bridge.register("ping") { params in
            ["pong": true, "echo": params ?? NSNull()]
        }

        // 앱/기기 정보
        bridge.register("getAppInfo") { _ in
            [
                "version": Bundle.main.appVersion,
                "build": Bundle.main.buildNumber,
                "platform": platformName,
                "osVersion": ProcessInfo.processInfo.operatingSystemVersionString,
            ]
        }

        // 시스템 브라우저/앱으로 URL 열기: { url: "https://..." }
        bridge.register("openURL") { params in
            guard
                let dict = params as? [String: Any],
                let string = dict["url"] as? String,
                let url = URL(string: string)
            else {
                throw BridgeError("openURL requires { url: string }")
            }
            WebViewModel.openExternally(url)
            return nil
        }
    }

    private static var platformName: String {
        #if os(visionOS)
        "visionos"
        #elseif os(iOS)
        "ios"
        #elseif os(macOS)
        "macos"
        #else
        "unknown"
        #endif
    }
}
