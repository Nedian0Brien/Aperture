import SwiftUI

struct MyProfileHeaderView: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        HStack(spacing: 20) {
            if let profile = session.activeProfile {
                ZStack {
                    LinearGradient(
                        colors: [Color(hex: profile.primaryHex), Color(hex: profile.secondaryHex)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Text(profile.initials)
                        .font(.title.bold())
                        .foregroundStyle(.white)
                }
                .frame(width: 84, height: 84)
                .clipShape(.rect(cornerRadius: 20))

                VStack(alignment: .leading, spacing: 6) {
                    Text(profile.name)
                        .font(.title.bold())
                    Text("Your viewing, saved across sessions")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
