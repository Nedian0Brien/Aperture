import Foundation
import Testing
@testable import Aperture

@Suite("YouTube watch reader")
struct YouTubeWatchReaderTests {
    /// **The rolling-number trap.**
    ///
    /// YouTube animates view and like counts with `yt-animated-rolling-number`,
    /// an odometer holding every digit 0–9 so it can scroll them. Reading
    /// `textContent` on the element that appears to hold the view count returns
    /// `"조회수 12345678901234567890123456789 , …"` — measured, with four of
    /// those elements on one watch page. It does not look like a failure; it
    /// looks like a number, which is why it survived two attempts.
    ///
    /// The real values are elsewhere and this is what stops someone reaching
    /// for the obvious element again.
    @Test("counts are never read from the element that draws them")
    func countsAvoidTheOdometer() {
        let source = YouTubeWatchReader.metadataReaderSource
        // Views come from YouTube's own tooltip, which holds the full string.
        #expect(source.contains("ytd-watch-info-text #tooltip"))
        // Likes come from the button's accessibility label — measured
        // "다른 사용자 503명과 함께 이 동영상에 좋아요 표시".
        #expect(source.contains("aria-label"))
        // The two that look right and are not.
        #expect(source.contains("yt-animated-rolling-number") == false)
        #expect(source.contains("segmented-like-dislike-button-view-model") == false)
    }

    /// YouTube reports the liked state properly, which Netflix never did — its
    /// rating had to be read off an icon name because no button carried a
    /// pressed state.
    @Test("the liked state comes from aria-pressed")
    func likedStateIsPressed() {
        #expect(YouTubeWatchReader.metadataReaderSource.contains("aria-pressed"))
    }

    /// The hooks the watch surface is built on, all measured on a live page.
    @Test("the watch reader uses every measured hook", arguments: [
        "h1.ytd-watch-metadata yt-formatted-string",
        "ytd-channel-name#channel-name a",
        "#owner-sub-count",
        "ytd-text-inline-expander #snippet",
        "ytd-macro-markers-list-item-renderer"
    ])
    func watchReaderUsesHook(selector: String) {
        #expect(YouTubeWatchReader.source.contains(selector))
    }

    /// **The badge trap.** `#pinned-comment-badge` and `#creator-heart` are
    /// present on every single thread — measured 40 of 40 — as empty,
    /// unrendered containers. Testing for the element reports every comment as
    /// pinned and hearted, which is what the first read did.
    @Test("a badge has to be laid out and have text to count")
    func badgesAreCheckedProperly() {
        let source = YouTubeWatchReader.commentReaderSource
        #expect(source.contains("function apBadgeShown"))
        #expect(source.contains("offsetParent !== null"))
        #expect(source.contains("textContent || '').trim().length > 0"))
        // The check that produced 40 of 40.
        #expect(source.contains("isPinned: !!view.querySelector") == false)
    }

    /// The comment hooks, measured on 40 threads: author, handle, body and time
    /// on 40 of 40; avatars on 37 (lazy, like every image here); like counts on
    /// 27, because a comment with no likes has no count rather than a zero.
    @Test("the comment reader uses every measured hook", arguments: [
        "ytd-comment-thread-renderer",
        "ytd-comment-view-model",
        "#author-text",
        "#content-text",
        "#published-time-text",
        "#vote-count-middle",
        "#author-thumbnail img",
        "#more-replies"
    ])
    func commentReaderUsesHook(selector: String) {
        #expect(YouTubeWatchReader.commentReaderSource.contains(selector))
    }

    /// Read off a live page, trimmed to two threads.
    @Test("a measured comment read decodes")
    func commentsDecode() throws {
        let detail = try #require(YouTubeWatchReader.decode(json: Self.measuredWatch))

        #expect(detail.commentHeader == "댓글 124개")
        #expect(detail.comments.count == 2)

        let first = try #require(detail.comments.first)
        #expect(first.author == "@kweassa6204")
        #expect(first.authorHref == "/@kweassa6204")
        #expect(first.likes == "43")
        #expect(first.replyLabel == "답글 1개")
        #expect(first.isPinned)

        // No likes and no replies is what most comments look like, and both
        // have to survive as empty rather than as a zero or a missing thread.
        let second = try #require(detail.comments.last)
        #expect(second.likes.isEmpty)
        #expect(second.replyLabel.isEmpty)
        #expect(second.isPinned == false)
    }

