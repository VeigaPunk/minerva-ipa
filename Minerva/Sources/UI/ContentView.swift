import MinervaCore
import QuickLook
import SwiftUI

/// The single screen: brand, category track, search bar, helper, how-it-works, then results or a state panel.
struct ContentView: View {
    @EnvironmentObject private var model: SearchModel
    @FocusState private var fieldFocused: Bool
    @State private var sharing: SharedFile?
    @State private var reading: URL?

    var body: some View {
        GeometryReader { proxy in
            // Measured with the safe areas (keyboard included) added back, so the keyboard never flips the layout.
            let fullHeight = proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            let fullWidth = proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing
            let metrics = Metrics(landscape: fullWidth > fullHeight)
            let compact = fullHeight < Metrics.compactHeight
            column(metrics: metrics, compact: compact)
                .frame(maxWidth: Metrics.contentMaxWidth)
                .frame(maxWidth: .infinity)
        }
        .background(Palette.canvas.ignoresSafeArea())
        // The toast observes the download center itself, so progress ticks never re-render the whole screen.
        .overlay(alignment: .bottom) { ToastOverlay() }
        .sheet(item: $sharing) { file in
            ShareSheet(url: file.url)
                .ignoresSafeArea()
        }
        .quickLookPreview($reading)
        .tint(Palette.accent)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        #if DEBUG
        .transformEnvironment(\.dynamicTypeSize) { size in
            if let fixtureSize = fixtureDynamicTypeSize() { size = fixtureSize }
        }
        #endif
    }

    private func column(metrics: Metrics, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Strings.appName)
                .font(Typography.brand)
                .foregroundColor(Palette.ink)
                .accessibilityAddTraits(.isHeader)

            if metrics.landscape || !compact {
                // Unlike Android's compact-height landscape layout, keep the subtitle with tight spacing.
                Text(Strings.tagline)
                    .font(Typography.subtitle)
                    .foregroundColor(Palette.inkMuted)
                    .padding(.top, Metrics.taglineGap)
            }

            CategoryTrack(selection: model.category, height: metrics.segmentHeight) { next in
                model.selectCategory(next)
            }
            .padding(.top, metrics.sectionGap)

            SearchBar(query: $model.query, hint: model.searchHint, focused: $fieldFocused, onSubmit: submit)
                .padding(.top, metrics.searchGap)

            Text(model.helperText)
                .font(Typography.helper)
                .foregroundColor(model.helperShowsError ? Palette.error : Palette.inkMuted)
                .padding(.leading, Metrics.helperPaddingStart)
                .padding(.top, Metrics.smallGap)
                .fixedSize(horizontal: false, vertical: true)

            HowItWorks(inline: metrics.howInline)
                .padding(.top, metrics.howGap)

            bodyArea(metrics: metrics, compact: compact)
                .padding(.top, metrics.sectionGap)
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.top, metrics.headerTop)
    }

    @ViewBuilder
    private func bodyArea(metrics: Metrics, compact: Bool) -> some View {
        if model.state == .results {
            ResultsList(works: model.works, onRead: { url in reading = url },
                        onShare: { url in sharing = SharedFile(url: url) })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            StatePanel(
                state: model.state,
                copy: model.stateCopy,
                compact: compact,
                maxWidth: metrics.stateMaxWidth,
                renderID: model.renderID,
                onRetry: { model.retry() }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func submit() {
        // Like hideKeyboard(): the field gives up focus (and its ring) on every submit.
        fieldFocused = false
        model.submit()
    }
}

struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }
}
