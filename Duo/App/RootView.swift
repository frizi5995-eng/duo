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
        @Bindable var model = model
        TabView(selection: $selection) {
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
        .onChange(of: selection) { _, new in Prefs.lastSection = new }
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
        .alert("Не удалось открыть хранилище", isPresented: .constant(model.storeFailure != nil && !storeAlertDismissed)) {
            Button("Понятно") { storeAlertDismissed = true }
        } message: {
            Text("Данные на диске не тронуты, но в этом запуске не видны. Перезапустите приложение; если не поможет — восстановите резервную копию.")
        }
    }

    @State private var storeAlertDismissed = false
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
