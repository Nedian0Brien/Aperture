import SwiftUI

struct MyNetflixView: View {
    @Environment(AppSession.self) private var session
    let catalog: Catalog

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 42) {
                MyProfileHeaderView()

                if continueWatching.isEmpty == false {
                    ContentRowView(
                        section: CatalogSection(
                            id: "continue-watching",
                            title: "Continue Watching",
                            titles: continueWatching
                        )
                    )
                }

                if myList.isEmpty {
                    ContentUnavailableView(
                        "Your list is empty",
                        systemImage: "plus.circle",
                        description: Text("Add titles to keep them close at hand.")
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                } else {
                    ContentRowView(
                        section: CatalogSection(
                            id: "my-list",
                            title: "My List",
                            titles: myList
                        )
                    )
                }

                AccountActionsView()
            }
            .padding(46)
        }
        .scrollInputBehavior(.enabled, for: .look)
        .navigationTitle("My Netflix")
    }

    private var myList: [CatalogTitle] {
        catalog.allTitles.filter { session.library.myListIDs.contains($0.id) }
    }

    private var continueWatching: [CatalogTitle] {
        catalog.allTitles
            .filter { title in
                guard let progress = session.library.progress(for: title) else { return false }
                return progress.position > 5 && progress.isCompleted == false
            }
            .sorted { first, second in
                let firstDate = session.library.progress(for: first)?.updatedAt ?? 0
                let secondDate = session.library.progress(for: second)?.updatedAt ?? 0
                return firstDate > secondDate
            }
    }

}
