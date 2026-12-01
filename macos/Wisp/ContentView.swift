import SwiftUI

/// Главный экран: 2 колонки (подключение | точки) — docs/UX.md.
struct ContentView: View {
    @EnvironmentObject var state: AppState
    @AppStorage("didFinishOnboarding") private var didFinishOnboarding = false
    @State private var showOnboarding = false

    var body: some View {
        HStack(spacing: 0) {
            ConnectView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider().overlay(Lime.line)
            PointsView()
                .frame(width: 300)
                .frame(maxHeight: .infinity)
        }
        .background(
            ZStack {
                Lime.ink
                RadialGradient(
                    colors: [Lime.acid.opacity(0.09), .clear],
                    center: .topLeading,
                    startRadius: 0,
                    endRadius: 420
                )
                RadialGradient(
                    colors: [Lime.acidDeep.opacity(0.6), .clear],
                    center: .bottomTrailing,
                    startRadius: 0,
                    endRadius: 480
                )
            }
        )
        .foregroundStyle(Lime.text)
        .overlay(alignment: .top) {
            if let message = state.toastMessage {
                Text(message)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Lime.acid)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Lime.toastBg, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Lime.toastBorder, lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                    .padding(.top, 14)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: state.toastMessage)
        .onAppear { showOnboarding = !didFinishOnboarding }
        .sheet(isPresented: $showOnboarding) {
            OnboardingView {
                didFinishOnboarding = true
                showOnboarding = false
            }
        }
    }
}
