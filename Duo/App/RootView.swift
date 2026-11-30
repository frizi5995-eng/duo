import SwiftUI
import SwiftData

/// Three sections, nothing else. The app opens on the section that was used last.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: AppSection = Prefs.lastSection
    @State private var showSettings = false
    /// Item to open after it was saved or found as a duplicate.
    @State private var trendToOpen: String?

    var body: some View {
        if let failure = model.storeFailure {
            StoreRecoveryView(reason: failure)
        } else {
            library
        }
    }

    private var library: some View {
        @Bindable var model = model
        return TabView(selection: $selection) {
            TrendsView(openTrendID: $trendToOpen, showSettings: $showSettings)
                .tabItem { Label(AppSection.trends.title, systemImage: AppSection.trends.symbol) }
                .tag(AppSection.trends)
            WishlistView(showSettings: $showSettings)
                .tabItem { Label(AppSection.wishlist.title, systemImage: AppSection.wishlist.symbol) }
                .tag(AppSection.wishlist)
            IdeasView(showSettings: $showSettings)
                .tabItem { Label(AppSection.ideas.title, systemImage: AppSection.ideas.symbol) }
                .tag(AppSection.ideas)
        }
        .onChange(of: selection) { _, new in
            Prefs.lastSection = new
            if new == .wishlist { PerfProbe.wishlistSelected() }
        }
        .onAppear { PerfProbe.firstFrame() }
        .sheet(isPresented: $model.showQuickAdd) {
            QuickAddSheet(currentSection: selection) { result in
                selection = result.section
                if result.section == .trends && result.isDuplicate { trendToOpen = result.itemID }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .overlay(alignment: .top) {
            if let notice = model.notice { NoticeBanner(text: notice) }
        }
        .animation(.snappy(duration: 0.25), value: model.notice)
    }
}

/// Shown instead of the library when the database cannot be opened. Nothing is deleted; the files can be saved.
struct StoreRecoveryView: View {
    let reason: String
    @State private var files: [URL] = []
    @State private var sharing = false

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 44))
                .foregroundStyle(DS.accent)
            Text("Не удалось открыть данные")
                .font(.title3.weight(.semibold))
            Text("Ваши тренды, желания, идеи, фото и видео не удалены — они остаются на iPhone. Закройте Duo и откройте снова. Если не поможет, сохраните файлы данных и установите предыдущую версию Duo поверх этой.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                files = StoreGuard.storeFiles(in: AppModel.storeDirectory)
                sharing = !files.isEmpty
            } label: {
                Label("Сохранить файлы данных", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            Text(reason)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(28)
        .sheet(isPresented: $sharing) { ActivityView(items: files).ignoresSafeArea() }
        .accessibilityIdentifier("store-recovery")
    }
}

/// Toolbar pieces shared by the three sections: a small settings button on the left, add on the right.
struct SettingsButton: View {
    @Binding var showSettings: Bool
    var body: some View {
        Button { showSettings = true } label: { Image(systemName: "gearshape") }
            .accessibilityLabel(Text("Настройки"))
            .accessibilityIdentifier("settings-button")
    }
}

struct AddButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button {
            model.incomingLink = nil
            model.showQuickAdd = true
        } label: { Image(systemName: "plus") }
            .accessibilityLabel(Text("Добавить"))
            .accessibilityIdentifier("add-button")
    }
}
