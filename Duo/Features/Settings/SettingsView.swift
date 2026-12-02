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

    @State private var partnerName = Prefs.partnerName
    @AppStorage(ThemeIntensity.key) private var intensity = ThemeIntensity.standard
    @State private var showQuickSaveSetup = false

    var body: some View {
        NavigationStack {
            Form {
                names
                appearance
                quickSave
                backup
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

    // MARK: Names

    private var names: some View {
        Section {
            TextField("Её имя", text: $partnerName)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .accessibilityIdentifier("partner-name")
                .onChange(of: partnerName) { _, value in Prefs.partnerName = value }
        } header: {
            Text("Wishlist")
        } footer: {
            Text("Так будет называться первая вкладка в Wishlist и заголовок её списка при отправке.")
        }
    }

    // MARK: Appearance

    private var appearance: some View {
        Section {
            IntensityPreview(intensity: intensity)
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 4, trailing: 16))
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Интенсивность оформления")
                    Spacer()
                    Text("\(intensity) %").monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: Binding(get: { Double(intensity) }, set: { intensity = Int($0.rounded()) }), in: 0...100, step: 5)
                    .accessibilityIdentifier("theme-intensity")
                    .accessibilityValue(Text("\(intensity) %"))
            }
        } header: {
            Text("Оформление")
        } footer: {
            Text("Фон подбирается сам по разделу, вкладке и коллекции. 0 % — обычный Duo без фонов, 65 % — рекомендуемое значение. Текст, фото и кнопки не меняются.")
        }
    }

    // MARK: Quick save

    private var quickSave: some View {
        Section {
            NavigationLink { ShareDiagnosticsView() } label: {
                Label("Диагностика «Поделиться»", systemImage: "stethoscope")
            }
            .accessibilityIdentifier("share-diagnostics")
            Button { showQuickSaveSetup = true } label: {
                Label("Настроить быстрое сохранение", systemImage: "square.and.arrow.down.on.square")
            }
            .accessibilityIdentifier("quick-save-setup")
            .sheet(isPresented: $showQuickSaveSetup) { QuickSaveSetupView() }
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
                partnerName = Prefs.partnerName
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

    // MARK: About

    private var about: some View {
        Section {
            LabeledContent("Версия", value: "\(BackupService.appVersion) (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))")
            if let date = StoreGuard.newestSnapshotDate(in: AppModel.storeDirectory) {
                LabeledContent("Автокопия базы перед обновлением", value: date.formatted(date: .abbreviated, time: .shortened))
                    .accessibilityIdentifier("store-snapshot")
            }
            NavigationLink("Открытый код") { LicensesView() }
        } footer: {
            Text("Duo хранит всё только на этом iPhone: без аккаунта, без сервера и без сбора данных. Перед установкой новой версии база автоматически копируется на телефоне.")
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
