import SwiftUI

struct AccountActionsView: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Account")
                .font(.title2.bold())

            HStack(spacing: 14) {
                Button("Switch Profile", systemImage: "person.2", action: session.chooseAnotherProfile)
                    .buttonStyle(.bordered)
                Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive, action: signOut)
                    .buttonStyle(.bordered)
            }
            .controlSize(.large)

            Text("Prototype catalogue · Apple developer example streams")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func signOut() {
        Task {
            await session.signOut()
        }
    }
}
