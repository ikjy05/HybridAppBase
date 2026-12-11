import SwiftUI

struct ContentView: View {
    @State private var model = WebViewModel()
    @State private var promptText = ""
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack(alignment: .top) {
            WebView(model: model, isLoading: model.isLoading)
                .ignoresSafeArea(edges: .bottom)

            if model.isLoading {
                ProgressView(value: model.progress)
                    .progressViewStyle(.linear)
                    .transition(.opacity)
            }

            if let error = model.loadError {
                ErrorView(error: error) { model.reload() }
            }
        }
        .animation(.default, value: model.isLoading)
        .task { model.loadStart() }
        .onChange(of: scenePhase) { _, phase in
            // 예시: 앱 상태 변화를 웹으로 알림
            model.bridge.emit("appStateChanged", payload: ["state": "\(phase)"])
        }
        .alert(
            model.title ?? "",
            isPresented: dialogPresented,
            presenting: model.dialog
        ) { dialog in
            dialogButtons(for: dialog)
        } message: { dialog in
            Text(dialog.message)
        }
        #if os(macOS)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button("뒤로", systemImage: "chevron.left") { model.goBack() }
                    .disabled(!model.canGoBack)
                Button("앞으로", systemImage: "chevron.right") { model.goForward() }
                    .disabled(!model.canGoForward)
            }
            ToolbarItem {
                Button("새로고침", systemImage: "arrow.clockwise") { model.reload() }
                    .keyboardShortcut("r")
            }
        }
        .navigationTitle(model.title ?? "")
        #endif
    }

    // MARK: JS 대화상자

    private var dialogPresented: Binding<Bool> {
        Binding(
            get: { model.dialog != nil },
            set: { if !$0 { model.dialog = nil } }
        )
    }

    @ViewBuilder
    private func dialogButtons(for dialog: JSDialog) -> some View {
        switch dialog.kind {
        case .alert(let completion):
            Button("확인") { completion() }

        case .confirm(let completion):
            Button("취소", role: .cancel) { completion(false) }
            Button("확인") { completion(true) }

        case .prompt(let defaultText, let completion):
            TextField("", text: $promptText)
                .onAppear { promptText = defaultText ?? "" }
            Button("취소", role: .cancel) { completion(nil) }
            Button("확인") { completion(promptText) }
        }
    }
}

#Preview {
    ContentView()
}
