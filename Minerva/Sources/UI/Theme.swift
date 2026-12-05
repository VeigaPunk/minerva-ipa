import SwiftUI

/// Port of res/values/colors.xml (values-night mirrors it: the canvas never changes).
enum Palette {
    static let canvas = Color(hex: 0x000000)
    static let surface = Color(hex: 0x0A0A0A)
    static let hairline = Color(hex: 0x272727)
    static let fieldOutline = Color(hex: 0x2A2A2A)
    /// Focus ring and selected outline: 6.2:1 on black, readable as a state change.
    static let focusOutline = Color(hex: 0x8C8C8C)
    static let segmentSelected = Color(hex: 0x1E1E1E)
    static let segmentOutline = Color(hex: 0x3A3A3A)
    static let button = Color(hex: 0x161616)
    /// Text on black: ink 18.8:1, secondary 11.2:1, muted 6.9:1.
    static let ink = Color(hex: 0xF2F2F2)
    static let inkSecondary = Color(hex: 0xBDBDBD)
    static let inkMuted = Color(hex: 0x949494)
    static let accent = Color(hex: 0xF2F2F2)
    static let onAccent = Color(hex: 0x000000)
    static let error = Color(hex: 0xF2A097)
    static let ripple = Color.white.opacity(0x33 / 255.0)
    /// The owl artwork is dark ink, so its medallion stays white.
    static let owlDisc = Color(hex: 0xFFFFFF)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

/// Port of res/values/dimens.xml and values-land/dimens.xml (dp → pt).
struct Metrics {
    let landscape: Bool
    /// Below this window height (phone landscape, split screen) the state panel drops the owl and the tagline.
    static let compactHeight: CGFloat = 480

    static let contentMaxWidth: CGFloat = 600
    static let gutter: CGFloat = 20
    static let smallGap: CGFloat = 8
    static let taglineGap: CGFloat = 2
    static let inputPaddingStart: CGFloat = 16
    static let helperPaddingStart: CGFloat = 4
    static let howLabelGap: CGFloat = 4
    static let listFade: CGFloat = 16
    static let resultsHeaderGap: CGFloat = 10
    static let stateGap: CGFloat = 16
    static let stateOpticalLift: CGFloat = 48
    static let retryPadding: CGFloat = 20

    static let segmentInset: CGFloat = 4
    static let searchHeight: CGFloat = 56
    /// Height of one 15 pt input line; the part of the search bar that grows with Dynamic Type.
    static let searchLine: CGFloat = 20
    static let searchButton: CGFloat = 48
    static let searchButtonMargin: CGFloat = 4
    static let searchIconPadding: CGFloat = 12

    static let cardPadding: CGFloat = 16
    static let cardPaddingBottom: CGFloat = 10
    static let cardGap: CGFloat = 10
    static let cardLineGap: CGFloat = 6
    static let downloadHeight: CGFloat = 48
    static let downloadPadding: CGFloat = 14
    static let downloadIconGap: CGFloat = 6
    static let downloadIcon: CGFloat = 18
    /// btn_tonal.xml: a 40 pt outlined pill drawn inside the 48 pt touch target.
    static let pillInset: CGFloat = 4

    static let owlDisc: CGFloat = 64
    static let owlArt: CGFloat = 86
    static let spinner: CGFloat = 28

    static let cardRadius: CGFloat = 14
    static let fieldRadius: CGFloat = 14
    static let trackRadius: CGFloat = 13
    static let segmentRadius: CGFloat = 9
    static let searchButtonRadius: CGFloat = 10
    static let pillRadius: CGFloat = 20

    // Landscape trades vertical rhythm for room: tighter header, wider single-line state copy.
    var headerTop: CGFloat { landscape ? 12 : 20 }
    var sectionGap: CGFloat { landscape ? 12 : 20 }
    var searchGap: CGFloat { landscape ? 10 : 12 }
    var howGap: CGFloat { landscape ? 4 : 12 }
    var segmentHeight: CGFloat { landscape ? 44 : 48 }
    var stateMaxWidth: CGFloat { landscape ? 480 : 320 }
    /// values-land/bools.xml: label and sentence share one line in landscape.
    var howInline: Bool { landscape }
}

/// Port of styles.xml text appearances: JetBrains Mono NL Regular/Medium, sp sizes scaling with Dynamic Type.
enum Typography {
    enum Weight { case regular, medium }

    static func font(_ size: CGFloat, _ weight: Weight, relativeTo style: Font.TextStyle) -> Font {
        Font.custom(weight == .medium ? "JetBrainsMonoNLNF-Medium" : "JetBrainsMonoNLNF-Regular",
                    size: size, relativeTo: style)
    }

    static let brand = font(24, .medium, relativeTo: .title2)
    static let subtitle = font(13, .regular, relativeTo: .subheadline)
    static let input = font(15, .regular, relativeTo: .body)
    static let segment = font(13, .regular, relativeTo: .subheadline)
    static let segmentSelected = font(13, .medium, relativeTo: .subheadline)
    static let helper = font(12, .regular, relativeTo: .footnote)
    static let stateTitle = font(17, .medium, relativeTo: .headline)
    static let stateBody = font(13, .regular, relativeTo: .subheadline)
    static let label = font(11, .medium, relativeTo: .caption)
    static let cardTitle = font(14, .medium, relativeTo: .callout)
    static let cardBody = font(13, .regular, relativeTo: .subheadline)
    static let cardMeta = font(11, .regular, relativeTo: .caption)
    static let button = font(13, .medium, relativeTo: .subheadline)

    /// Android lineSpacingMultiplier adds a fraction of the line height (≈1.32 em for this face).
    static func extraLeading(size: CGFloat, multiplier: CGFloat) -> CGFloat {
        size * 1.32 * (multiplier - 1)
    }
}

extension View {
    /// TextAppearance.Minerva.Label: Medium 11, muted, caps, 0.04 em tracking.
    func minervaLabel() -> some View {
        font(Typography.label)
            .tracking(11 * 0.04)
            .textCase(.uppercase)
            .foregroundColor(Palette.inkMuted)
    }
}
