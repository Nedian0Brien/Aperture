import Foundation
import Testing
@testable import Aperture

/// Netflix has two profile surfaces and they agree about almost nothing —
/// different hooks, different ids, different ways of drawing the same avatar.
/// These guard the halves against each other.
@Suite("Profiles")
struct NetflixProfilesTests {
    /// The chooser, seen before anyone is watching.
    @Test("the chooser's hooks are all used", arguments: [
        "[data-uia=\"profile-choices-page\"]",
        "a[data-uia^=\"action-select-profile\"]",
        ".profile-name"
    ])
    func chooserHookIsUsed(selector: String) {
        #expect(NetflixProfiles.readSource.contains(selector))
    }

    /// The signed-in menu. Netflix leaves its entries in the DOM whether or
    /// not the menu is showing — measured at three found without touching the
    /// trigger — so nothing here opens anything.
    @Test("the menu's hooks are all used", arguments: [
        "navigation+profile-menu+switch-profile-",
        "navigation+profile-menu+Avatar"
    ])
    func menuHookIsUsed(selector: String) {
        #expect(NetflixProfiles.readSource.contains(selector))
        #expect(NetflixProfiles.switchSource.contains(selector) || selector.contains("Avatar"))
    }

    /// The same avatar is an `<img>` in the menu and a CSS `background-image`
    /// in the chooser, which read as no picture at all until it was measured.
    @Test("both ways Netflix draws an avatar are read")
    func avatarIsReadBothWays() {
        #expect(NetflixProfiles.readSource.contains("querySelector('img')"))
        #expect(NetflixProfiles.readSource.contains("backgroundImage"))
    }

    /// Nothing builds a switch URL. Netflix's own control is pressed, the
    /// same bargain `pressBillboard` makes with the hero.
    @Test("switching presses Netflix's own control")
    func switchingPressesNetflix() {
        #expect(NetflixProfiles.switchSource.contains(".click()"))
        #expect(NetflixProfiles.switchSource.contains("SwitchProfile") == false)
        #expect(NetflixProfiles.switchSource.contains("location") == false)
    }

    /// The chooser's entries repeat `+primary` / `+secondary` and carry no id,
    /// so they are addressed by position; the menu's carry Netflix's own guid.
    /// The prefix is what tells `switchSource` which surface it is pressing.
    @Test("a profile's id says which surface it came from")
    func idNamesItsSurface() throws {
        let roster = try #require(NetflixProfiles.decode(json: Self.menuRead))
        #expect(roster.isChoosing == false)
        #expect(roster.profiles.map(\.id) == [
            "menu:current",
            "menu:JAZ7ISA7IVBKRFFIEFJD4XTFCE",
            "menu:GJE6EMYR7FHSDF7PPZAZST5DTY"
        ])
        #expect(NetflixProfiles.switchSource.contains("id.indexOf('chooser:') === 0"))
        #expect(NetflixProfiles.switchSource.contains("id.indexOf('menu:') === 0"))
    }

    /// Netflix leaves whoever is watching out of its switch list, so the
    /// current profile is added from the avatar — the only place its name
    /// appears. Without that the menu would offer everyone but you.
    @Test("whoever is watching is in the roster and marked")
    func currentProfileIsPresent() throws {
        let roster = try #require(NetflixProfiles.decode(json: Self.menuRead))
        let current = try #require(roster.profiles.first { $0.isCurrent })
        #expect(current.name == "아빵")
        #expect(roster.profiles.filter(\.isCurrent).count == 1)
    }

    /// The current profile is not a profile you can switch to, and pressing it
    /// must not look for a control that was never there.
    @Test("the current profile is not switchable")
    func currentProfileIsNotSwitchable() {
        #expect(NetflixProfiles.switchSource.contains("if (guid === 'current') { return false; }"))
    }

    /// Nobody is current on the chooser — nobody is watching yet.
    @Test("the chooser marks nobody as watching")
    func chooserHasNoCurrent() throws {
        let roster = try #require(NetflixProfiles.decode(json: Self.chooserRead))
        #expect(roster.isChoosing)
        #expect(roster.profiles.contains { $0.isCurrent } == false)
        #expect(roster.profiles.first?.id == "chooser:0")
        #expect(roster.profiles.first?.avatar != nil)
    }

    /// A watch route has neither surface, and that is not an account that lost
    /// its profiles.
    @Test("a page with no profile surface reads empty")
    func pageWithoutProfilesIsEmpty() throws {
        let roster = try #require(
            NetflixProfiles.decode(json: #"{"isChoosing":false,"profiles":[]}"#)
        )
        #expect(roster.isEmpty)
    }

    private static let menuRead = #"""
    {"isChoosing":false,"profiles":[
      {"id":"menu:current","name":"아빵",
       "avatar":"https://occ-0-3683-993.1.nflxso.net/dnm/api/v6/SO2HoVCx.png","isCurrent":true},
      {"id":"menu:JAZ7ISA7IVBKRFFIEFJD4XTFCE","name":"하얀눈사람",
       "avatar":"https://occ-0-3683-993.1.nflxso.net/dnm/api/v6/SO2HoVCx.png","isCurrent":false},
      {"id":"menu:GJE6EMYR7FHSDF7PPZAZST5DTY","name":"봄",
       "avatar":"https://occ-0-3683-993.1.nflxso.net/dnm/api/v6/SO2HoVCx.png","isCurrent":false}
    ]}
    """#

    private static let chooserRead = #"""
    {"isChoosing":true,"profiles":[
      {"id":"chooser:0","name":"아빵",
       "avatar":"https://occ-0-3683-993.1.nflxso.net/dnm/api/v6/SO2HoVCx.png","isCurrent":false},
      {"id":"chooser:1","name":"하얀눈사람",
       "avatar":"https://occ-0-3683-993.1.nflxso.net/dnm/api/v6/SO2HoVCx.png","isCurrent":false}
    ]}
    """#
}
