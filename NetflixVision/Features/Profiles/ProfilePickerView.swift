import SwiftUI

struct ProfilePickerView: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        ScrollView {
            VStack(spacing: 52) {
                BrandMarkView()

                VStack(spacing: 14) {
                    Text("Who’s watching?")
                        .font(.largeTitle.bold())
                    Text("Choose a profile to continue")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 28) {
                        profileButtons
                    }

                    VStack(spacing: 24) {
                        profileButtons
                    }
                }
            }
            .padding(60)
            .frame(maxWidth: .infinity, minHeight: 620)
        }
        .scrollInputBehavior(.enabled, for: .look)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var profileButtons: some View {
        ForEach(Profile.samples) { profile in
            ProfileButton(profile: profile) {
                select(profile)
            }
        }
    }

    private func select(_ profile: Profile) {
        Task {
            await session.selectProfile(profile)
        }
    }
}
