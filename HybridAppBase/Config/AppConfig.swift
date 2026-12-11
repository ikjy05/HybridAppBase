import Foundation

/// 웹 콘텐츠를 어디서 불러올지 정의합니다.
enum WebContentSource: Equatable {
    /// 원격 웹사이트 (예: https://example.com)
    case remote(URL)
    /// 앱 번들에 포함된 로컬 HTML 파일 (확장자 제외 파일명)
    case local(fileName: String)
}

/// 앱 전역 설정. 실제 서비스에 맞게 이 파일만 고치면 됩니다.
enum AppConfig {
    /// 시작 콘텐츠. 원격 사이트를 띄우려면 `.remote(URL(string: "https://...")!)` 로 바꾸세요.
    static let startSource: WebContentSource = .local(fileName: "index")

    /// 앱 안에서 열어도 되는 호스트. 이 목록 밖의 http(s) 링크는 시스템 브라우저로 엽니다.
    /// 비어 있으면 시작 URL의 호스트만 허용합니다.
    static let allowedHosts: Set<String> = []

    /// JS 브리지 메시지 핸들러 이름 (`window.webkit.messageHandlers.<name>`)
    static let bridgeHandlerName = "native"

    /// 웹에서 노출되는 브리지 전역 객체 이름 (`window.<name>`)
    static let bridgeGlobalName = "NativeBridge"

    /// User-Agent 끝에 덧붙일 문자열. 웹에서 앱 여부를 판별할 때 사용합니다.
    static let userAgentSuffix = "HybridAppBase/\(Bundle.main.appVersion)"
}

extension Bundle {
    var appVersion: String {
        infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    var buildNumber: String {
        infoDictionary?["CFBundleVersion"] as? String ?? "0"
    }
}
