import SwiftUI

// Archival darkroom palette: near-black felt, paper-white type,
// film-leader amber for the single accent.
enum Theme {
    static let bg = Color(red: 0.048, green: 0.048, blue: 0.052)
    static let card = Color(red: 0.086, green: 0.086, blue: 0.094)
    static let hairline = Color.white.opacity(0.08)
    static let ink = Color(red: 0.93, green: 0.92, blue: 0.90)
    static let inkDim = Color(red: 0.93, green: 0.92, blue: 0.90).opacity(0.55)
    static let inkFaint = Color(red: 0.93, green: 0.92, blue: 0.90).opacity(0.32)
    static let amber = Color(red: 0.91, green: 0.58, blue: 0.16)
    static let record = Color(red: 0.86, green: 0.24, blue: 0.18)
}

extension Font {
    static func instrument(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .serif) }
    static func tech(_ size: CGFloat) -> Font { .system(size: size, weight: .medium, design: .monospaced) }
}
