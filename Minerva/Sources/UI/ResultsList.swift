import MinervaCore
import SwiftUI

/// Results header ("RESULTS · n matches") and the card list. A fresh list per search starts at the top.
struct ResultsList: View {
    let works: [Work]
    let onRead: (URL) -> Void
    let onShare: (URL) -> Void

    @State private var scrolled = false

    var body: some View {
        ScrollView(.vertical) {
            // At most 20 cards: an eager stack keeps every card in the accessibility tree.
            VStack(spacing: 0) {
                header
                ForEach(Array(works.enumerated()), id: \.offset) { _, work in
                    ResultCard(work: work, onRead: onRead, onShare: onShare)
                        .padding(.bottom, Metrics.cardGap)
                }
            }
            .padding(.bottom, Metrics.gutter)
            .background(
                GeometryReader { geometry in
                    let top = geometry.frame(in: .named(Self.space)).minY
                    Color.clear.onChange(of: top) { offset in
                        let next = offset < -0.5
                        if next != scrolled { scrolled = next }
                    }
                }
            )
        }
        .coordinateSpace(name: Self.space)
        .scrollDismissesKeyboard(.interactively)
        .mask(fadingEdges)
    }

    private static let space = "minerva.results"

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.smallGap) {
            Text(Strings.resultsLabel)
                .minervaLabel()
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(Strings.resultsCount(works.count))
                .minervaLabel()
                .accessibilityIdentifier("resultsCount")
        }
        .padding(.horizontal, Metrics.helperPaddingStart)
        .padding(.bottom, Metrics.resultsHeaderGap)
    }

    /// ListView's 16 pt vertical fading edge: the top edge only fades once content has scrolled beneath it.
    private var fadingEdges: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: scrolled ? Metrics.listFade : 0)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: Metrics.listFade)
        }
    }
}

/// bg_card: title (≤3 lines, Medium), creator (≤2 lines), footer with `detail · EXT` and the download control.
struct ResultCard: View {
    let work: Work
    let onRead: (URL) -> Void
    let onShare: (URL) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private var title: String {
        let plain = work.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? Strings.untitled : plain
    }

    private var meta: String {
        let detail = work.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = work.fileExtension.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return detail.isEmpty || ext.isEmpty ? detail + ext : detail + Strings.metaSeparator + ext
    }

    private var creator: String? {
        let value = work.creator.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.localizedCaseInsensitiveCompare(title) != .orderedSame else { return nil }
        return value
    }

    var body: some View {
        let meta = self.meta
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(Typography.cardTitle)
                .foregroundColor(Palette.ink)
                .lineSpacing(Typography.extraLeading(size: 14, multiplier: 1.1))
                .lineLimit(3)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let creator {
                Text(creator)
                    .padding(.top, Metrics.cardLineGap)
                    .font(Typography.cardBody)
                    .foregroundColor(Palette.inkSecondary)
                    .lineSpacing(Typography.extraLeading(size: 13, multiplier: 1.1))
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Large text gives the metadata its own line instead of cutting it off beside the button.
            let footer = typeSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .trailing, spacing: Metrics.smallGap))
                : AnyLayout(HStackLayout(spacing: Metrics.smallGap))
            footer {
                if meta.isEmpty {
                    Spacer(minLength: 0)
                } else {
                    Text(meta)
                        .font(Typography.cardMeta)
                        .foregroundColor(Palette.inkMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                DownloadControl(work: work, title: title, onRead: onRead, onShare: onShare)
                    .layoutPriority(1)
            }
            .padding(.top, Metrics.cardLineGap)
        }
        .padding(.horizontal, Metrics.cardPadding)
        .padding(.top, Metrics.cardPadding)
        .padding(.bottom, Metrics.cardPaddingBottom)
        .background(
            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                .fill(Palette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                .strokeBorder(Palette.hairline, lineWidth: 1)
                .allowsHitTesting(false)
        )
        // The card itself is not an action; its download control is.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("resultCard")
    }
}

/// Per-card download button: Download → Preparing… → progress → Open, or Try again after a failure.
struct DownloadControl: View {
    let work: Work
    let title: String
    let onRead: (URL) -> Void
    let onShare: (URL) -> Void

    @EnvironmentObject private var downloads: DownloadCenter

