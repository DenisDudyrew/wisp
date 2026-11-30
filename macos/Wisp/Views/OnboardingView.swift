import SwiftUI

/// Short three-step introduction shown the first time Wisp opens.
struct OnboardingView: View {
    let onFinish: () -> Void
    @State private var page = 0

    private let pages: [(String, String, String)] = [
        ("link", "Добавь свои точки", "Вставь ссылку или URL подписки. Секреты останутся в Keychain на этом Mac."),
        ("waveform.path", "Wisp проверит их", "В автоматическом режиме Wisp измеряет отклик через каждый узел и выбирает живой маршрут."),
        ("power", "Подключайся одним нажатием", "Выбери скорость, стабильность или конкретную точку. Правила доменов можно настроить отдельно."),
    ]

    var body: some View {
        VStack(spacing: 20) {
            HStack {
                Spacer()
                Button("Пропустить", action: onFinish)
                    .buttonStyle(.plain)
                    .foregroundStyle(Lime.textMuted)
            }
            TabView(selection: $page) {
                ForEach(pages.indices, id: \.self) { index in
                    VStack(spacing: 18) {
                        Image(systemName: pages[index].0)
                            .font(.system(size: 46, weight: .light))
                            .foregroundStyle(Lime.acid)
                            .frame(height: 74)
                        Text(pages[index].1)
                            .font(.title2.weight(.bold))
                            .foregroundStyle(Lime.text)
                        Text(pages[index].2)
                            .font(.body)
                            .foregroundStyle(Lime.textMuted)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 350)
                    }
                    .tag(index)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            Button(page == pages.count - 1 ? "Поехали" : "Дальше") {
                if page == pages.count - 1 { onFinish() } else { page += 1 }
            }
            .buttonStyle(.borderedProminent)
            .tint(Lime.acid)
            .foregroundStyle(Lime.acidDeep)
            .controlSize(.large)
            .frame(maxWidth: .infinity)
        }
        .padding(24)
        .frame(width: 460, height: 380)
        .background(Lime.ink)
    }
}
