import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject private var state: AppState
    let manual: () -> Void
    @State private var help = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "bolt.fill").font(.system(size: 36)).foregroundStyle(Lime.acid)
            Text("Добро пожаловать в Wisp").font(.title2.bold())
            Text("Скопируй ссылку на подписку или отдельную точку у своего VPN-провайдера.")
                .foregroundStyle(Lime.chipText)
            Button(action: state.importFromClipboard) {
                Label("Вставить из буфера", systemImage: "doc.on.clipboard")
                    .font(.headline).foregroundStyle(Lime.ink)
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                    .background(Lime.acid, in: RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain)
            Button("Ввести ссылку вручную", action: manual).buttonStyle(.plain)
            if state.isRefreshingSubscriptions { ProgressView("Загружаем подписку…") }
            if let error = state.importError {
                Text(error).font(.caption).foregroundStyle(Lime.amb)
            }
            Button("Что такое подписка?") { help.toggle() }
                .buttonStyle(.plain).foregroundStyle(Lime.acid)
            if help {
                Text("Это личная ссылка на список VPN-серверов. Её выдаёт провайдер в личном кабинете или боте. Wisp обновляет список автоматически. Не делись ссылкой с другими.")
                    .font(.callout).foregroundStyle(Lime.chipText)
            }
        }
        .multilineTextAlignment(.center)
        .disabled(state.isRefreshingSubscriptions)
        .frame(maxWidth: 350).padding(24).frame(maxWidth: .infinity)
    }
}
