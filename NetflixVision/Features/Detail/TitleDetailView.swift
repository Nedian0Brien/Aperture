import SwiftUI

struct TitleDetailView: View {
    let title: CatalogTitle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                TitleDetailHeaderView(title: title)
                TitleMetadataView(title: title)
                TitleSynopsisView(title: title)
                TitleActionBar(title: title)
                PlaybackAvailabilityView(title: title)
            }
            .padding(46)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollInputBehavior(.enabled, for: .look)
        .navigationTitle(title.name)
        .toolbarTitleDisplayMode(.inline)
    }

}
