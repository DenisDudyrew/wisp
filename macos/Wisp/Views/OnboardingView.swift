import SwiftUI

/// Short three-step introduction shown the first time Wisp opens.
struct OnboardingView: View {
    let narrow: Bool
    let onFinish: () -> Void
    @State private var page = 0

    private let slides: [(String, String, String)] = [
        ("bolt.fill", "Добавьте первую точку", "Импортируйте ссылку на сервер или подписку и нажмите «Подключить VPN»."),
        ("dot.radiowaves.left.and.right", "Четыре режима выбора", "Выберите точку вручную или доверьте выбор Wisp. В автоматических режимах Wisp проверяет задержку доступных точек."),
        ("arrow.triangle.2.circlepath", "Восстановление связи", "В автоматическом режиме Wisp попробует найти рабочую точку при сбое. Текущие соединения могут прерваться."),
    ]

    private var last: Bool { page == slides.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Пропустить", action: onFinish)
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Lime.textFaint)
            }
            .padding(.bottom, 8)

            VStack(spacing: 0) {
                Image(systemName: slides[page].0)
                    .font(.system(size: 40, weight: .regular))
                    .foregroundStyle(Lime.acid)
                    .frame(width: narrow ? 76 : 96, height: narrow ? 76 : 96)
                    .background(
                        Color(hex: 0x242D1B),
                        in: RoundedRectangle(cornerRadius: 28, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .strokeBorder(Color(hex: 0x536B32), lineWidth: 1)
                    )
                    .shadow(color: Lime.acid.opacity(0.12), radius: 25)
                    .padding(.bottom, narrow ? 14 : 24)

                Text(slides[page].1)
                    .font(.system(size: narrow ? 20 : 24, weight: .bold))
                    .foregroundStyle(Lime.text)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 10)

                Text(slides[page].2)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Lime.textMuted)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .frame(maxWidth: 280)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(page)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
            .animation(.easeInOut(duration: 0.25), value: page)

            VStack(spacing: 20) {
                HStack(spacing: 8) {
                    ForEach(slides.indices, id: \.self) { index in
                        Capsule()
                            .fill(index == page ? Lime.acid : Color(hex: 0x414C36))
                            .frame(width: index == page ? 24 : 6, height: 6)
                            .onTapGesture {
                                withAnimation(.easeInOut(duration: 0.25)) { page = index }
                            }
                    }
                }
                .animation(.easeInOut(duration: 0.25), value: page)

                Button {
                    if last {
                        onFinish()
                    } else {
                        withAnimation(.easeInOut(duration: 0.25)) { page += 1 }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(last ? "Начать" : "Дальше")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(Lime.acidDeep)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Lime.acid, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(narrow ? 14 : 24)
        .frame(width: narrow ? 228 : 460, height: 380)
        .background(Lime.ink)
    }
}
