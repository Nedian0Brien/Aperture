import SwiftUI

struct SearchSuggestionsView: View {
    @Binding var query: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text("Explore")
                    .font(.title.bold())

                ForEach(["Science Fiction", "Documentaries", "Drama", "Family"], id: \.self) { suggestion in
                    Button(suggestion, systemImage: "magnifyingglass") {
                        query = suggestion
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(46)
        }
    }
}
