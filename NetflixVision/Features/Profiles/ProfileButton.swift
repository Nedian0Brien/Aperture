import SwiftUI

struct ProfileButton: View {
    let profile: Profile
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 16) {
                ZStack {
                    LinearGradient(
                        colors: [Color(hex: profile.primaryHex), Color(hex: profile.secondaryHex)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    Text(profile.initials)
                        .font(.largeTitle.bold())
                        .foregroundStyle(.white)
                }
                .frame(width: 140, height: 140)
                .clipShape(.rect(cornerRadius: 30))

                Text(profile.name)
                    .font(.headline)
                    .foregroundStyle(.primary)

            }
            .padding(16)
            .frame(minWidth: 172, idealWidth: 188, maxWidth: 210)
        }
        .buttonStyle(.plain)
        .hoverEffect()
        .accessibilityLabel("\(profile.name) profile")
        .accessibilityHint("Opens Netflix using this profile")
    }
}
