import SwiftUI
import UIKit

/// Facts about the Share extension of this installed copy of Duo, read from the app bundle on the phone.
/// Each fact is checked on its own; an available App Group is *not* taken as proof that the extension works.
struct ShareDiagnostics {
    struct Fact: Identifiable {
        let id = UUID()
        let title: String
        let value: String
        let ok: Bool?          // nil = information only
    }

    struct Profile {
        var name: String?
        var appID: String?
        var team: String?
        var expires: Date?
        var groups: [String] = []
    }

    var facts: [Fact] = []
    /// One-line verdict for the top of the screen.
    var verdict: String = ""

    static func read() -> ShareDiagnostics {
        var d = ShareDiagnostics()
        let main = Bundle.main
        let version = main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        #if DUO_SHARE_BUILD
        let flavor = "тестовая с расширением"
        #else
        let flavor = "обычная (без расширения)"
        #endif
        d.add("Версия Duo", "\(version) (\(build)), сборка: \(flavor)")
        let appID = main.bundleIdentifier ?? "?"
        d.add("Bundle ID приложения на телефоне", appID)
        if let original = main.object(forInfoDictionaryKey: "ALTBundleIdentifier") as? String, original != appID {
            d.add("Исходный Bundle ID (до подписи SideStore)", original)
        }

        // 1. Is the extension inside the installed app at all?
        let plugins = main.builtInPlugInsURL
        let appexes = ((try? FileManager.default.contentsOfDirectory(at: plugins ?? URL(fileURLWithPath: "/nonexistent"), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "appex" }
        d.add("Расширения в установленном приложении", appexes.isEmpty ? "нет (папка PlugIns пуста или отсутствует)" : appexes.map(\.lastPathComponent).joined(separator: ", "),
              ok: !appexes.isEmpty)
        let appex = appexes.first { $0.lastPathComponent == "DuoShare.appex" }
        var extensionID = "?"
        if let appex, let ext = Bundle(url: appex) {
            let info = ext.infoDictionary ?? [:]
            extensionID = info["CFBundleIdentifier"] as? String ?? "?"
            d.add("Bundle ID расширения", extensionID)
            d.add("ID расширения начинается с ID приложения", extensionID.hasPrefix(appID + ".") ? "да" : "НЕТ — iOS не зарегистрирует такое расширение",
                  ok: extensionID.hasPrefix(appID + "."))
            let ns = info["NSExtension"] as? [String: Any] ?? [:]
            let point = ns["NSExtensionPointIdentifier"] as? String ?? "нет"
            d.add("Тип расширения", point, ok: point == "com.apple.share-services")
            d.add("Главный класс", ns["NSExtensionPrincipalClass"] as? String ?? "нет", ok: ns["NSExtensionPrincipalClass"] != nil)
            let attributes = ns["NSExtensionAttributes"] as? [String: Any] ?? [:]
            let rule = attributes["NSExtensionActivationRule"]
            let ruleText: String
            if let s = rule as? String { ruleText = s.contains("public.url") ? "предикат: ссылка или текст в любом вложении" : s }
            else if let dict = rule as? [String: Any] { ruleText = "словарь: " + dict.keys.sorted().joined(separator: ", ") }
            else { ruleText = "нет" }
            d.add("Правило показа в меню", ruleText, ok: rule != nil)
            let extVersion = info["CFBundleVersion"] as? String
            d.add("Версия расширения совпадает с приложением", extVersion == build ? "да" : "нет (\(extVersion ?? "?"))", ok: extVersion == build)
            let exe = appex.appendingPathComponent(info["CFBundleExecutable"] as? String ?? "DuoShare")
            let size = (try? FileManager.default.attributesOfItem(atPath: exe.path)[.size] as? NSNumber)?.intValue ?? 0
            d.add("Исполняемый файл расширения", size > 0 ? "есть, \(size / 1024) КБ" : "НЕТ", ok: size > 0)
            let extProfile = profile(at: appex.appendingPathComponent("embedded.mobileprovision"))
            d.addProfile("Профиль расширения", extProfile, bundleID: extensionID)
            let extGroups = info["ALTAppGroups"] as? [String] ?? []
            d.add("App Group расширения (по данным SideStore)", extGroups.isEmpty ? "не указана" : extGroups.joined(separator: ", "), ok: !extGroups.isEmpty)
        } else if !appexes.isEmpty || plugins != nil {
            d.add("DuoShare.appex", "не найден", ok: false)
        }

        // 2. Signing of the app itself.
        d.addProfile("Профиль приложения", profile(at: main.bundleURL.appendingPathComponent("embedded.mobileprovision")), bundleID: appID)

        // 3. App Group: needed to hand links over, but not proof that the extension is registered.
        let groups = main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        d.add("App Group приложения (по данным SideStore)", groups.isEmpty ? "не указана" : groups.joined(separator: ", "), ok: groups.isEmpty ? nil : true)
        let folder = ShareInbox.folder()
        d.add("Общая папка доступна приложению", folder != nil ? "да (\(ShareInbox.groupIdentifier))" : "нет", ok: folder != nil)
        if let folder {
            d.add("Ссылок ждут переноса в Duo", "\(ShareInbox.pending(in: folder).count)")
            if let beat = ShareInbox.lastExtensionRun(in: folder) {
                d.add("Расширение последний раз запускалось", beat.formatted(date: .abbreviated, time: .standard), ok: true)
            } else {
                d.add("Расширение последний раз запускалось", "ни разу (iOS его не открывала)", ok: nil)
            }
        }

        // Verdict.
        if appex == nil {
            d.verdict = appexes.isEmpty && !(flavor.hasPrefix("тест"))
                ? "Это обычная сборка: расширения в ней нет."
                : "Расширения нет в установленном приложении: SideStore не установил его или убрал при установке."
        } else if !extensionID.hasPrefix(appID + ".") {
            d.verdict = "Расширение есть, но его Bundle ID не принадлежит приложению — iOS его не регистрирует."
        } else if folder != nil, ShareInbox.lastExtensionRun(in: folder!) != nil {
            d.verdict = "Расширение установлено и уже запускалось."
        } else {
            d.verdict = "Расширение установлено и подписано. Если Duo нет в меню «Поделиться», нажмите «Проверить меню» ниже и пришлите отчёт."
        }
        return d
    }

    private mutating func add(_ title: String, _ value: String, ok: Bool? = nil) {
        facts.append(Fact(title: title, value: value, ok: ok))
    }

    private mutating func addProfile(_ title: String, _ p: Profile?, bundleID: String) {
        guard let p else { add(title, "нет embedded.mobileprovision (не подписано для устройства)", ok: false); return }
        // "TEAMID.bundle.id" or a wildcard; the part after the team must cover this bundle id.
        let profileID = p.appID.map { id -> String in
            guard let dot = id.firstIndex(of: ".") else { return id }
            return String(id[id.index(after: dot)...])
        } ?? "?"
        let matches = profileID == bundleID || (profileID.hasSuffix("*") && bundleID.hasPrefix(String(profileID.dropLast())))
        add(title, "\(p.name ?? "?") · App ID \(profileID) · команда \(p.team ?? "?")", ok: matches)
        if !matches { add("\(title): App ID", "не совпадает с Bundle ID \(bundleID) — iOS не примет такое расширение", ok: false) }
        if let e = p.expires { add("\(title): действует до", e.formatted(date: .abbreviated, time: .shortened), ok: e > Date()) }
        add("\(title): App Groups", p.groups.isEmpty ? "нет" : p.groups.joined(separator: ", "), ok: p.groups.isEmpty ? nil : true)
    }

    /// Reads the plist inside a provisioning profile (it is wrapped in a CMS signature; the plist is plain text inside).
    static func profile(at url: URL) -> Profile? {
        guard let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8)),
              let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
        else { return nil }
        var p = Profile()
        p.name = plist["Name"] as? String
        p.team = (plist["TeamIdentifier"] as? [String])?.first
        p.expires = plist["ExpirationDate"] as? Date
        let ent = plist["Entitlements"] as? [String: Any] ?? [:]
        p.appID = ent["application-identifier"] as? String
        p.groups = ent["com.apple.security.application-groups"] as? [String] ?? []
        return p
    }

