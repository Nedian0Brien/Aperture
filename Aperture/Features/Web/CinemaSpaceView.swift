import RealityKit
import SwiftUI

/// The app's own theatre.
///
/// **Why this exists at all.** Docking into a visionOS Environment is the only
/// way to get Apple's theatre, and it costs the entire transport — the system
/// player will not scrub Netflix, and Skip Intro and the next-episode card are
/// left behind in the page. That is a real trade and `NativeVideoHandoff`
/// makes it available to anyone who wants it. This is the other answer to the
/// same wish: a dark room, with the picture still in the app's own window and
/// every control still working.
///
/// It is a room rather than a screen. The window is where the viewer put it,
/// and it is not something this can know — so there is deliberately no
/// back wall to line up with, no seat, and no frame. Everything here is the
/// absence of the room the viewer is actually in.
///
/// Built from generated meshes rather than shipped geometry: the whole thing
/// is an enclosure and a floor, and an asset would be a large file to say
/// something this small.
struct CinemaSpaceView: View {
    var body: some View {
        RealityView { content in
            content.add(Self.makeRoom())
        }
    }

    private static func makeRoom() -> Entity {
        let root = Entity()

        // A sphere seen from the inside is the room. Negative scale on one
        // axis flips the winding so its faces point inward; without it the
        // viewer stands outside a black ball and sees nothing at all.
        let shell = ModelEntity(
            mesh: .generateSphere(radius: 24),
            materials: [unlit(white: 0.015)]
        )
        shell.scale = [-1, 1, 1]
        root.addChild(shell)

        // Something underfoot. A void with no ground reads as a rendering
        // failure rather than as a dark room, and a floor a shade lighter than
        // the walls is the cheapest way to say which way is down.
        let floor = ModelEntity(
            mesh: .generateCylinder(height: 0.01, radius: 12),
            materials: [unlit(white: 0.035)]
        )
        floor.position = [0, -1.5, 0]
        root.addChild(floor)

        // A faint ring where the floor meets the walls, for the same reason:
        // it gives the eye a horizon to settle against in the dark.
        let horizon = ModelEntity(
            mesh: .generateCylinder(height: 0.02, radius: 11.4),
            materials: [unlit(white: 0.07)]
        )
        horizon.position = [0, -1.49, 0]
        root.addChild(horizon)

        return root
    }

    /// Unlit throughout. There is no light in here to respond to, and a lit
    /// material in an unlit room renders as flat black — which is the same
    /// result with more work.
    private static func unlit(white: CGFloat) -> UnlitMaterial {
        UnlitMaterial(color: UIColor(white: white, alpha: 1))
    }
}
