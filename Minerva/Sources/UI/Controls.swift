import MinervaCore
import SwiftUI
import UIKit

/// bg_segment_track + bg_segment: Books/Papers as a two-way radio. Selected = grey fill, outline and Medium weight,
/// never colour alone.
struct CategoryTrack: View {
    let selection: CatalogCategory
    let height: CGFloat
    let onSelect: (CatalogCategory) -> Void

    var body: some View {
        HStack(spacing: 0) {
            segment(.books, Strings.categoryBooks, id: "segmentBooks")
            segment(.papers, Strings.categoryPapers, id: "segmentPapers")
        }
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: Metrics.trackRadius, style: .continuous)
                .fill(Palette.canvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.trackRadius, style: .continuous)
                .strokeBorder(Palette.hairline, lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    private func segment(_ value: CatalogCategory, _ label: String, id: String) -> some View {
        let selected = value == selection
        return Button {
            onSelect(value)
        } label: {
            Text(label)
                .font(selected ? Typography.segmentSelected : Typography.segment)
                .foregroundColor(selected ? Palette.ink : Palette.inkMuted)
                .lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: Metrics.segmentRadius, style: .continuous)
                        .fill(selected ? Palette.segmentSelected : Color.clear)
                        .padding(Metrics.segmentInset)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Metrics.segmentRadius, style: .continuous)
                        .strokeBorder(selected ? Palette.segmentOutline : Color.clear, lineWidth: 1)
                        .padding(Metrics.segmentInset)
                        .allowsHitTesting(false)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(RippleButtonStyle(cornerRadius: Metrics.segmentRadius))
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityHint(selected ? "" : "Search \(label.lowercased())")
    }
}

/// bg_search_field + btn_search: outlined field (ring brightens on focus) with a light square search button.
struct SearchBar: View {
    @Binding var query: String
    let hint: String
    var focused: FocusState<Bool>.Binding
    let onSubmit: () -> Void
    /// One 15 pt input line (≈ 20 pt tall) scaled like `.body`. It reads SwiftUI's Dynamic Type environment, so the
    /// app's AX2 cap and an in-app override apply; UIFontMetrics would read only the UIKit setting.
    @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = Metrics.searchLine

