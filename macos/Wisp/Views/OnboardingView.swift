import SwiftUI

/// Short three-step introduction shown the first time Wisp opens.
struct OnboardingView: View {
    let onFinish: () -> Void
    @State private var page = 0

    private let slides: [(String, String, String)] = [
        ("bolt.fill", "Одна кнопка. Всё.", "Никаких «туннелей», «прокси» и «протоколов». Тапнул — и ты в сети."),
        ("dot.radiowaves.left.and.right", "Wisp выбирает за тебя", "Мы в реальном времени меряем все точки и подключаем к самой быстрой и живой."),
        ("arrow.triangle.2.circlepath", "Упало? Не заметил.", "Если сервер отвалился, Wisp переключит тебя на лету. Сессия не рвётся."),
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

            TabView(selection: $page.animation(.easeInOut(duration: 0.25))) {
                ForEach(slides.indices, id: \.self) { index in
                    VStack(spacing: 0) {
                        Image(systemName: slides[index].0)
                            .font(.system(size: 40, weight: .regular))
                            .foregroundStyle(Lime.acid)
                            .frame(width: 96, height: 96)
                            .background(
                                Color(hex: 0x242D1B),
                                in: RoundedRectangle(cornerRadius: 28, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 28, style: .continuous)
                                    .strokeBorder(Color(hex: 0x536B32), lineWidth: 1)
                            )
                            .shadow(color: Lime.acid.opacity(0.12), radius: 25)
                            .padding(.bottom, 24)

                        Text(slides[index].1)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(Lime.text)
                            .multilineTextAlignment(.center)
                            .padding(.bottom, 10)

                        Text(slides[index].2)
                            .font(.system(size: 13.5))
                            .foregroundStyle(Lime.textMuted)
                            .multilineTextAlignment(.center)
                            .lineSpacing(3)
                            .frame(maxWidth: 280)
                    }
                    .tag(index)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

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
                        Text(last ? "Погнали" : "Дальше")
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
        .padding(24)
        .frame(width: 460, height: 380)
        .background(Lime.ink)
    }
}
