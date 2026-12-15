import SwiftUI

/// A bar measures remaining allowance, so its width and warning always
/// change together. Zero has a separate unfilled, smouldering track.
struct AllowanceStyle {
    let fraction: Double
    let heat: Float
    let tint: Color

    init(remaining: Double, tint: Color) {
        fraction = min(1, max(0, remaining / 100))
        switch remaining {
        case ...0: (heat, self.tint) = (0, Color(red: 1, green: 0.56, blue: 0.39))
        case ...10: (heat, self.tint) = (1, Color(red: 1, green: 0.35, blue: 0.28))
        case ...25: (heat, self.tint) = (0.55, Color(red: 1, green: 0.65, blue: 0.21))
        default: (heat, self.tint) = (0, tint)
        }
    }
}
