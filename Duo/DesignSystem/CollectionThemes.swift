import SwiftUI
import UIKit
import DuoCore

/// Visual atmosphere of a collection, drawn natively: a soft tint that fades into the page at the top of the screen,
/// an accent for chips and buttons, and a few faint symbols in the top corner. Nothing is drawn over text or
/// photos: the decoration lives in the background layer, above the content's starting point, and stays out of
/// the way in light and dark mode. No images are downloaded.
struct ThemeStyle {
    let theme: CollectionTheme
    /// Tint at the top of the page (light, dark).
    let tint: (UInt32, UInt32)
    /// Accent for selected chips and prominent buttons (light, dark). White text sits on it, so both variants keep
    /// a contrast of at least 4:1 against white.
    let accent: (UInt32, UInt32)
    /// SF Symbols placed faintly in the top corner.
    let motif: [String]

    static func of(_ theme: CollectionTheme) -> ThemeStyle? {
        switch theme {
        case .auto, .neutral: return nil
        case .winter: return ThemeStyle(theme: theme, tint: (0xE3EDF6, 0x1A2633), accent: (0x4A7AA3, 0x4A7AA3), motif: ["snowflake", "snowflake", "snowflake"])
        case .christmas: return ThemeStyle(theme: theme, tint: (0xF2ECE2, 0x22281F), accent: (0xA8443C, 0xB8524A), motif: ["sparkle", "star.fill", "sparkle"])
        case .romance: return ThemeStyle(theme: theme, tint: (0xF8E9EC, 0x2B1E23), accent: (0xAD566E, 0xB65C75), motif: ["heart", "sparkle", "heart"])
        case .summer: return ThemeStyle(theme: theme, tint: (0xFBEEDC, 0x2B2418), accent: (0xA0611E, 0xAD6A26), motif: ["sun.max", "water.waves", "sun.min"])
        case .spring: return ThemeStyle(theme: theme, tint: (0xEBF4E6, 0x1C261C), accent: (0x467F51, 0x4C8857), motif: ["leaf", "camera.macro", "leaf"])
        case .autumn: return ThemeStyle(theme: theme, tint: (0xF5E6D6, 0x2A1F17), accent: (0xA0552C, 0xAC5E34), motif: ["leaf.fill", "leaf", "leaf.fill"])
        case .travel: return ThemeStyle(theme: theme, tint: (0xE4F0F1, 0x162427), accent: (0x31767C, 0x3A848B), motif: ["airplane", "map", "mappin"])
        }
    }

    var tintColor: Color { Color.dynamic(light: tint.0, dark: tint.1) }
    var accentColor: Color { Color.dynamic(light: accent.0, dark: accent.1) }
}

extension CollectionTheme {
    var title: String {
        switch self {
        case .auto: return String(localized: "Автоматически")
        case .neutral: return String(localized: "Стандартная")
        case .winter: return String(localized: "Зима")
        case .christmas: return String(localized: "Новый год")
        case .romance: return String(localized: "Романтика")
        case .summer: return String(localized: "Лето")
        case .spring: return String(localized: "Весна")
        case .autumn: return String(localized: "Осень")
        case .travel: return String(localized: "Путешествия")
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

/// Page background for a theme. Standard theme = the plain system background.
struct ThemedBackground: View {
    let theme: CollectionTheme
    /// Decorations are hidden in dense screens (forms, detail pages).
    var showsMotif = true
    /// Forms sit on the grouped background colour, lists on the plain one.
    var grouped = false

    var body: some View {
        let base = grouped ? DS.groupedPage : DS.page
        ZStack(alignment: .top) {
            base
            if let style = theme.style {
                LinearGradient(colors: [style.tintColor, style.tintColor.opacity(0.55), base.opacity(0)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 420)
                    .frame(maxHeight: .infinity, alignment: .top)
                if showsMotif {
                    MotifCorner(symbols: style.motif, color: style.accentColor)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Three small, faint symbols in the bottom trailing corner, above the tab bar and behind the content: cards and
/// text always cover them, never the other way round. Static: no animation, nothing for Reduce Motion to stop.
private struct MotifCorner: View {
    let symbols: [String]
    let color: Color

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ForEach(Array(symbols.prefix(3).enumerated()), id: \.offset) { index, name in
                Image(systemName: name)
                    .font(.system(size: [30, 17, 22][index], weight: .light))
                    .foregroundStyle(color.opacity(0.13))
                    .rotationEffect(.degrees([-12, 8, 18][index]))
                    .offset(x: [-26, -84, -58][index], y: [-112, -104, -150][index])
            }
        }
    }
}

extension View {
    /// Applies a collection theme to a screen: background and accent. The change is a short cross-fade,
    /// or instant with Reduce Motion.
    func collectionTheme(_ theme: CollectionTheme, showsMotif: Bool = true, grouped: Bool = false) -> some View {
        modifier(CollectionThemeModifier(theme: theme, showsMotif: showsMotif, grouped: grouped))
    }
}

private struct CollectionThemeModifier: ViewModifier {
    let theme: CollectionTheme
    let showsMotif: Bool
    let grouped: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background { ThemedBackground(theme: theme, showsMotif: showsMotif, grouped: grouped) }
            .tint(theme.accent)
            .environment(\.duoAccent, theme.accent)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: theme)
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

/// Small preview of a theme for the picker: the tint, the accent and the motif, in the current appearance.
struct ThemeSwatch: View {
    let theme: CollectionTheme
    var resolved: CollectionTheme? = nil

    var body: some View {
        let shown = theme == .auto ? (resolved ?? .neutral) : theme
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: [shown.style?.tintColor ?? DS.surface, DS.page], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(DS.hairline, lineWidth: 0.5)
            if let symbol = shown.style?.motif.first {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(shown.accent)
            } else {
                Circle().fill(DS.accent).frame(width: 8, height: 8)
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
        .accessibilityHidden(true)
    }
}

/// Compact picker: "Автоматически", "Стандартная", then the themes, each with a live preview.
struct ThemePickerSheet: View {
    let title: String
    let current: CollectionTheme
    /// What "Автоматически" resolves to right now (shown in its subtitle). nil hides the automatic option.
    let automatic: CollectionTheme?
    let choose: (CollectionTheme) -> Void
    @Environment(\.dismiss) private var dismiss

    private var options: [CollectionTheme] {
        (automatic == nil ? [] : [.auto]) + [.neutral, .winter, .christmas, .romance, .summer, .spring, .autumn, .travel]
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
                        Text("Автоматическая тема подбирается по названию коллекции и её содержимому. Выбранная вручную тема сама не меняется.")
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
