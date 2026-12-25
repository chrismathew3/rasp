import SwiftUI

/// The palette. Warm black paper, warm white ink.
nonisolated public enum Palette {
    /// Warm black. Every screen's ground.
    public static let paper = Color(red: 0.047, green: 0.047, blue: 0.043)   // #0c0c0b
    /// A raised surface on paper: tiles, fields, sheets.
    public static let card = Color(red: 0.078, green: 0.078, blue: 0.071)   // #141412
    /// Warm white. Every value and every sentence that matters.
    public static let ink = Color(red: 0.925, green: 0.906, blue: 0.867)   // #ece7dd
    /// Names of things, units, secondary sentences.
    public static let dim = Color(red: 0.561, green: 0.541, blue: 0.502)   // #8f8a80
    /// The quietest text allowed: just over 4.5:1 on paper.
    public static let quiet = Color(red: 0.498, green: 0.478, blue: 0.443)   // #7f7a71
    /// Strokes, dots and dividers only. Never text: it's well below text contrast on paper.
    public static let faint = Color(red: 0.227, green: 0.220, blue: 0.200)   // #3a3833
    /// Hairlines between rows and around cards.
    public static let rule = Color(red: 0.141, green: 0.137, blue: 0.122)   // #24231f
    /// Cool white: a text cursor, a focus ring.
    public static let platinum = Color(red: 0.875, green: 0.890, blue: 0.910)   // #dfe3e8
    /// Cool grey: the track of a switch that's on, where platinum would swallow the white knob (4.5:1).
    public static let steel = Color(red: 0.435, green: 0.463, blue: 0.498)   // #6f767f
}

nonisolated public enum Radius {
    /// Buttons and fields.
    public static let control: CGFloat = 14
    /// Small framed marks, such as a tag.
    public static let chip: CGFloat = 4
}

/// Two springs, and neither one bounces.
public enum Motion {
    public static let tick = Animation.spring(duration: 0.25, bounce: 0)
    public static let room = Animation.spring(duration: 0.45, bounce: 0)
}
