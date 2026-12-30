import MinervaCore
import QuickLook
import SwiftUI
import UIKit

/// The single screen: brand, category track, search bar, helper, how-it-works, then results or a state panel.
struct ContentView: View {
    @EnvironmentObject private var model: SearchModel
    @FocusState private var fieldFocused: Bool
    @State private var sharing: SharedFile?
    @State private var reading: URL?
    @State private var announcementTask: Task<Void, Never>?
    @State private var spot = ReadingSpot()

    private static let outerTop = "minerva.compactLandscape.top"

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
        .onChange(of: model.renderID) { _ in
            spot.reset()
            scheduleAnnouncement()
        }
        .onDisappear {
            announcementTask?.cancel()
            announcementTask = nil
        }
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

    @ViewBuilder
    private func column(metrics: Metrics, compact: Bool) -> some View {
        if metrics.landscape && compact {
            // Header and body share one scroll view so results and panels get the whole viewport as they scroll.
            ScrollViewReader { reader in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        Header(model: model, metrics: metrics, compact: compact,
                               focused: $fieldFocused, onSubmit: submit)
                        bodyArea(metrics: metrics, compact: compact, scrollable: false)
                            .padding(.top, metrics.sectionGap)
                    }
                    .padding(.horizontal, Metrics.gutter)
                    .padding(.top, metrics.headerTop)
                    .id(Self.outerTop)
                }
                .coordinateSpace(name: ResultsList.space)
                .scrollDismissesKeyboard(.interactively)
                .onAppear { if model.state == .results { spot.restore(reader) } }
                .onChange(of: model.renderID) { _ in
                    reader.scrollTo(Self.outerTop, anchor: .top)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Header(model: model, metrics: metrics, compact: compact,
                       focused: $fieldFocused, onSubmit: submit)
                bodyArea(metrics: metrics, compact: compact, scrollable: true)
                    .padding(.top, metrics.sectionGap)
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.top, metrics.headerTop)
        }
    }

    @ViewBuilder
    private func bodyArea(metrics: Metrics, compact: Bool, scrollable: Bool) -> some View {
        if model.state == .results {
            ResultsList(works: model.works, scrollable: scrollable, spot: spot,
                        onRead: { url in reading = url }, onShare: { url in sharing = SharedFile(url: url) })
                .frame(maxWidth: .infinity, maxHeight: scrollable ? CGFloat.infinity : nil)
        } else {
            StatePanel(
                state: model.state,
                copy: model.stateCopy,
                compact: compact,
                maxWidth: metrics.stateMaxWidth,
                renderID: model.renderID,
                canRetry: model.errorCanRetry,
                scrollable: scrollable,
                onRetry: { model.retry() }
            )
            .frame(maxWidth: .infinity, maxHeight: scrollable ? CGFloat.infinity : nil)
        }
    }

    /// Owns all search-state announcements: superseded or cancelled searches never announce over a newer state.
    private func scheduleAnnouncement() {
        announcementTask?.cancel()
        let state = model.state
        let copy = model.stateCopy
        let count = model.works.count
        guard state != .welcome else {
            announcementTask = nil
            return
        }
        announcementTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            let text: String
            switch state {
            case .results:
                text = Strings.resultsCount(count)
            case .loading, .empty, .error:
                text = [copy.title, copy.body, copy.hint].compactMap { $0 }.joined(separator: ". ")
            case .welcome:
                return
            }
            guard !text.isEmpty else { return }
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }

    private func submit() {
        // Like hideKeyboard(): the field gives up focus (and its ring) on every submit.
        fieldFocused = false
        model.submit()
    }
}

/// Header items read Dynamic Type inside ContentView's environment modifiers so fixture and accessibility sizes agree.
private struct Header: View {
    @ObservedObject var model: SearchModel
    let metrics: Metrics
    let compact: Bool
    var focused: FocusState<Bool>.Binding
    let onSubmit: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Strings.appName)
                .font(Typography.brand)
                .foregroundColor(Palette.ink)
                .accessibilityAddTraits(.isHeader)

            if (metrics.landscape || !compact) && !(compact && typeSize.isAccessibilitySize) {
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

            SearchBar(query: $model.query, hint: model.searchHint, focused: focused, onSubmit: onSubmit)
                .padding(.top, metrics.searchGap)

            Text(model.helperText)
                .font(Typography.helper)
                .foregroundColor(model.helperShowsError ? Palette.error : Palette.inkMuted)
                .padding(.leading, Metrics.helperPaddingStart)
                .padding(.top, Metrics.smallGap)
                .fixedSize(horizontal: false, vertical: true)

            if !(compact && typeSize.isAccessibilitySize) {
                HowItWorks(inline: metrics.howInline)
                    .padding(.top, metrics.howGap)
            }
        }
    }
}

struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }
}
