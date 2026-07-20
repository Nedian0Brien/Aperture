import SwiftUI

struct BrandMarkView: View {
    var body: some View {
        Text("NETFLIX")
            .font(.system(size: 40, weight: .black))
            .fontWidth(.condensed)
            .kerning(0.5)
            .foregroundStyle(DesignTokens.accent)
            .fixedSize()
            .accessibilityLabel("Netflix")
    }
}
