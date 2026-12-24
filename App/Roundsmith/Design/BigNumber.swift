import SwiftUI
import UIKit

/// The app's large figures: the heaviest, narrowest cut of the system font. That cut has no digits of
/// equal width, so a countdown sets each digit in a cell of its own (`steady`).
enum FigureFont {
    static func font(size: CGFloat) -> UIFont {
        UIFont.systemFont(ofSize: size, weight: .black, width: .compressed)
    }

    /// The largest size at which `text` is no wider than the room and its capitals no taller.
    static func size(fitting text: String, steady: Bool = false, in room: CGSize) -> CGFloat {
        let reference: CGFloat = 100
        let font = font(size: reference)
        let width = steady ? cells(of: text, in: font).reduce(0, +) : width(of: text, in: font)
        guard width > 0, font.capHeight > 0, room.width > 0, room.height > 0 else { return 1 }
        // A little less than the exact fit: round digits reach past the height of the capitals.
        return max(reference * min(room.width / width, room.height / font.capHeight) * 0.97, 1)
    }

    static func width(of text: String, in font: UIFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    /// The width of each character's cell: every digit gets that of the widest, so a number that counts
    /// down does not shift sideways. Anything else keeps its own width.
    static func cells(of text: String, in font: UIFont) -> [CGFloat] {
        let digits = "0123456789"
        let widest = digits.map { width(of: String($0), in: font) }.max() ?? 0
        return text.map { digits.contains($0) ? widest : width(of: String($0), in: font) }
    }

    /// How far a line of this font has to move for its capitals, not its line box, to sit in the middle.
    static func nudge(for font: UIFont) -> CGFloat {
        (font.capHeight - font.ascender - font.descender) / 2
    }
}

/// One line of figures as large as the space it is given. Its size ignores the text size setting: it is
/// already as large as it can be. To VoiceOver it is one text that fills that space.
struct BigNumber: View {
    let text: String
    /// What VoiceOver reads, and the identifier UI tests find it by.
    let spoken: String
    let id: String
    /// For a number that changes: every digit keeps its place.
    var steady = false
    /// What the size is worked out for, when that is not the text itself: a countdown keeps one size from
    /// 59 to 1.
    var sizedFor: String?
    var alignment: Alignment = .center
    var traits: AccessibilityTraits = .isStaticText

    var body: some View {
        GeometryReader { proxy in
            let font = FigureFont.font(size: FigureFont.size(fitting: sizedFor ?? text, steady: steady, in: proxy.size))
            figures(in: font)
                .font(Font(font))
                .lineLimit(1)
                .fixedSize()
                .offset(y: FigureFont.nudge(for: font))
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: alignment)
        }
        .accessibilityHidden(true)
        // The line box of so large a font is taller than its digits and reaches over the lines around it.
        // What VoiceOver outlines is the space, not that box.
        .overlay {
            Color.clear
                .accessibilityElement()
                .accessibilityAddTraits(traits)
                .accessibilityLabel(spoken)
                .accessibilityIdentifier(id)
        }
    }

    @ViewBuilder
    private func figures(in font: UIFont) -> some View {
        if steady {
            HStack(spacing: 0) {
                ForEach(Array(zip(text, FigureFont.cells(of: text, in: font)).enumerated()), id: \.offset) { _, cell in
                    Text(String(cell.0))
                        .fixedSize()
                        .frame(width: cell.1)
                }
            }
        } else {
            Text(text)
        }
    }
}

/// A filled button: one block of colour with rounded corners.
struct BlockButtonStyle: ButtonStyle {
    let fill: Color
    let ink: Color
    var corner: CGFloat = 26

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        configuration.label
            .foregroundStyle(ink)
            .background(fill, in: shape)
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.5)
    }
}
