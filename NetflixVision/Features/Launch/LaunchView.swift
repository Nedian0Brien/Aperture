import SwiftUI

struct LaunchView: View {
    var body: some View {
        VStack(spacing: 24) {
            BrandMarkView(compact: true)
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("Loading Netflix")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