    var body: some View {
        // Android's 56 pt at the default size; larger text grows the bar by the extra line height only.
        let inputHeight = max(Metrics.searchHeight, Metrics.searchHeight - Metrics.searchLine + lineHeight)
        HStack(spacing: 0) {
            TextField("", text: $query, prompt: Text(hint).foregroundColor(Palette.inkMuted))
                .font(Typography.input)
                .foregroundColor(Palette.ink)
                .tint(Palette.ink)
                .focused(focused)
                .submitLabel(.search)
                .onSubmit(onSubmit)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .textContentType(nil)
                .lineLimit(1)
                .padding(.leading, Metrics.inputPaddingStart)
                .padding(.trailing, Metrics.smallGap)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Taps on the field's padding focus it too, like Android's full-height EditText.
                .background(
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { focused.wrappedValue = true }
                )
                .accessibilityIdentifier("searchField")
                .accessibilityLabel(hint)

            if !query.isEmpty {
                Button {
                    query = ""
                    focused.wrappedValue = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(Palette.inkSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(RippleButtonStyle(cornerRadius: Metrics.searchButtonRadius))
                .accessibilityIdentifier("clearButton")
                .accessibilityLabel(Strings.clearAction)
            }

            Button(action: onSubmit) {
                SearchGlyph()
                    .stroke(Palette.onAccent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .padding(Metrics.searchIconPadding)
                    .frame(width: Metrics.searchButton, height: Metrics.searchButton)
                    .background(
                        RoundedRectangle(cornerRadius: Metrics.searchButtonRadius, style: .continuous)
                            .fill(Palette.accent)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(RippleButtonStyle(cornerRadius: Metrics.searchButtonRadius, tint: Color.black.opacity(0.18)))
            .padding(.trailing, Metrics.searchButtonMargin)
            .accessibilityIdentifier("searchButton")
            .accessibilityLabel(Strings.searchAction)
        }
        .frame(height: inputHeight)
        .background(
            RoundedRectangle(cornerRadius: Metrics.fieldRadius, style: .continuous)
                .fill(Palette.canvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.fieldRadius, style: .continuous)
                .strokeBorder(focused.wrappedValue ? Palette.focusOutline : Palette.fieldOutline, lineWidth: 1)
                .allowsHitTesting(false)
        )
    }
}

/// Persistent short explanation under the source line. Portrait stacks the label over the sentence;
/// landscape keeps both on one line. VoiceOver reads them as one stop.
struct HowItWorks: View {
    let inline: Bool

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if inline && !typeSize.isAccessibilitySize {
                HStack(alignment: .firstTextBaseline, spacing: Metrics.smallGap) {
                    label
                    sentence.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: Metrics.howLabelGap) {
                    label
                    sentence
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.leading, Metrics.helperPaddingStart)
        .accessibilityElement(children: .combine)
    }

    private var label: some View {
        Text(Strings.howLabel)
            .minervaLabel()
            .fixedSize()
    }

    private var sentence: some View {
        Text(Strings.howBody)
            .font(Typography.helper)
            .foregroundColor(Palette.inkSecondary)
            .lineSpacing(Typography.extraLeading(size: 12, multiplier: 1.1))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// btn_tonal.xml: a 40 pt outlined pill inside a 48 pt touch target.
struct TonalPill<Content: View>: View {
    let horizontalPadding: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(.horizontal, horizontalPadding)
            .frame(minWidth: Metrics.downloadHeight)
            .frame(height: Metrics.downloadHeight - 2 * Metrics.pillInset)
            .background(
                Capsule(style: .continuous).fill(Palette.button)
            )
            .overlay(
                Capsule(style: .continuous).strokeBorder(Palette.segmentOutline, lineWidth: 1)
            )
            .padding(.vertical, Metrics.pillInset)
            .contentShape(Rectangle())
    }
}

/// Android ripple stand-in: a translucent white wash while pressed (#33FFFFFF).
struct RippleButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat
    var tint: Color = Palette.ripple

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(tint)
                    .opacity(configuration.isPressed ? 1 : 0)
                    .allowsHitTesting(false)
            )
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Pill-shaped press wash for the tonal buttons; the ripple stays inside the 40 pt pill, not the touch target.
struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(
                Capsule(style: .continuous)
                    .fill(Palette.ripple)
                    .padding(.vertical, Metrics.pillInset)
                    .opacity(configuration.isPressed ? 1 : 0)
                    .allowsHitTesting(false)
            )
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// ic_search.xml: M10.5,4 a6.5,6.5 circle + M15.3,15.3 L20,20 on a 24-unit viewport.
struct SearchGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        let origin = CGPoint(x: rect.midX - 12 * scale, y: rect.midY - 12 * scale)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }
        var path = Path()
        path.addEllipse(in: CGRect(origin: point(4, 4), size: CGSize(width: 13 * scale, height: 13 * scale)))
        path.move(to: point(15.3, 15.3))
        path.addLine(to: point(20, 20))
        return path
    }
}

/// ic_download.xml: M12,4 L12,15  M7,10.5 L12,15.5 L17,10.5  M5,20 L19,20 on a 24-unit viewport.
struct DownloadGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        let origin = CGPoint(x: rect.midX - 12 * scale, y: rect.midY - 12 * scale)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }
        var path = Path()
        path.move(to: point(12, 4))
        path.addLine(to: point(12, 15))
        path.move(to: point(7, 10.5))
        path.addLine(to: point(12, 15.5))
        path.addLine(to: point(17, 10.5))
        path.move(to: point(5, 20))
        path.addLine(to: point(19, 20))
        return path
    }
}

/// UIActivityViewController for a finished file: Open in…, Save to Files, Books, AirDrop.
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        // Keep the source view and centred rect explicit for iPad and split-view popovers.
        controller.loadViewIfNeeded()
        controller.popoverPresentationController?.sourceView = controller.view
        controller.popoverPresentationController?.sourceRect = CGRect(
            x: controller.view.bounds.midX, y: controller.view.bounds.midY, width: 1, height: 1
        )
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