    var body: some View {
        switch downloads.state(for: work.id) {
        case .idle:
            downloadButton(Strings.download, description: Strings.downloadDescription(title))
        case .failed:
            downloadButton(Strings.retry, description: Strings.downloadRetryDescription(title))
        case .preparing:
            TonalPill(horizontalPadding: Metrics.downloadPadding) {
                HStack(spacing: Metrics.downloadIconGap) {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(Palette.inkSecondary)
                        .scaleEffect(0.7)
                        .frame(width: Metrics.downloadIcon, height: Metrics.downloadIcon)
                    Text(Strings.preparing)
                        .font(Typography.button)
                        .foregroundColor(Palette.inkSecondary)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Strings.preparing)
            .accessibilityIdentifier("downloadPreparing")
        case .downloading(let progress):
            TonalPill(horizontalPadding: Metrics.downloadPadding) {
                HStack(spacing: Metrics.downloadIconGap) {
                    if let fraction = progress.fraction {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                            .tint(Palette.ink)
                            .frame(width: 56)
                        Text(Self.percent(fraction))
                            .font(Typography.button)
                            .foregroundColor(Palette.ink)
                            .monospacedDigit()
                            .lineLimit(1)
                            .frame(minWidth: 36, alignment: .trailing)
                    } else {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(Palette.ink)
                            .scaleEffect(0.7)
                            .frame(width: Metrics.downloadIcon, height: Metrics.downloadIcon)
                        Text(ByteCountFormatter.string(fromByteCount: progress.written, countStyle: .file))
                            .font(Typography.button)
                            .foregroundColor(Palette.ink)
                            .lineLimit(1)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Downloading \(title)")
            .accessibilityValue(progress.fraction.map { Self.percent($0) } ?? "")
            .accessibilityIdentifier("downloadProgress")
        case .finished(let url):
            let isPDF = url.pathExtension.lowercased() == "pdf"
            Button {
                isPDF ? onRead(url) : onShare(url)
            } label: {
                TonalPill(horizontalPadding: Metrics.downloadPadding) {
                    HStack(spacing: Metrics.downloadIconGap) {
                        Image(systemName: isPDF ? "book" : "square.and.arrow.up")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Palette.ink)
                            .frame(width: Metrics.downloadIcon, height: Metrics.downloadIcon)
                        Text(isPDF ? Strings.open : Strings.openIn)
                            .font(Typography.button)
                            .foregroundColor(Palette.ink)
                            .lineLimit(1)
                    }
                }
            }
            .buttonStyle(PillButtonStyle())
            .accessibilityLabel("\(Strings.open) \(title)")
            .accessibilityHint(isPDF ? "" : "Choose a reading app or save to Files")
            .accessibilityIdentifier(isPDF ? "downloadOpen" : "downloadShare")
        }
    }

    private func downloadButton(_ label: String, description: String) -> some View {
        Button {
            downloads.download(work)
        } label: {
            TonalPill(horizontalPadding: Metrics.downloadPadding) {
                HStack(spacing: Metrics.downloadIconGap) {
                    DownloadGlyph()
                        .stroke(Palette.ink, style: StrokeStyle(lineWidth: 2 * Metrics.downloadIcon / 24,
                                                                lineCap: .round, lineJoin: .round))
                        .frame(width: Metrics.downloadIcon, height: Metrics.downloadIcon)
                    Text(label)
                        .font(Typography.button)
                        .foregroundColor(Palette.ink)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(PillButtonStyle())
        .accessibilityLabel(description)
        .accessibilityIdentifier("downloadButton")
    }

    private static func percent(_ fraction: Double) -> String {
        "\(Int((min(max(fraction, 0), 1) * 100).rounded(.down)))%"
    }
}

/// Toast-style message pinned above the bottom edge (Android Toast parity), announced to VoiceOver by the center.
struct ToastOverlay: View {
    @EnvironmentObject private var downloads: DownloadCenter

    var body: some View {
        ZStack {
            if let toast = downloads.toast {
                Text(toast.message)
                    .font(Typography.stateBody)
                    .foregroundColor(Palette.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Palette.segmentSelected)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Palette.segmentOutline, lineWidth: 1)
                    )
                    .frame(maxWidth: 420)
                    .accessibilityIdentifier("toast")
                    .id(toast.id)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: downloads.toast?.id)
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
        .allowsHitTesting(false)
    }
}
