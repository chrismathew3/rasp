import SwiftUI

/// Press feedback for anything tappable: a small scale on touch-down, released fast.
public struct PressStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(.rect)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: configuration.isPressed ? 0.1 : 0.16), value: configuration.isPressed)
    }
}

/// A one-point line between rows, in the rule colour.
public struct Hairline: View {
    public init() {}
    public var body: some View { Rectangle().fill(Palette.rule).frame(height: 1).accessibilityHidden(true) }
}

/// Words for numbers.
nonisolated public enum Readable {
    public static func hoursMinutes(_ seconds: TimeInterval) -> (Int, Int) {
        let minutes = Int((seconds / 60).rounded())
        return (minutes / 60, minutes % 60)
    }
}

extension String {
    /// The same words with every number held to its unit ("48 g", "40 minutes"), so a line never breaks between them.
    nonisolated public var unitsKept: String {
        replacingOccurrences(of: #"(\d) (?=(g|mg|mcg|kg|lb|kcal|cal|ml|l|km|mi|min|minutes|h|hours|hr|bpm|ms|%|steps)\b)"#,
                             with: "$1\u{00A0}", options: .regularExpression)
    }
}
