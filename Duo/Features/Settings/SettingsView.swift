import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import DuoCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    // Backup
    @State private var isExporting = false
    @State private var backupFile: ShareFile?
    @State private var showImporter = false
    @State private var isRestoring = false
    @State private var backupMessage: String?
    @State private var lastBackup = Prefs.lastBackupAt

    // AI
    @State private var hasKey = Keychain.readAPIKey() != nil
    @State private var keyDraft = ""
    @State private var modelDraft = Prefs.aiModel
    @State private var automatic = Prefs.aiAutomatic
    @State private var isVerifying = false
    @State private var aiMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                quickSave
                backup
                ai
                about
            }
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }.accessibilityIdentifier("settings-done")
                }
            }
            .sheet(item: $backupFile) { file in
                ActivityView(items: [file.url]).ignoresSafeArea()
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data, .item]) { result in
                if case .success(let url) = result { restore(from: url) }
            }
        }
    }

    // MARK: Quick save

    private var quickSave: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("Сохранять прямо из TikTok, Instagram и Safari")
                    .font(.subheadline.weight(.semibold))
                Text("1. В приложении «Команды» создайте команду с действием «Сохранить в Duo».\n2. В её настройках включите «На странице экспорта».\n3. В любом приложении нажмите «Поделиться» и выберите эту команду.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            Button {
                if let url = URL(string: "shortcuts://") { openExternally(url) }
            } label: {
                Label("Открыть «Команды»", systemImage: "square.2.layers.3d")
            }
        } header: {
            Text("Быстрое сохранение")
        } footer: {
            Text("Внутри Duo достаточно скопировать ссылку и нажать «+» → «Вставить».")
        }
    }

    // MARK: Backup

    private var backup: some View {
        Section {
            Button {
                exportBackup()
            } label: {
                HStack {
                    Label("Создать резервную копию", systemImage: "arrow.up.doc")
                    Spacer()
                    if isExporting { ProgressView() }
                }
            }
            .disabled(isExporting || isRestoring)
            .accessibilityIdentifier("backup-export")

            Button {
                showImporter = true
            } label: {
                HStack {
                    Label("Восстановить из копии", systemImage: "arrow.down.doc")
                    Spacer()
                    if isRestoring { ProgressView() }
                }
            }
            .disabled(isExporting || isRestoring)
            .accessibilityIdentifier("backup-import")

            if let backupMessage {
                Text(backupMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("backup-message")
            }
        } header: {
            Text("Резервная копия")
        } footer: {
            if let lastBackup {
                Text("Последняя копия: \(lastBackup.formatted(date: .abbreviated, time: .shortened)). В файле — все записи, фото и видео. Сохраните его в «Файлы» или iCloud Drive: при удалении приложения данные с iPhone стираются.")
            } else {
                Text("В файле — все записи, фото и видео. Сохраните его в «Файлы» или iCloud Drive: при удалении приложения данные с iPhone стираются.")
            }
        }
    }

    private func exportBackup() {
        isExporting = true
        backupMessage = nil
        Task {
            do {
                let url = try await BackupService.export(library: model.library)
                lastBackup = Prefs.lastBackupAt
                backupFile = ShareFile(url: url)
            } catch {
                backupMessage = String(localized: "Не удалось создать копию: \(error.localizedDescription)")
            }
            isExporting = false
        }
    }

    private func restore(from url: URL) {
        isRestoring = true
        backupMessage = nil
        Task {
            do {
                let summary = try await BackupService.restore(from: url, library: model.library)
                backupMessage = summary.total == 0 && summary.collections == 0
                    ? String(localized: "В копии нет ничего нового: всё уже есть в приложении.")
                    : String(localized: "Восстановлено: тренды — \(summary.trends), желания — \(summary.wishes), идеи — \(summary.ideas).")
                Haptics.success()
            } catch let error as BackupError {
                switch error {
                case .notABackup: backupMessage = String(localized: "Это не файл резервной копии Duo.")
                case .unsupportedVersion: backupMessage = String(localized: "Копия создана более новой версией Duo. Обновите приложение.")
                default: backupMessage = String(localized: "Файл копии повреждён.")
                }
            } catch {
                backupMessage = String(localized: "Не удалось прочитать файл: \(error.localizedDescription)")
            }
            isRestoring = false
        }
    }

    // MARK: AI

    private var ai: some View {
        Section {
            if hasKey {
                HStack {
                    Label("Ключ сохранён в Связке ключей", systemImage: "checkmark.seal")
                    Spacer()
                    Button("Удалить", role: .destructive) {
                        Keychain.saveAPIKey("")
                        hasKey = false
                        aiMessage = nil
                    }
                    .buttonStyle(.borderless)
                }
                Toggle("Объяснять новые тренды автоматически", isOn: $automatic)
                    .onChange(of: automatic) { _, value in Prefs.aiAutomatic = value }
                LabeledContent("Модель") {
                    TextField(ClaudeAPI.defaultModel, text: $modelDraft)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: modelDraft) { _, value in Prefs.aiModel = value }
                }
            } else {
                SecureField("Ключ Claude API (sk-ant-…)", text: $keyDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("ai-key")
                Button {
                    saveKey()
                } label: {
                    HStack {
                        Text("Проверить и сохранить")
                        Spacer()
                        if isVerifying { ProgressView() }
                    }
                }
                .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isVerifying)
            }
            if let aiMessage {
                Text(aiMessage).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Объяснение с ИИ")
        } footer: {
            Text("Без ключа всё работает как обычно. С ключом Duo один раз отправляет в Claude подпись и обложку нового тренда и сохраняет короткое объяснение. Ключ хранится только на этом iPhone; запросы оплачиваются с вашего аккаунта Anthropic.")
        }
    }

    private func saveKey() {
        let key = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        isVerifying = true
        aiMessage = nil
        Task {
            if let problem = await TrendAnalyzer.verify(key: key, http: model.http) {
                aiMessage = problem
            } else {
                Keychain.saveAPIKey(key)
                hasKey = true
                keyDraft = ""
                aiMessage = String(localized: "Ключ работает.")
            }
            isVerifying = false
        }
    }

    // MARK: About

    private var about: some View {
        Section {
            LabeledContent("Версия", value: "\(BackupService.appVersion) (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))")
        } footer: {
            Text("Duo хранит всё только на этом iPhone: без аккаунта, без сервера и без сбора данных.")
        }
    }
}

struct ShareFile: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// System share sheet for a file (Save to Files, AirDrop, messengers).
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
