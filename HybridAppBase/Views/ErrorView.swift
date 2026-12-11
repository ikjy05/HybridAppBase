import SwiftUI

/// 페이지 로드 실패 시 보여주는 화면
struct ErrorView: View {
    let error: Error
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(error.localizedDescription)
        } actions: {
            Button("다시 시도", action: retry)
                .buttonStyle(.borderedProminent)
        }
        .background(.background)
    }

    private var isOffline: Bool {
        guard let urlError = error as? URLError else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(urlError.code)
    }

    private var title: String { isOffline ? "인터넷 연결 없음" : "페이지를 불러올 수 없음" }
    private var symbol: String { isOffline ? "wifi.slash" : "exclamationmark.triangle" }
}

#Preview {
    ErrorView(error: URLError(.notConnectedToInternet)) {}
}
