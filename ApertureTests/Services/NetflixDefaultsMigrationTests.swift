import Foundation
import Testing
@testable import Aperture

/// Netflix's preferences were stored under an unnamespaced `web.*` prefix from
/// when the app wrapped one service. Namespacing them to `netflix.*` is a
/// rename of a *persisted* key, which is the one kind of tidying that can
/// silently undo a viewer's choices. See `FRAGMENTATION.md`.
///
/// Written against `namespacedMigration(from:)` rather than a `UserDefaults`
/// suite, and that is not a shortcut. The test host here **is** the app, so the
/// real session has already written `netflix.*` into the app's own domain
/// before any test runs — and a scratch suite still searches that domain, so it
/// answers every "is this key unset?" with the host app's value rather than the
/// store under test. A first version of this file did exactly that and failed
/// for that reason.
struct NetflixDefaultsMigrationTests {
    private typealias Plan = (writes: [String: Any], removals: [String])

    private func plan(_ stored: [String: Any]) -> Plan {
        NetflixWebSession.namespacedMigration(from: stored)
    }

    /// The point of the whole exercise: a preference set under the old name is
    /// still in force under the new one.
    @Test
    func carriesAStoredPreferenceAcross() throws {
        let result = plan(["web.pageTreatments": false, "web.dimSurroundings": false])

        #expect(try #require(result.writes[NetflixPageTreatments.defaultsKey] as? Bool) == false)
        #expect(try #require(result.writes["netflix.dimSurroundings"] as? Bool) == false)
    }

    /// **The case that matters most.** Row scrolling is off because leaving it
    /// on can open the wrong title, and its companion marker records that it has
    /// already been switched off once. Dropping the marker would re-run that
    /// retirement over a viewer who had deliberately turned it back on.
    @Test
    func carriesTheRowScrollingRetirementAndItsMarker() throws {
        let result = plan(["web.rowScrolling": true, "web.rowScrolling.retired": true])

        #expect(try #require(result.writes[NetflixRowScrolling.defaultsKey] as? Bool))
        #expect(try #require(result.writes["netflix.rowScrolling.retired"] as? Bool))
    }

    /// An absent old key must produce no write. A `false` written here would
    /// turn a registered default of `true` into a stored `false` on first
    /// launch, switching page treatments and the native rows off for everyone
    /// who had never touched either.
    @Test
    func aFreshInstallIsLeftAlone() {
        let result = plan([:])

        #expect(result.writes.isEmpty)
        #expect(result.removals.isEmpty)
    }

    /// Only the keys that were there. A half-migrated store carries what it has
    /// and invents nothing for the rest.
    @Test
    func carriesOnlyWhatWasStored() {
        let result = plan(["web.nativeRows": false])

        #expect(result.writes.count == 1)
        #expect(result.writes[NetflixCatalogReader.defaultsKey] as? Bool == false)
        #expect(result.removals == ["web.nativeRows"])
    }

    /// Every carried key is dropped in the same pass, which is what makes the
    /// second launch a no-op — there is no marker to keep, and no way for this
    /// to fire again over a preference the viewer has since changed.
    @Test
    func everythingCarriedIsAlsoDropped() {
        let stored = NetflixWebSession.renamedKeys.keys.reduce(into: [String: Any]()) {
            $0[$1] = true
        }
        let result = plan(stored)

        #expect(result.writes.count == NetflixWebSession.renamedKeys.count)
        #expect(Set(result.removals) == Set(NetflixWebSession.renamedKeys.keys))
    }

    /// Values are carried as they are. A `false` that arrives as a `true` would
    /// be the same regression as losing the key.
    @Test(arguments: [true, false])
    func theStoredValueIsWhatArrives(_ value: Bool) throws {
        let result = plan(["web.pageTreatments": value])

        #expect(try #require(result.writes[NetflixPageTreatments.defaultsKey] as? Bool) == value)
    }

    /// Every new key is under this service's own prefix and no old one is,
    /// which is the whole reason for the rename.
    @Test
    func everyNewKeyIsNamespaced() {
        for (old, new) in NetflixWebSession.renamedKeys {
            #expect(old.hasPrefix("web."))
            #expect(new.hasPrefix("netflix."))
        }
    }

    /// The table has to cover every key the session actually reads; one left
    /// behind is a preference silently reset.
    @Test
    func coversEveryKeyTheSessionReads() {
        let carried = Set(NetflixWebSession.renamedKeys.values)
        #expect(carried.contains(NetflixPageTreatments.defaultsKey))
        #expect(carried.contains(NetflixRowScrolling.defaultsKey))
        #expect(carried.contains(NetflixCatalogReader.defaultsKey))
        #expect(carried.contains("netflix.dimSurroundings"))
        #expect(carried.contains("netflix.rowScrolling.retired"))
    }
}
