import SwiftUI

struct WatchRootView: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            switch model.phase {
            case .waiting:
                WatchWaitingView()
            case .loading:
                WatchLoadingView()
            case .unsupported(let message):
                WatchUnsupportedView(message: message)
            case .failed(let message):
                WatchFailureView(message: message)
            case .ready:
                if let controller = model.realtimeController {
                    WatchRealtimeCallView(controller: controller)
                } else {
                    WatchChatView()
                }
            }
        }
        .task {
            model.start()
        }
        .onChange(of: scenePhase) { _, phase in
            model.handleScenePhase(phase)
        }
    }
}

struct WatchWaitingView: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "applewatch.radiowaves.left.and.right")
                .font(.system(size: 26))
                .foregroundStyle(WatchTheme.accent)
            Text("Open Nui on iPhone")
                .font(.system(size: 15, weight: .semibold))
                .multilineTextAlignment(.center)
            Text("Your active connection syncs here automatically.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Check Again") {
                model.requestConnectionFromPhone()
            }
            .font(.system(size: 12, weight: .semibold))
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 8)
    }
}

struct WatchLoadingView: View {
    var body: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text("Connecting…")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
    }
}

struct WatchUnsupportedView: View {
    @Environment(WatchModel.self) private var model
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "applewatch.slash")
                .font(.system(size: 24))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 13, weight: .semibold))
                .multilineTextAlignment(.center)
            Text("Choose an Open WebUI connection on iPhone.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Check Again") {
                model.requestConnectionFromPhone()
            }
            .font(.system(size: 12, weight: .semibold))
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 8)
    }
}

struct WatchFailureView: View {
    @Environment(WatchModel.self) private var model
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 24))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 12))
                .multilineTextAlignment(.center)
            HStack(spacing: 6) {
                Button("Retry") {
                    model.retryConnection()
                }
                Button("Check Phone") {
                    model.requestConnectionFromPhone()
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 8)
    }
}