    var reportText: String {
        (["Duo — диагностика «Поделиться»", verdict, ""] + facts.map { f in
            let mark = f.ok == nil ? "·" : (f.ok! ? "✓" : "✗")
            return "\(mark) \(f.title): \(f.value)"
        }).joined(separator: "\n")
    }
}

/// Settings → «Диагностика „Поделиться“».
struct ShareDiagnosticsView: View {
    @State private var diagnostics = ShareDiagnostics.read()
    @State private var showShareTest = false
    @State private var copied = false

    var body: some View {
        List {
            Section {
                Text(diagnostics.verdict).font(.subheadline.weight(.medium))
                    .accessibilityIdentifier("share-diag-verdict")
            }
            Section {
                ForEach(diagnostics.facts) { f in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: f.ok == nil ? "info.circle" : (f.ok! ? "checkmark.circle.fill" : "xmark.octagon.fill"))
                            .foregroundStyle(f.ok == nil ? Color.secondary : (f.ok! ? Color.green : Color.red))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.title).font(.subheadline)
                            Text(f.value).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
            }
            Section {
                Button { showShareTest = true } label: { Label("Проверить меню «Поделиться»", systemImage: "square.and.arrow.up") }
                    .accessibilityIdentifier("share-diag-test")
                Button {
                    UIPasteboard.general.string = diagnostics.reportText
                    copied = true
                } label: { Label(copied ? "Отчёт скопирован" : "Скопировать отчёт", systemImage: copied ? "checkmark" : "doc.on.doc") }
                Button { diagnostics = ShareDiagnostics.read() } label: { Label("Обновить", systemImage: "arrow.clockwise") }
            } footer: {
                Text("«Проверить меню» открывает обычное меню «Поделиться» со ссылкой YouTube. Если Duo там есть — расширение зарегистрировано; после нажатия на Duo строка «последний запуск» обновится.")
            }
        }
        .navigationTitle("Диагностика «Поделиться»")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showShareTest, onDismiss: { diagnostics = ShareDiagnostics.read() }) {
            ActivityView(items: [URL(string: "https://www.youtube.com/shorts/xCSifKKaw2M")!]).ignoresSafeArea()
        }
    }
}
