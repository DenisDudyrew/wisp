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
        .background(Lime.ink)
        .foregroundStyle(Lime.text)
        .onAppear { showOnboarding = !didFinishOnboarding }
        .sheet(isPresented: $showOnboarding) {
            OnboardingView {
                didFinishOnboarding = true
                showOnboarding = false
            }
        }
    }
}
