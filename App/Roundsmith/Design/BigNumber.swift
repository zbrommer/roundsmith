import SwiftUI
import UIKit

/// The app's large figures: the heaviest, narrowest cut of the system font, with digits of equal width.
enum FigureFont {
    static func font(size: CGFloat) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: .black, width: .compressed)
        // Number spacing (type 6), monospaced numbers (selector 0): a countdown must not shift sideways.
        let descriptor = base.fontDescriptor.addingAttributes([
            .featureSettings: [[UIFontDescriptor.FeatureKey.type: 6, UIFontDescriptor.FeatureKey.selector: 0]],
        ])
        return UIFont(descriptor: descriptor, size: size)
    }

    /// The largest size at which `text` is no wider than the room and its capitals no taller.
    static func size(fitting text: String, in room: CGSize) -> CGFloat {
        let reference: CGFloat = 100
        let font = font(size: reference)
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        guard width > 0, font.capHeight > 0, room.width > 0, room.height > 0 else { return 1 }
        // A little less than the exact fit: round digits reach past the height of the capitals.
        return max(reference * min(room.width / width, room.height / font.capHeight) * 0.97, 1)
    }

    /// How far a line of this font has to move for its capitals, not its line box, to sit in the middle.
    static func nudge(for font: UIFont) -> CGFloat {
        (font.capHeight - font.ascender - font.descender) / 2
    }
}

/// One line of figures as large as the space it is given. Its size ignores the text size setting: it is
/// already as large as it can be.
struct BigNumber: View {
    let text: String
    /// What the size is worked out for, when that is not the text itself: a countdown keeps one size from
    /// 59 to 1.
    var sizedFor: String?
    var alignment: Alignment = .center

    var body: some View {
        GeometryReader { proxy in
            let font = FigureFont.font(size: FigureFont.size(fitting: sizedFor ?? text, in: proxy.size))
            Text(text)
                .font(Font(font))
                .lineLimit(1)
                .fixedSize()
                .offset(y: FigureFont.nudge(for: font))
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: alignment)
        }
    }
}

/// A filled button: one block of colour with rounded corners.
struct BlockButtonStyle: ButtonStyle {
    let fill: Color
    let ink: Color

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        configuration.label
            .foregroundStyle(ink)
            .background(fill, in: shape)
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.5)
    }
}
