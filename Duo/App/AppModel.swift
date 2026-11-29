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
    /// Set when the on-disk store could not be opened. The app then shows a recovery screen and writes nothing.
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
        #if DEBUG
        // Test-only switch: wipes the library before a UI test. Not compiled into release builds,
        // so nothing in the shipped app can delete user data.
        if flags.resetData {
            try? fm.removeItem(at: dir)
            if let domain = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: domain) }
        }
        #endif
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        LegacyCleanup.run()

        // Copy the database before a new version touches it for the first time.
        let build = StoreGuard.currentBuild
        StoreGuard.snapshotIfBuildChanged(directory: dir, currentBuild: build)

        let schema = Schema(versionedSchema: CurrentSchema.self)
        var failure: String?
        var opened: ModelContainer?
        do {
            let config = ModelConfiguration(schema: schema, url: dir.appendingPathComponent(StoreGuard.storeFileName))
            opened = try ModelContainer(for: schema, migrationPlan: DuoMigrationPlan.self, configurations: [config])
            StoreGuard.markOpened(build: build)
        } catch {
            failure = error.localizedDescription
        }
        if opened == nil {
            // Never delete or overwrite a store that failed to open. The recovery screen is shown instead of the
            // library; this temporary in-memory container only exists so that the app can start.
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
        if flags.seedDemo && failure == nil { DemoSeeder.seed(into: self.library, many: flags.manyItems) }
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

    /// Name shown on the partner's wishlist tab. Kept on the device (and in backups), never in the source code.
    static var partnerName: String {
        get { defaults.string(forKey: "partnerName")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "partnerName") }
    }

    /// Wishlist look: a soft romance theme unless the user picked another one (or the standard look).
    static let wishlistThemeKey = "wishlistTheme"
    static var wishlistTheme: CollectionTheme {
        get { CollectionTheme(rawValue: defaults.string(forKey: wishlistThemeKey) ?? "") ?? .romance }
        set { defaults.set(newValue.rawValue, forKey: wishlistThemeKey) }
    }

    static var lastBackupAt: Date? {
        get { defaults.object(forKey: "lastBackupAt") as? Date }
        set { defaults.set(newValue, forKey: "lastBackupAt") }
    }
}
