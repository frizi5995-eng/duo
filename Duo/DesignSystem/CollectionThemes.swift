import SwiftUI
import UIKit
import DuoCore

/// Atmosphere of a screen. The active section, filter or collection decides the theme (see `ThemeDetector` and the
/// screens); this file turns a theme into an accent colour and a full-screen background (`ThemeArt`).
/// The user's "Интенсивность оформления" (0–100 %) scales the background; 0 % is the plain Duo look.
struct ThemeStyle {
    /// Accent for selected chips and prominent buttons (light, dark). White text sits on it, so both variants keep
    /// a contrast of at least 4:1 against white.
    let accent: (UInt32, UInt32)

    static func of(_ theme: CollectionTheme) -> ThemeStyle? {
        switch theme {
        case .auto, .neutral: return nil
        case .winter: return ThemeStyle(accent: (0x4A7AA3, 0x4A7AA3))
        case .alpine: return ThemeStyle(accent: (0x3D6B94, 0x46769F))
        case .christmas: return ThemeStyle(accent: (0xA8443C, 0xB8524A))
        case .romance: return ThemeStyle(accent: (0xAD566E, 0xB65C75))
        case .summer: return ThemeStyle(accent: (0x1F7A86, 0x24818D))
        case .mediterranean: return ThemeStyle(accent: (0x1E6A96, 0x2472A0))
        case .spring: return ThemeStyle(accent: (0x467F51, 0x4C8857))
        case .autumn: return ThemeStyle(accent: (0xA0552C, 0xAC5E34))
        case .travel: return ThemeStyle(accent: (0x31767C, 0x3A848B))
        case .classic: return ThemeStyle(accent: (0x4B5563, 0x5B6577))
        case .together: return ThemeStyle(accent: (0xA65A3C, 0xB0633F))
        }
    }

    var accentColor: Color { Color.dynamic(light: accent.0, dark: accent.1) }
}

extension CollectionTheme {
    var title: String {
        switch self {
        case .auto: return String(localized: "Автоматически")
        case .neutral: return String(localized: "Стандартная")
        case .winter: return String(localized: "Зима")
        case .alpine: return String(localized: "Альпийская зима")
        case .christmas: return String(localized: "Новый год")
        case .romance: return String(localized: "Романтика")
        case .summer: return String(localized: "Лето")
        case .mediterranean: return String(localized: "Средиземноморье")
        case .spring: return String(localized: "Весна")
        case .autumn: return String(localized: "Осень")
        case .travel: return String(localized: "Путешествия")
        case .classic: return String(localized: "Классика")
        case .together: return String(localized: "Вместе")
        }
    }

    var style: ThemeStyle? { ThemeStyle.of(self) }
    /// Accent for this theme, or the app's own accent for the standard look.
    var accent: Color { style?.accentColor ?? DS.accent }
}

extension Color {
    /// A colour that follows light and dark mode.
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { traits in
            let v = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                           blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        })
    }
}

/// The user's single appearance setting.
enum ThemeIntensity {
    static let key = "themeIntensity"
    /// Recommended value.
    static let standard = 65
}

/// Page background for a theme: the plain system background for the standard look, otherwise the full-screen art.
struct ThemedBackground: View {
    let theme: CollectionTheme
    /// Forms sit on the grouped background colour, lists on the plain one.
    var grouped = false
    @AppStorage(ThemeIntensity.key) private var intensity = ThemeIntensity.standard

    var body: some View {
        if theme == .neutral || theme == .auto || intensity <= 0 {
            (grouped ? DS.groupedPage : DS.page)
                .ignoresSafeArea()
                .accessibilityHidden(true)
        } else {
            ThemeArt(theme: theme, intensity: Double(intensity) / 100, grouped: grouped)
                .ignoresSafeArea()
        }
    }
}

extension View {
    /// Applies a theme to a screen: full-screen background behind everything (it stays still while the content
    /// scrolls) and the accent. Changing the theme cross-fades briefly, or switches at once with Reduce Motion.
    /// `showsMotif` is kept for older call sites; decoration is always part of the background now.
    func collectionTheme(_ theme: CollectionTheme, showsMotif: Bool = true, grouped: Bool = false) -> some View {
        modifier(CollectionThemeModifier(theme: theme, grouped: grouped))
    }
}

private struct CollectionThemeModifier: ViewModifier {
    let theme: CollectionTheme
    let grouped: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ThemeIntensity.key) private var intensity = ThemeIntensity.standard

    func body(content: Content) -> some View {
        let effective: CollectionTheme = intensity <= 0 ? .neutral : theme
        content
            .background {
                ZStack {
                    ThemedBackground(theme: effective, grouped: grouped)
                        .id(effective)
                        .transition(.opacity)
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: effective)
            }
            .tint(effective.accent)
            .environment(\.duoAccent, effective.accent)
    }
}

private struct DuoAccentKey: EnvironmentKey {
    static let defaultValue: Color = DS.accent
}

extension EnvironmentValues {
    /// Accent of the current screen's theme (chips read it for their selected state).
    var duoAccent: Color {
        get { self[DuoAccentKey.self] }
        set { self[DuoAccentKey.self] = newValue }
    }
}

/// Small preview of a theme for the picker: the real background, scaled down.
struct ThemeSwatch: View {
    let theme: CollectionTheme
    var resolved: CollectionTheme? = nil

    var body: some View {
        let shown = theme == .auto ? (resolved ?? .neutral) : theme
        ZStack {
            if shown == .neutral {
                DS.surface
                Circle().fill(DS.accent).frame(width: 8, height: 8)
            } else {
                ThemeArt(theme: shown, intensity: 0.9)
            }
            if theme == .auto {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(4)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.hairline, lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

/// Compact picker: "Автоматически", "Стандартная", then the themes, each with a live preview.
/// Optional: the automatic theme is the default everywhere.
struct ThemePickerSheet: View {
    let title: String
    let current: CollectionTheme
    /// What "Автоматически" resolves to right now (shown in its subtitle). nil hides the automatic option.
    let automatic: CollectionTheme?
    let choose: (CollectionTheme) -> Void
    @Environment(\.dismiss) private var dismiss

    private var options: [CollectionTheme] {
        (automatic == nil ? [] : [.auto]) + [.neutral, .winter, .alpine, .christmas, .romance, .summer, .mediterranean,
                                             .spring, .autumn, .travel, .classic, .together]
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(options, id: \.self) { theme in
                        Button {
                            choose(theme)
                            Haptics.light()
                            dismiss()
                        } label: {
                            HStack(spacing: 14) {
                                ThemeSwatch(theme: theme, resolved: automatic)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(theme.title).foregroundStyle(.primary)
                                    if theme == .auto, let automatic {
                                        Text(String(localized: "Сейчас: \(automatic.title)"))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if theme == current {
                                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(DS.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("theme-\(theme.rawValue)")
                    }
                } footer: {
                    if automatic != nil {
                        Text("Тема подбирается сама по названию коллекции и её содержимому. Выбирать вручную не обязательно; выбранная вручную тема сама не меняется.")
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
