import SwiftUI

enum DesignTokens {
    static let accent = Color(red: 0.90, green: 0, blue: 0.08)

    /// Per-service accents, because there is more than one service now and
    /// `accent` is Netflix's. It had been used to draw YouTube's watched bar,
    /// which looks close enough to be missed and is the wrong brand.
    enum Service {
        static let netflix = DesignTokens.accent
        /// YouTube's own red, which is a purer one than Netflix's.
        static let youtube = Color(red: 1.0, green: 0, blue: 0)
    }
}
