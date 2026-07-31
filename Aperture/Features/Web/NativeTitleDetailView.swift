import SwiftUI

/// A title's detail, as a real visionOS sheet, laid out the way Netflix lays
/// out its own modal.
///
/// The text and artwork come out of that modal, which is opened in the page
/// and never shown. Reading it rather than revealing it is what keeps the
/// catalogue where the viewer left it — the page sits at its own scroll
/// position, nothing like the native rows', so showing it read as the
/// catalogue flying to the top and back.
///
/// The composition is deliberately Netflix's rather than an invention: a wide
/// story-art hero with the title logo and controls over its lower left, then
/// two columns — facts, ranking blurb and synopsis on the left, cast and
/// genres on the right. Someone who knows Netflix should not have to relearn
/// where anything is.
///
/// Play and My List press the modal's own buttons, so Netflix decides what
/// they mean and the app never builds a playback URL of its own.
struct NativeTitleDetailView: View {
    @Environment(NetflixWebSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    let detail: NetflixCatalogReader.TitleDetail

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                details
            }
        }
        .scrollIndicators(.hidden)
        .frame(minWidth: 780, minHeight: 700)
        // A sheet on visionOS gets no chrome of its own, and the toolbar this
        // used to rely on never appeared — there was no way out but the
        // system's own dismiss gesture.
        .overlay(alignment: .topTrailing) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .frame(width: 44, height: 44)
                    .contentShape(.hoverEffect, .circle)
                    .hoverEffect(.highlight)
            }
            .buttonStyle(.plain)
            .glassBackgroundEffect(in: .circle)
            .padding(22)
            .accessibilityLabel("닫기")
        }
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            AsyncImage(url: detail.storyArt) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
            .frame(height: 420)
            .clipped()
            .overlay {
                LinearGradient(
                    colors: [.clear, .black.opacity(0.3), .black.opacity(0.9)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

            VStack(alignment: .leading, spacing: 18) {
                titleTreatment
                controls
            }
            .padding(34)
        }
        .frame(height: 420)
    }

    /// Netflix renders a title's name as artwork. The plain name is the
    /// fallback, and it is also what accessibility reads either way.
    @ViewBuilder
    private var titleTreatment: some View {
        if let logo = detail.titleLogo {
            AsyncImage(url: logo) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFit()
                } else {
                    Text(detail.name).font(.largeTitle.weight(.bold))
                }
            }
            .frame(maxWidth: 340, maxHeight: 120, alignment: .leading)
            .accessibilityLabel(detail.name)
        } else {
            Text(detail.name)
                .font(.largeTitle.weight(.bold))
        }
    }

    private var controls: some View {
        HStack(spacing: 14) {
            if detail.hasPlay {
                Button {
                    session.playTitleDetail()
                } label: {
                    Label("재생", systemImage: "play.fill")
                        .padding(.horizontal, 16)
                }
                // Prominent with the system's own tint rather than a forced
                // black-on-white: visionOS gives its controls depth and a
                // gaze response that a hand-coloured fill throws away.
                .buttonStyle(.borderedProminent)
                .tint(DesignTokens.accent)
            }

            if detail.hasMyList {
                Button {
                    session.addTitleDetailToMyList()
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("내가 찜한 리스트")
            }
        }
        // Gaze wants a target it can rest on; the system's large controls
        // are already sized for that, and shrinking them undoes it.
        .controlSize(.extraLarge)
        .buttonBorderShape(.capsule)
    }

    private var details: some View {
        HStack(alignment: .top, spacing: 34) {
            VStack(alignment: .leading, spacing: 14) {
                if detail.facts.isEmpty == false {
                    Text(detail.facts)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if detail.supplemental.isEmpty == false {
                    Text(detail.supplemental)
                        .font(.callout.weight(.semibold))
                }

                if detail.synopsis.isEmpty == false {
                    Text(detail.synopsis)
                        .font(.body)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 12) {
                if detail.cast.isEmpty == false {
                    labelled("출연", detail.cast)
                }
                if detail.genres.isEmpty == false {
                    labelled("장르", detail.genres)
                }
            }
            .frame(width: 240, alignment: .leading)
        }
        .padding(34)
    }

    private func labelled(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline)
        }
    }
}