    @Test("the video's own facts decode")
    func detailDecodes() throws {
        let detail = try #require(YouTubeWatchReader.decode(json: Self.measuredWatch))
        #expect(detail.videoID == "kPsMpODW_00")
        #expect(detail.channel == "모험러의 어드벤처")
        #expect(detail.channelHref == "/@kradventurer")
        #expect(detail.subscribers == "구독자 8.66만명")
        // Split out of the tooltip, with YouTube's hashtags dropped.
        #expect(detail.views == "조회수 7,966회")
        #expect(detail.published == "2026. 8. 2.")
        #expect(detail.isSubscribed == false)
    }

    /// Chapters are an engagement panel YouTube does not always mount — 9 items
    /// on one video, 0 on another that simply has none. An absent list is an
    /// answer rather than a failed read.
    @Test("a video with no chapters decodes to none")
    func noChaptersIsFine() throws {
        let detail = try #require(YouTubeWatchReader.decode(json: Self.measuredWatch))
        #expect(detail.chapters.isEmpty)
    }

    @Test("chapter timestamps decode to seconds")
    func chaptersDecode() throws {
        let json = #"""
        {"ok":true,"videoID":"jNQXAC9IVRw","title":"x","chapters":[
          {"id":"chapter-0","title":"인트로","timestamp":"0:00","startSeconds":0,"still":null},
          {"id":"chapter-1","title":"본론","timestamp":"1:30","startSeconds":90,"still":null},
          {"id":"chapter-2","title":"마무리","timestamp":"1:02:05","startSeconds":3725,"still":null}
        ]}
        """#
        let detail = try #require(YouTubeWatchReader.decode(json: json))
        #expect(detail.chapters.count == 3)
        #expect(detail.chapters[1].startSeconds == 90)
        #expect(detail.chapters[2].startSeconds == 3725)
    }

    /// The related list is the same lockup markup as the feed — measured 40 in
    /// `#secondary` and zero `ytd-compact-video-renderer`, which is what the
    /// older markup would have been — so it reuses the feed's own reader rather
    /// than a second copy that could go stale on its own.
    @Test("related tiles are read with the feed's reader")
    func relatedUsesTheFeedReader() {
        #expect(YouTubeWatchReader.source.contains("apReadLockup(lockups[i])"))
        // Written as the query rather than as the class name, because the
        // reader's own comment names the class in order to warn about exactly
        // this — the same shape `NetflixCatalogReaderTests` uses for
        // `.progress-completed`.
        #expect(
            YouTubeWatchReader.source
                .contains("querySelectorAll('ytd-compact-video-renderer')") == false,
            "the related list is being read with the retired markup"
        )
    }

    /// **The related list has two homes, and which one it uses is the page's
    /// width.**
    ///
    /// It reads `#secondary` only while YouTube has room for two columns. The
    /// app's picture is one panel of several rather than the whole window, so
    /// the page inside it is narrower than that: measured at 900px,
    /// `ytd-watch-flexy` takes an `is-single-column` attribute and the list
    /// moves to `#related` under `#below` — 0 lockups in `#secondary`, 20 in
    /// `#related`. Anchored on `#secondary` alone, the device reported "0
    /// related" on every video it opened.
    ///
    /// The renderer is in both layouts, so that is what the read asks for.
    @Test("the related read survives YouTube's single-column layout")
    func relatedIsAnchoredOnTheRendererNotTheColumn() {
        let source = YouTubeWatchReader.source
        #expect(source.contains("ytd-watch-next-secondary-results-renderer"))
        // Not the two-column home on its own, which is the regression.
        let firstChoice = source.components(separatedBy: "var related =").last ?? ""
        let anchor = firstChoice.components(separatedBy: ";").first ?? ""
        #expect(
            anchor.contains("ytd-watch-next-secondary-results-renderer"),
            "the first thing asked for must be the renderer, not a column"
        )
        // And it must not fall back to the whole document: a page-wide sweep
        // picks up the end-screen's own suggestions as though YouTube had
        // listed them beside the video.
        #expect(anchor.contains("|| document;") == false)
    }

    /// **Scrolling the thread into view before pressing is what makes replies
    /// arrive at all**, and pressing the inner `button` rather than the
    /// `ytd-button-renderer` wrapper is the other half.
    ///
    /// Four earlier attempts pressed the button where it sat and watched
    /// `ytd-continuation-item-renderer` and `yt-ghost-comments` stay put for
    /// eight seconds — the conclusion drawn was that YouTube would not serve
    /// replies to a scripted press, and it was wrong. With the scroll and the
    /// inner button, eight threads across two videos all loaded in 400–800ms,
    /// including the one that had failed.
    @Test("expanding replies scrolls first and presses the inner button")
    func replyExpansionScrollsAndPressesInner() {
        let source = YouTubeWatchReader.expandRepliesSource(threadIndex: 3)
        #expect(source.contains("scrollIntoView({ block: 'center' })"))
        #expect(source.contains("wrapper.querySelector('button')"))
        // The wrapper press that does nothing but leave the thread half-open.
        #expect(source.contains("wrapper.click()") == false)
        #expect(source.contains("threads[3]"))
    }

    /// A parent and a reply are the same `ytd-comment-view-model` — measured 10
    /// of 10 replies reading off the same hooks — so one function reads both
    /// rather than two that can drift apart.
    @Test("a reply is read with the same code as a comment")
    func repliesShareTheCommentReader() {
        let source = YouTubeWatchReader.commentReaderSource
        #expect(source.contains("function apReadCommentNode"))
        #expect(source.contains("apReadCommentNode(view, 'comment-' + i)"))
        // An expanded thread holds both, and an unscoped query would take
        // whichever the DOM put first.
        #expect(source.contains("ytd-comment-view-model#comment"))
    }

    /// YouTube pages replies as well as comments — measured 10 handed over
    /// against a claimed 961, and 7 against 19.
    @Test("a partly-served thread says so")
    func partialRepliesAreReported() throws {
        let json = #"""
        {"ok":true,"hasMore":true,"claimed":961,"replies":[
          {"id":"reply-0-0","author":"@rk.f1le","authorHref":"/@rk.f1le","avatar":null,
           "text":"Happy birthday","published":"1년 전","likes":"106",
           "isPinned":false,"isHearted":false,"replyLabel":""}
        ]}
        """#
        let read = try #require(YouTubeWatchReader.decodeReplies(json: json))
        #expect(read.replies.count == 1)
        #expect(read.hasMore)
        #expect(read.replies.first?.likes == "106")
        // A reply has no replies of its own to advertise.
        #expect(read.replies.first?.replyLabel.isEmpty == true)
    }

    /// **`ytd-continuation-item-renderer` is a false positive and must not be
    /// what decides this.** Measured on a thread claiming one reply that handed
    /// over its one: the continuation renderer was still under the thread. Used
    /// as the signal it would mark every complete thread as truncated.
    @Test("more-replies is decided by the counts, not by the continuation")
    func hasMoreComesFromTheCounts() {
        let source = YouTubeWatchReader.expandRepliesSource(threadIndex: 0)
        #expect(source.contains("hasMore: claimed > 0 && out.length < claimed"))
        #expect(
            source.contains("hasMore: !!thread.querySelector('ytd-continuation-item-renderer')")
                == false,
            "the continuation renderer is back as the more-replies signal"
        )
    }

    /// A thread served whole says so, which is what stops the sheet captioning
    /// a complete thread as truncated.
    @Test("a fully-served thread reports no more")
    func completeThreadReportsNoMore() throws {
        let json = #"""
        {"ok":true,"hasMore":false,"claimed":1,"replies":[
          {"id":"reply-0-0","author":"@pieman8828","authorHref":"/@pieman8828","avatar":null,
           "text":"그저 탐욕의 귀 큰놈","published":"3시간 전","likes":"3",
           "isPinned":false,"isHearted":false,"replyLabel":""}
        ]}
        """#
        let read = try #require(YouTubeWatchReader.decodeReplies(json: json))
        #expect(read.replies.count == 1)
        #expect(read.hasMore == false)
    }

    /// A thread YouTube will not serve must stop asking rather than spin.
    @Test("a refused expansion decodes to nothing", arguments: [
        #"{"ok":false,"reason":"nothing to expand"}"#,
        "not json"
    ])
    func refusedExpansionIsNil(json: String) {
        #expect(YouTubeWatchReader.decodeReplies(json: json) == nil)
    }

    /// A failed read must decode to nothing rather than to an empty page, or a
    /// video whose read missed would present as a video with no title, no
    /// channel and no comments.
    @Test("a refused read decodes to nothing", arguments: [
        #"{"ok":false,"reason":"boom"}"#,
        "not json at all"
    ])
    func refusedReadIsNil(json: String) {
        #expect(YouTubeWatchReader.decode(json: json) == nil)
    }

    /// YouTube pages comments on scroll and never says how many are left, so
    /// whether a press was worth anything is its answer rather than a count the
    /// app keeps — the same bargain Netflix's episode expander made.
    @Test("loading more reports whether it grew")
    func moreCommentsReportsGrowth() throws {
        let json = #"""
        {"ok":true,"commentHeader":"댓글 124개","grew":false,"comments":[]}
        """#
        let more = try #require(YouTubeWatchReader.decodeMoreComments(json: json))
        #expect(more.grew == false)
        #expect(more.header == "댓글 124개")
    }

    /// Comments are behind a page sweep, and the first read skips it — the
    /// viewer is looking at the picture, not at a thread.
    @Test("the first read does not pay for comments")
    func firstReadSkipsComments() {
        #expect(YouTubeWatchReader.source.contains("if (withComments)"))
        #expect(YouTubeWatchReader.source.contains("apSweepForComments"))
    }

    /// One video's watch page, as the shipped reader returned it, trimmed to
    /// two comments. A real viewer's page, so the counts are theirs.
    private static let measuredWatch = #"""
    {
      "ok": true,
      "videoID": "kPsMpODW_00",
      "title": "유비소프트 추락, GTA 대항마 붕괴… 살아남은 붉은사막 외 | 게임 헤드라인",
      "channel": "모험러의 어드벤처",
      "channelHref": "/@kradventurer",
      "channelAvatar": "https://yt3.ggpht.com/x=s88",
      "subscribers": "구독자 8.66만명",
      "views": "조회수 7,966회",
      "published": "2026. 8. 2.",
      "description": "2차 인용 시 제 채널이나 영상도 출처 표기 부탁합니다.",
      "likes": "다른 사용자 503명과 함께 이 동영상에 좋아요 표시",
      "isLiked": false,
      "isSubscribed": false,
      "chapters": [],
      "related": [],
      "commentHeader": "댓글 124개",
      "commentsLoaded": true,
      "comments": [
        {
          "id": "comment-0",
          "author": "@kweassa6204",
          "authorHref": "/@kweassa6204",
          "avatar": "https://yt3.ggpht.com/y=s48",
          "text": "UBI: \"게이머는 게임을 소유하지 않는 것에 익숙해져야...\"",
          "published": "1시간 전",
          "likes": "43",
          "isPinned": true,
          "isHearted": true,
          "replyLabel": "답글 1개"
        },
        {
          "id": "comment-1",
          "author": "@hammkers7",
          "authorHref": "/@hammkers7",
          "avatar": null,
          "text": "그러면 유비 소프트 게임 정식 구매자는 서비스 종료되면 플레이 불가능한데",
          "published": "2시간 전",
          "likes": "",
          "isPinned": false,
          "isHearted": false,
          "replyLabel": ""
        }
      ]
    }
    """#
}
