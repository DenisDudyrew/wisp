import SwiftUI

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @AppStorage("didFinishOnboarding") private var didFinishOnboarding = false
    @State private var showOnboarding = false
    @State private var narrow = false

    var body: some View {
        PointsView(narrow: narrow)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Bool.self) { $0.size.width < 345 } action: { isNarrow in
            narrow = isNarrow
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
        .overlay(alignment: .bottom) {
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
                    .padding(.bottom, 64)
                    .allowsHitTesting(false)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: state.toastMessage)
        .onAppear { showOnboarding = !didFinishOnboarding }
        .sheet(isPresented: $showOnboarding) {
            OnboardingView(narrow: narrow) {
                didFinishOnboarding = true
                showOnboarding = false
            }
        }
    }
}
