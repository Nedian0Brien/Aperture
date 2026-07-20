import SwiftUI

struct BrandMarkView: View {
    var compact = false

    var body: some View {
        Text(compact ? "N" : "NETFLIX")
            .font(compact ? .largeTitle.bold() : .title.bold())
            .tracking(compact ? -3 : -1)
            .foregroundStyle(DesignTokens.accent)
            .accessibilityLabel("Netflix")
    }
}
