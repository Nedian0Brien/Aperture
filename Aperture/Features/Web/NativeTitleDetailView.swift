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
/// genres on the right — and, for a series, the episode list below them where
/// Netflix puts it. Someone who knows Netflix should not have to relearn where
/// anything is.
///
/// Play and My List press the modal's own buttons, so Netflix decides what
/// they mean and the app never builds a playback URL of its own. Choosing an
/// episode is the one thing the modal has no button for; that goes through the
/// id Netflix hung on the episode itself.
struct NativeTitleDetailView: View {
    @Environment(NetflixWebSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    let detail: NetflixCatalogReader.TitleDetail

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                details
                episodes
                related
                trailers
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

            rating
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

    /// Netflix's own rating, which it puts behind a popover of three: 맘에 안
    /// 들어요, 좋아요, 최고예요. A native menu says the same three things and
    /// presses the same three buttons.
    @ViewBuilder
    private var rating: some View {
        if session.canRateTitle {
            Menu {
                ForEach(Self.ratings, id: \.0) { value, label in
                    Button {
                        session.rateTitle(value)
                    } label: {
                        if session.titleRating == value {
                            Label(label, systemImage: "checkmark")
                        } else {
                            Text(label)
                        }
                    }
                }
            } label: {
                Image(systemName: Self.ratingGlyph(session.titleRating))
            }
            .buttonStyle(.bordered)
            .tint(session.titleRating == .none ? nil : DesignTokens.accent)
            .accessibilityLabel(Self.ratingLabel(session.titleRating))
        }
    }

    /// Netflix's own words, in Netflix's own order.
    private static let ratings: [(NetflixCatalogReader.Rating, String)] = [
        (.down, "맘에 안 들어요"),
        (.up, "좋아요"),
        (.wayUp, "최고예요")
    ]

    private static func ratingGlyph(_ rating: NetflixCatalogReader.Rating) -> String {
        switch rating {
        case .none: return "hand.thumbsup"
        case .down: return "hand.thumbsdown.fill"
        case .up, .wayUp: return "hand.thumbsup.fill"
        }
    }

    private static func ratingLabel(_ rating: NetflixCatalogReader.Rating) -> String {
        let current = ratings.first { $0.0 == rating }?.1
        return current.map { "평가, 현재 \($0)" } ?? "평가"
    }

    /// "함께 시청된 콘텐츠". These carry no name — Netflix draws the row
    /// artwork-led, and there is no `titleCard-title_text` on one at all — so
    /// the artwork carries it here too.
    @ViewBuilder
    private var related: some View {
        if session.titleRelated.isEmpty == false {
            section("함께 시청된 콘텐츠") {
                ForEach(session.titleRelated) { item in
                    Button {
                        session.openRelated(item)
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            still(item.still, width: 262)

                            if item.facts.isEmpty == false {
                                Text(item.facts)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if item.synopsis.isEmpty == false {
                                Text(item.synopsis)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        .frame(width: 262, alignment: .leading)
                        .contentShape(.hoverEffect, .rect(cornerRadius: 14))
                        .hoverEffect { effect, isActive, _ in
                            effect.scaleEffect(isActive ? 1.04 : 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.synopsis.isEmpty ? "관련 콘텐츠" : item.synopsis)
                }
            }
        }
    }

    /// "예고편 및 다른 영상". Unlike the related row these do have names, and
    /// pressing one plays it rather than opening anything.
    @ViewBuilder
    private var trailers: some View {
        if session.titleTrailers.isEmpty == false {
            section("예고편 및 다른 영상") {
                ForEach(session.titleTrailers) { trailer in
                    Button {
                        session.playTrailer(trailer)
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            still(trailer.still, width: 262)
                                .overlay {
                                    Image(systemName: "play.circle.fill")
                                        .font(.system(size: 34))
                                        .foregroundStyle(.white, .black.opacity(0.45))
                                }
                            Text(trailer.name)
                                .font(.callout)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(width: 262, alignment: .leading)
                        .contentShape(.hoverEffect, .rect(cornerRadius: 14))
                        .hoverEffect { effect, isActive, _ in
                            effect.scaleEffect(isActive ? 1.04 : 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(trailer.name)
                }
            }
        }
    }

    private func still(_ url: URL?, width: Double) -> some View {
        AsyncImage(url: url) { phase in
            if case .success(let image) = phase {
                image.resizable().scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: width, height: width * 9 / 16)
        .clipShape(.rect(cornerRadius: 12))
    }

    /// A titled row, laid out the way the catalogue's rows are so the sheet
    /// and the surface behind it read as one product.
    private func section<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.title2.weight(.semibold))
                .padding(.horizontal, 34)

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    content()
                }
                .padding(.horizontal, 34)
                // Room for the hover effects to grow into.
                .padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.bottom, 34)
    }

    /// A series' episodes. Absent for a film, which has no episode selector in
    /// the modal and so nothing to draw here.
    @ViewBuilder
    private var episodes: some View {
        if session.titleEpisodes.isEmpty == false {
            VStack(alignment: .leading, spacing: 0) {
                episodeHeader
                    .padding(.horizontal, 34)
                    .padding(.bottom, 16)

                LazyVStack(spacing: 0) {
                    ForEach(session.titleEpisodes) { episode in
                        EpisodeRowView(episode: episode) {
                            session.playEpisode(episode)
                        }
                        if episode.id != session.titleEpisodes.last?.id {
                            // Inset to the still's leading edge, so the rule
                            // reads as separating rows rather than as a line
                            // drawn across the sheet.
                            Divider()
                                .padding(.leading, 62)
                                .padding(.trailing, 14)
                        }
                    }

                    loadMore
                }
                .padding(.horizontal, 20)
                // A season change swaps the whole list under the viewer.
                // Fading it out says the app is fetching rather than that the
                // rows blinked.
                .opacity(session.isLoadingEpisodes ? 0.35 : 1)
                .animation(.easeInOut(duration: 0.2), value: session.isLoadingEpisodes)
                .overlay {
                    if session.isLoadingEpisodes {
                        ProgressView()
                            .controlSize(.large)
                    }
                }
            }
            .padding(.bottom, 34)
        }
    }

    /// Netflix renders ten episodes and keeps the rest behind its own
    /// expander, exactly as a catalogue row keeps a recycling window — so this
    /// is the row's "더 보기" again, and it is here for the same reason. The
    /// button is drawn while Netflix's own is still there and goes when it
    /// does, so a season never ends without saying whether that was the end.
    @ViewBuilder
    private var loadMore: some View {
        if session.hasMoreEpisodes {
            Button {
                Task { await session.expandEpisodes() }
            } label: {
                HStack(spacing: 10) {
                    if session.isExpandingEpisodes {
                        ProgressView()
                    } else {
                        Image(systemName: "chevron.down")
                    }
                    Text(session.isExpandingEpisodes ? "가져오는 중" : "회차 더 보기")
                }
                .padding(.horizontal, 10)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(session.isExpandingEpisodes)
            .frame(maxWidth: .infinity)
            .padding(.top, 20)
        }
    }

    private var episodeHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("회차")
                    // A spatial window is read from a couple of metres away, so
                    // this matches the catalogue's row titles rather than the
                    // smaller size a phone would use.
                    .font(.title2.weight(.semibold))

                if let seasonProgress {
                    Text(seasonProgress)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 20)

            seasonControl
        }
    }

    /// Where the viewer is in the season, above the list rather than inside
    /// it — the per-row marks answer "have I seen this one", and this answers
    /// "how far in am I", which is the question the rows cannot.
    ///
    /// Counted over the episodes on screen and deliberately given no
    /// denominator: Netflix renders ten and keeps the rest behind its own
    /// expander, so "3/10" would be a lie about a 22-episode season until the
    /// viewer pressed "회차 더 보기".
    private var seasonProgress: String? {
        let seen = session.titleEpisodes.filter { $0.watched == .finished }.count
        let started = session.titleEpisodes.filter { $0.watched == .inProgress }.count
        switch (seen, started) {
        case (0, 0): return nil
        case (0, _): return "\(started)화 시청 중"
        case (_, 0): return "\(seen)화 시청 완료"
        default: return "\(seen)화 시청 완료 · \(started)화 시청 중"
        }
    }

    /// Netflix draws a dropdown only when there is more than one season, and a
    /// plain name when there is not. Following that means the control is a
    /// control exactly when it has something to offer.
    @ViewBuilder
    private var seasonControl: some View {
        if session.titleSeasons.count > 1 {
            Menu {
                ForEach(session.titleSeasons) { season in
                    Button {
                        Task { await session.selectSeason(season.id) }
                    } label: {
                        // The tick is the menu's own selected state; a Label
                        // is how SwiftUI puts one in a menu row.
                        if season.name == session.titleSeasonLabel {
                            Label(seasonTitle(season), systemImage: "checkmark")
                        } else {
                            Text(seasonTitle(season))
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(session.titleSeasonLabel)
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            // Gaze wants a target it can rest on, and the system's own large
            // controls are already sized for it.
            .controlSize(.large)
            .disabled(session.isLoadingEpisodes)
            .accessibilityLabel("시즌 선택, 현재 \(session.titleSeasonLabel)")
        } else if session.titleSeasonLabel.isEmpty == false {
            Text(session.titleSeasonLabel)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func seasonTitle(_ season: NetflixCatalogReader.Season) -> String {
        season.episodeCount.isEmpty ? season.name : "\(season.name) · \(season.episodeCount)"
    }
}

/// One episode, laid out the way Netflix lays its own out: number, still,
/// then name, runtime and synopsis.
///
/// The whole row is the target. Netflix's own row is a `div` with a click
/// handler and a play glyph that only appears on hover; out here the row is a
/// real button, which is what makes it a gaze target with a system highlight
/// rather than a rectangle that happens to respond.
///
/// Four rows have to be told apart at a glance — seen, part-seen, the one
/// Netflix would resume, and one not out yet — and none of them may rest on
/// colour alone. Each is marked three ways: the still's weight, a glyph, and
/// a word. A row read from across the room still says which it is.
private struct EpisodeRowView: View {
    let episode: NetflixCatalogReader.Episode
    let play: () -> Void

    /// 16:9 at the width Netflix uses for the same still, so the list has the
    /// density a viewer already reads it at.
    private let stillWidth: Double = 208

    var body: some View {
        Button(action: play) {
            HStack(alignment: .top, spacing: 18) {
                number
                still
                text
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 14)
            .contentShape(.hoverEffect, .rect(cornerRadius: 18))
            .hoverEffect(.highlight)
            // One group for the row, so looking anywhere along it brings up
            // the play glyph on the still. Without it the glyph would only
            // answer a gaze resting on the glyph itself.
            .hoverEffectGroup()
        }
        .buttonStyle(.plain)
        // Netflix lists an episode before it airs and its own row does
        // nothing. A row that highlights under gaze and then refuses is worse
        // than one that never offered.
        .disabled(episode.isPlayable == false)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isButton)
    }

    /// Seen and unaired both step back, so what is left standing is what
    /// there is still to watch.
    private var isSpent: Bool {
        episode.isPlayable == false || (episode.watched == .finished && episode.isCurrent == false)
    }

    private var number: some View {
        Text(episode.number)
            .font(.title3.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(episode.isCurrent ? DesignTokens.accent : Color.secondary)
            .opacity(isSpent ? 0.5 : 1)
            .frame(width: 30, alignment: .trailing)
            // The still is 117pt tall; this sits with its top line rather
            // than floating at the very top of the row.
            .padding(.top, 2)
    }

    private var still: some View {
        AsyncImage(url: episode.still) { phase in
            if case .success(let image) = phase {
                image.resizable().scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: stillWidth, height: stillWidth * 9 / 16)
        // Dimmed rather than greyed: the still stays a still, it just stops
        // competing with the episodes still ahead of the viewer.
        .opacity(isSpent ? 0.45 : 1)
        .overlay(alignment: .bottom) { resumeBar }
        .clipShape(.rect(cornerRadius: 10))
        .overlay(alignment: .topTrailing) { seenBadge }
        .overlay { playGlyph }
        .contentShape(.hoverEffect, .rect(cornerRadius: 10))
    }

    /// Where Netflix says this viewer got to, drawn where Netflix draws it —
    /// along the bottom of the still, the same bar the catalogue's tiles
    /// carry, so the two surfaces say "part-watched" the same way.
    @ViewBuilder
    private var resumeBar: some View {
        if let progress = episode.progress, progress > 0 {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(.white.opacity(0.3))
                    Rectangle()
                        .fill(DesignTokens.accent)
                        .frame(width: proxy.size.width * progress)
                }
            }
            .frame(height: 4)
        }
    }

    /// The one mark that survives the still being artwork rather than a
    /// surface: a filled glyph with its own dark backing.
    @ViewBuilder
    private var seenBadge: some View {
        if episode.watched == .finished, episode.isCurrent == false {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(.white, .black.opacity(0.55))
                .padding(7)
        }
    }

    /// Netflix reveals a play glyph over the still on hover, and doing the
    /// same under gaze keeps "this one plays" from resting on the system
    /// highlight alone. The episode Netflix would resume keeps its glyph up,
    /// because there the glyph is the answer to which one the sheet's own play
    /// button means.
    @ViewBuilder
    private var playGlyph: some View {
        if episode.isPlayable {
            Image(systemName: "play.circle.fill")
                .font(.system(size: 34))
                .foregroundStyle(.white, .black.opacity(0.45))
                .hoverEffect { effect, isActive, _ in
                    effect.opacity(isActive || episode.isCurrent ? 1 : 0)
                }
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(episode.name)
                    .font(.headline)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(isSpent ? Color.secondary : Color.primary)

                Spacer(minLength: 0)

                if episode.duration.isEmpty == false {
                    Text(episode.duration)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize()
                }
            }

            statusLine

            if episode.synopsis.isEmpty == false {
                Text(episode.synopsis)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The state in a glyph and a word. An episode never started draws none of
    /// this, so the untouched rows — the ones a viewer is looking *for* — stay
    /// as quiet as they were.
    @ViewBuilder
    private var statusLine: some View {
        if episode.isPlayable == false {
            status("clock", "공개 예정", Color.secondary)
        } else if episode.isCurrent {
            status("play.circle.fill", resumeWord, DesignTokens.accent)
        } else if episode.watched == .finished {
            status("checkmark.circle.fill", "시청 완료", Color.secondary)
        } else if let percent {
            status("circle.lefthalf.filled", "\(percent) 시청함", Color.secondary)
        }
    }

    private func status(_ glyph: String, _ label: String, _ tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: glyph)
            Text(label)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(tint)
    }

    private var resumeWord: String {
        percent.map { "이어서 시청 · \($0)" } ?? "이어서 시청"
    }

    /// Rounded, but never to nothing: a minute into an episode is still a
    /// minute in, and "0% 시청함" reads as a bug.
    private var percent: String? {
        guard let progress = episode.progress, progress > 0 else { return nil }
        return "\(max(1, Int((progress * 100).rounded())))%"
    }

    /// Every mark above is a glyph, a colour or a weight. VoiceOver gets the
    /// same four states in words, and gets them first.
    private var accessibilityLabel: String {
        [
            stateWord,
            "\(episode.number)화",
            episode.name,
            episode.duration.isEmpty ? nil : episode.duration,
            episode.synopsis.isEmpty ? nil : episode.synopsis
        ]
        .compactMap { $0 }
        .joined(separator: ", ")
    }

    private var stateWord: String? {
        if episode.isPlayable == false { return "공개 예정" }
        if episode.isCurrent { return resumeWord }
        switch episode.watched {
        case .finished: return "시청 완료"
        case .inProgress: return percent.map { "\($0) 시청함" }
        case .unstarted: return "미시청"
        }
    }
}
