import SwiftUI

struct BrandMarkView: View {
    var body: some View {
        Text("APERTURE")
            .font(.system(size: 40, weight: .black))
            .fontWidth(.condensed)
            .kerning(0.5)
            .foregroundStyle(DesignTokens.accent)
            .fixedSize()
            .accessibilityLabel("Aperture")
    }
}
