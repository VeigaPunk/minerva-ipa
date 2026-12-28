import SwiftUI
import UIKit

/// The non-results body: welcome (owl medallion), loading (spinner, revealed after 180 ms), empty, error (Try again).
/// `SearchModel.renderID` restarts the fade without remounting UIKit-backed subtree accessibility nodes.
struct StatePanel: View {
    /// Loading text waits this long before fading in, so fast answers never flash a spinner.
    static let loadingRevealDelay = 0.18
    static let fadeDuration = 0.16

    let state: SearchModel.ScreenState
    let copy: SearchModel.StateCopy
    let compact: Bool
    let maxWidth: CGFloat
    let renderID: Int
    let onRetry: () -> Void

    @State private var visible = false

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                column
                    .frame(maxWidth: maxWidth)
                    // Optical lift: centred copy reads as centred when it sits slightly above the middle.
                    .padding(.bottom, compact ? 0 : Metrics.stateOpticalLift)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .opacity(visible ? 1 : 0)
        .onAppear { reveal() }
        .onChange(of: renderID) { _ in reveal() }
    }

    private func reveal() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { visible = false }
        let delay = state == .loading ? Self.loadingRevealDelay : 0
        withAnimation(.easeInOut(duration: Self.fadeDuration).delay(delay)) { visible = true }
        announce()
    }

    private var column: some View {
        VStack(spacing: 0) {
            if state == .welcome && !compact {
                OwlMedallion()
            }
            if state == .loading {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(Palette.inkSecondary)
                    .scaleEffect(Metrics.spinner / 20)
                    .frame(width: Metrics.spinner, height: Metrics.spinner)
                    .accessibilityHidden(true)
            }
            if let title = copy.title {
                Text(title)
                    .font(Typography.stateTitle)
                    .foregroundColor(Palette.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("stateTitle")
                    .padding(.top, Metrics.stateGap)
            }
            if let message = copy.body {
                Text(message)
                    .font(Typography.stateBody)
                    .foregroundColor(Palette.inkSecondary)
                    .lineSpacing(Typography.extraLeading(size: 13, multiplier: 1.15))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("stateBody")
                    .padding(.top, Metrics.smallGap)
            }
            if let hint = copy.hint {
                Text(hint)
                    .font(Typography.helper)
                    .foregroundColor(Palette.inkMuted)
                    .lineSpacing(Typography.extraLeading(size: 12, multiplier: 1.15))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("stateHint")
                    .padding(.top, Metrics.stateGap)
            }
            if state == .error {
                action(Strings.retry, id: "retryButton", onRetry)
            } else if state == .welcome {
                action(Strings.openDownloads, id: "openDownloads", DownloadFiles.showInFiles)
            }
        }
    }

    private func action(_ label: String, id: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            TonalPill(horizontalPadding: Metrics.retryPadding) {
                Text(label)
                    .font(Typography.button)
                    .foregroundColor(Palette.ink)
                    .lineLimit(1)
            }
        }
        .buttonStyle(PillButtonStyle())
        .accessibilityIdentifier(id)
        .padding(.top, Metrics.smallGap)
    }

    /// Android marks the state column as a polite live region; VoiceOver gets the same news as an announcement.
    private func announce() {
        guard state != .welcome, UIAccessibility.isVoiceOverRunning else { return }
        let text = [copy.title, copy.body, copy.hint].compactMap { $0 }.joined(separator: ". ")
        guard !text.isEmpty else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }
}

/// Owl medallion: the artwork carries a transparent margin, so it is drawn larger (86 pt) than the white
/// 64 pt disc and clipped to it. The dark-ink owl is the one light spot on the black canvas.
struct OwlMedallion: View {
    var body: some View {
        ZStack {
            Circle().fill(Palette.owlDisc)
            Image("Owl")
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: Metrics.owlArt, height: Metrics.owlArt)
        }
        .frame(width: Metrics.owlDisc, height: Metrics.owlDisc)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: 1))
        .accessibilityHidden(true)
    }
}
