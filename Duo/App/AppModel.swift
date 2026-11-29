import SwiftUI
import SwiftData
import DuoCore

/// Switches used only by automated tests (passed as launch arguments). They never appear in the UI.
struct LaunchFlags {
    let resetData: Bool
    let offline: Bool
    let seedDemo: Bool
    let uiTest: Bool
    let manyItems: Bool
    let forcedScheme: ColorScheme?

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        resetData = arguments.contains("-duoResetData")
        offline = arguments.contains("-duoOffline")
        seedDemo = arguments.contains("-duoSeedDemo")
        uiTest = arguments.contains("-duoUITest")
        manyItems = arguments.contains("-duoManyItems")
        forcedScheme = arguments.contains("-duoDark") ? .dark : (arguments.contains("-duoLight") ? .light : nil)
    }
}

enum AppSection: String, CaseIterable, Identifiable {
    case trends, wishlist, ideas
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .trends: return "Тренды"
        case .wishlist: return "Wishlist"
        case .ideas: return "Идеи"
        }
    }

    var symbol: String {
        switch self {
        case .trends: return "play.square.stack"
        case .wishlist: return "gift"
        case .ideas: return "lightbulb"
        }
    }

    init(_ suggested: SuggestedSection) {
        switch suggested {
        case .trends: self = .trends
        case .wishlist: self = .wishlist
        case .ideas: self = .ideas
        }
    }
}

/// App-wide state: the store, services, and the few things several screens need to know about.
@MainActor
@Observable
final class AppModel {
    /// One instance for the app and for the Shortcuts action, so both write to the same store.
    static let shared = AppModel()

    let flags: LaunchFlags
    let container: ModelContainer
    let media: MediaStore
    let http: URLSessionHTTP
    let library: Library
    /// Set when the on-disk store could not be opened and the app runs on a temporary one.
    let storeFailure: String?

    /// A link handed to the app from outside (duo://add?url=…); the quick-add sheet picks it up.
    var incomingLink: String?
    var showQuickAdd = false
    /// Short confirmation shown at the top for a moment ("Уже сохранено").
    var notice: String?

    var context: ModelContext { container.mainContext }

    static var storeDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Duo", isDirectory: true)
    }

    private init() {
        let flags = LaunchFlags()
        self.flags = flags
        let fm = FileManager.default
        let dir = Self.storeDirectory
        if flags.resetData {
            try? fm.removeItem(at: dir)
            if let domain = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: domain) }
        }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let schema = Schema(versionedSchema: DuoSchemaV1.self)
        var failure: String?
        var opened: ModelContainer?
        do {
            let config = ModelConfiguration(schema: schema, url: dir.appendingPathComponent("duo.store"))
            opened = try ModelContainer(for: schema, migrationPlan: DuoMigrationPlan.self, configurations: [config])
        } catch {
            failure = error.localizedDescription
        }
        if opened == nil {
            // Never overwrite a store that failed to open: keep it on disk and run on a temporary one.
            let memory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            opened = try? ModelContainer(for: schema, migrationPlan: DuoMigrationPlan.self, configurations: [memory])
        }
        guard let container = opened else { fatalError("SwiftData could not create even an in-memory store: \(failure ?? "")") }
        self.container = container
        self.storeFailure = failure
        self.media = MediaStore.shared
        self.http = URLSessionHTTP(forcedOffline: flags.offline)
        self.library = Library(container: container, media: MediaStore.shared, http: self.http)
        self.library.onNotice = { [weak self] text in self?.show(notice: text) }
        #if DEBUG
        if flags.seedDemo { DemoSeeder.seed(into: self.library, many: flags.manyItems) }
        #endif
    }

    func show(notice text: String) {
        notice = text
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.6))
            if self?.notice == text { self?.notice = nil }
        }
    }

    /// duo://add?url=<link>  — the bulletproof way for a Shortcut to hand a link to Duo.
    func handle(url: URL) {
        guard url.scheme?.lowercased() == "duo" else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let link = items.first(where: { $0.name == "url" || $0.name == "text" })?.value ?? ""
        incomingLink = link
        showQuickAdd = true
    }
}

/// Persisted small preferences.
enum Prefs {
    private static let defaults = UserDefaults.standard

    static var lastSection: AppSection {
        get { AppSection(rawValue: defaults.string(forKey: "lastSection") ?? "") ?? .trends }
        set { defaults.set(newValue.rawValue, forKey: "lastSection") }
    }

    static var lastWishOwner: WishOwner {
        get { WishOwner(rawValue: defaults.string(forKey: "lastWishOwner") ?? "") ?? .partner }
        set { defaults.set(newValue.rawValue, forKey: "lastWishOwner") }
    }

    static var aiModel: String {
        get {
            let stored = defaults.string(forKey: "aiModel")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return stored.isEmpty ? ClaudeAPI.defaultModel : stored
        }
        set { defaults.set(newValue, forKey: "aiModel") }
    }

    /// Analyse new trends automatically once a key is configured.
    static var aiAutomatic: Bool {
        get { defaults.object(forKey: "aiAutomatic") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "aiAutomatic") }
    }

    static var lastBackupAt: Date? {
        get { defaults.object(forKey: "lastBackupAt") as? Date }
        set { defaults.set(newValue, forKey: "lastBackupAt") }
    }
}
