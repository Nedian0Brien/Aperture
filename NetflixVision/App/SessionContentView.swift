import SwiftUI

struct SessionContentView: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        switch session.phase {
        case .launching, .selectingProfile:
            LaunchView()
        case .choosingProfile:
            ProfilePickerView()
        case .ready:
            if let catalog = session.catalog {
                MainTabView(catalog: catalog)
            } else {
                LaunchFailureView(message: String(localized: "The catalogue is unavailable."))
            }
        case .failed(let message):
            LaunchFailureView(message: message)
        }
    }
}
