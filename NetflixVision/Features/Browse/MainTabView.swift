import SwiftUI

struct MainTabView: View {
    @Environment(AppSession.self) private var session
    @SceneStorage("navigation.selectedTab") private var selectedTab = AppTab.home
    @SceneStorage("navigation.homeTitleID") private var homeTitleID: String?
    @SceneStorage("navigation.searchTitleID") private var searchTitleID: String?
    @SceneStorage("navigation.newAndHotTitleID") private var newAndHotTitleID: String?
    @SceneStorage("navigation.myNetflixTitleID") private var myNetflixTitleID: String?
    @State private var homePath = [CatalogTitle]()
    @State private var searchPath = [CatalogTitle]()
    @State private var newAndHotPath = [CatalogTitle]()
    @State private var myNetflixPath = [CatalogTitle]()
    @State private var didRestoreNavigation = false
    let catalog: Catalog

    var body: some View {
        TabView(selection: $selectedTab) {
            homeTab
            searchTab
            newAndHotTab
            myNetflixTab
        }
        .tabViewStyle(.sidebarAdaptable)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                BrandMarkView(compact: true)
            }
        }
        .task {
            restoreNavigationIfNeeded()
            openDeepLinkedTitleIfNeeded()
        }
        .onChange(of: session.deepLinkedTitle) { _, title in
            guard let title else { return }
            open(title)
        }
        .onChange(of: homePath) { _, path in
            homeTitleID = path.last?.id
        }
        .onChange(of: searchPath) { _, path in
            searchTitleID = path.last?.id
        }
        .onChange(of: newAndHotPath) { _, path in
            newAndHotTitleID = path.last?.id
        }
        .onChange(of: myNetflixPath) { _, path in
            myNetflixTitleID = path.last?.id
        }
    }

    private var homeTab: some TabContent<AppTab> {
        Tab("Home", systemImage: "house", value: AppTab.home) {
            NavigationStack(path: $homePath) {
                HomeView(catalog: catalog)
                    .navigationDestination(for: CatalogTitle.self, destination: TitleDetailView.init)
            }
        }
    }

    private var searchTab: some TabContent<AppTab> {
        Tab("Search", systemImage: "magnifyingglass", value: AppTab.search) {
            NavigationStack(path: $searchPath) {
                SearchView(catalog: catalog)
                    .navigationDestination(for: CatalogTitle.self, destination: TitleDetailView.init)
            }
        }
    }

    private var newAndHotTab: some TabContent<AppTab> {
        Tab("New & Hot", systemImage: "play.rectangle.on.rectangle", value: AppTab.newAndHot) {
            NavigationStack(path: $newAndHotPath) {
                NewAndHotView(catalog: catalog)
                    .navigationDestination(for: CatalogTitle.self, destination: TitleDetailView.init)
            }
        }
    }

    private var myNetflixTab: some TabContent<AppTab> {
        Tab("My Netflix", systemImage: "person.crop.circle", value: AppTab.myNetflix) {
            NavigationStack(path: $myNetflixPath) {
                MyNetflixView(catalog: catalog)
                    .navigationDestination(for: CatalogTitle.self, destination: TitleDetailView.init)
            }
        }
    }

    private func restoreNavigationIfNeeded() {
        guard didRestoreNavigation == false else { return }
        didRestoreNavigation = true
        homePath = restoredPath(for: homeTitleID)
        searchPath = restoredPath(for: searchTitleID)
        newAndHotPath = restoredPath(for: newAndHotTitleID)
        myNetflixPath = restoredPath(for: myNetflixTitleID)
    }

    private func restoredPath(for titleID: String?) -> [CatalogTitle] {
        guard let titleID, let title = catalog.title(id: titleID) else { return [] }
        return [title]
    }

    private func openDeepLinkedTitleIfNeeded() {
        guard let title = session.deepLinkedTitle else { return }
        open(title)
    }

    private func open(_ title: CatalogTitle) {
        selectedTab = .home
        homePath = [title]
        session.deepLinkedTitle = nil
    }
}
