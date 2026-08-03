import SwiftUI

/// "Who is watching", drawn natively.
///
/// Netflix's own chooser is a web page at `/browse` — the same path as the
/// catalogue, which is how it used to end up behind a loading spinner for
/// twenty-five seconds. It is also the first thing anyone sees on a shared
/// headset, and the last place the app should hand back to the website.
///
/// Pressing one presses Netflix's own link. Nothing here knows what a profile
/// is beyond its name and its picture.
struct NativeProfileChooserView: View {
    @Environment(NetflixWebSession.self) private var session

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.regularMaterial)
                .ignoresSafeArea()

            VStack(spacing: 44) {
                Text("시청할 프로필을 선택하세요")
                    .font(.largeTitle.weight(.semibold))

                if session.profiles.isEmpty {
                    ProgressView()
                        .controlSize(.large)
                } else {
                    HStack(alignment: .top, spacing: 34) {
                        ForEach(session.profiles) { profile in
                            ProfileButton(profile: profile, size: 148) {
                                Task { await session.switchProfile(profile) }
                            }
                        }
                    }
                }
            }
            .padding(48)
            // A press hands off to Netflix, which rebuilds the page. Dimming
            // says the choice was taken rather than missed.
            .opacity(session.isSwitchingProfile ? 0.4 : 1)
            .animation(.easeInOut(duration: 0.2), value: session.isSwitchingProfile)
            .allowsHitTesting(session.isSwitchingProfile == false)
        }
    }
}

/// One profile: Netflix's own avatar over its name.
///
/// Square artwork with a rounded corner rather than a circle — Netflix's
/// avatars are drawn to the edges of a square and a circular mask cuts the
/// character's head off.
struct ProfileButton: View {
    let profile: NetflixProfiles.Profile
    var size: Double = 96
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 14) {
                AsyncImage(url: profile.avatar) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        Rectangle().fill(.quaternary)
                    }
                }
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: size * 0.12))

                Text(profile.name)
                    .font(.title3)
                    .foregroundStyle(profile.isCurrent ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(width: size + 40)
            .contentShape(.hoverEffect, .rect(cornerRadius: 18))
            .hoverEffect { effect, isActive, _ in
                effect.scaleEffect(isActive ? 1.06 : 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(profile.isCurrent ? "\(profile.name), 시청 중" : profile.name)
        .accessibilityAddTraits(.isButton)
    }
}
