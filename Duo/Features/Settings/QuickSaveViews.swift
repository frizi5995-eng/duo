import SwiftUI
import DuoCore

/// One-time setup of saving from the Share menu, in as few steps as iOS allows for a sideloaded app.
struct QuickSaveSetupView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if Bundle.main.builtInPlugInsURL.map({ FileManager.default.fileExists(atPath: $0.appendingPathComponent("DuoShare.appex").path) }) == true {
                    Section {
                        Label("В эту сборку встроено расширение Duo для меню «Поделиться».", systemImage: "puzzlepiece.extension")
                        Text("TikTok → «Поделиться» → «Ещё» → Duo. Проверить, видит ли его iOS: Настройки → «Диагностика „Поделиться“».")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    step(1, "Откройте «Команды» и нажмите «+».")
                    step(2, "Найдите действие «Сохранить в Duo» и добавьте его. Ссылка подставится сама.")
                    step(3, "Нажмите ⓘ внизу и включите «Показывать на экране „Поделиться“».")
                    step(4, "Готово: TikTok, Instagram, YouTube, Pinterest или Safari → «Поделиться» → «Сохранить в Duo».")
                } header: {
                    Text("Один раз, около минуты")
                } footer: {
                    Text("Duo не открывается: ссылка записывается сразу, раздел выбирается сам. В TikTok команда находится за кнопкой «Ещё».")
                }
                Section {
                    Button {
                        if let url = URL(string: "shortcuts://create-shortcut") { openExternally(url) }
                    } label: {
                        Label("Открыть «Команды»", systemImage: "square.2.layers.3d")
                    }
                    .accessibilityIdentifier("open-shortcuts")
                }
            }
            .navigationTitle("Быстрое сохранение")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }
        .presentationDetents([.large])
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(DS.accent, in: Circle())
            Text(text).font(.subheadline)
        }
        .padding(.vertical, 2)
    }
}

/// Live preview for the intensity slider: two themes with a sample card on top, so the effect on a real screen
/// (background behind content) is visible at once.
struct IntensityPreview: View {
    let intensity: Int

    var body: some View {
        HStack(spacing: 10) {
            sample(.romance)
            sample(.alpine)
        }
        .frame(height: 150)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Превью оформления"))
        .accessibilityIdentifier("intensity-preview")
    }

    private func sample(_ theme: CollectionTheme) -> some View {
        ZStack(alignment: .bottomLeading) {
            if intensity > 0 {
                ThemeArt(theme: theme, intensity: Double(intensity) / 100)
            } else {
                DS.page
            }
            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(DS.placeholder)
                    .frame(width: 54, height: 70)
                Text(theme.title).font(.caption.weight(.medium)).foregroundStyle(.primary)
            }
            .padding(10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DS.hairline, lineWidth: 0.5))
    }
}
