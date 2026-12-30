import Foundation
import MinervaCore

/// Port of MainActivity's search flow: one screen, five states, stale callbacks dropped by generation.
@MainActor
final class SearchModel: ObservableObject {
    enum ScreenState: Equatable { case welcome, loading, results, empty, error }

    @Published private(set) var category: CatalogCategory = .books
    @Published private(set) var state: ScreenState = .welcome
    @Published private(set) var works: [Work] = []
    @Published private(set) var submittedQuery = ""
    @Published private(set) var errorMessage = ""
    /// Why each LibGen mirror was skipped before the search failed; set and cleared with `errorMessage`.
    private(set) var errorMirrors: String?
    /// False for expected non-retryable notices (no open PDF, over-length query), which also use their own title.
    private(set) var errorCanRetry = true
    private(set) var errorNoticeTitle: String?
    @Published private(set) var helperShowsError = false
    /// Bumped on every render so the state panel fades in again, even LOADING → LOADING.
    @Published private(set) var renderID = 0
    /// Bound to the search field. Never persisted: no search history anywhere.
    @Published var query = "" {
        didSet {
            if query != oldValue { queryChanged() }
        }
    }

    private let repository: CatalogRepository
    /// Bumped on every new search or cancel; results carrying an older value are dropped.
    private var searchGeneration = 0
    private var pending: Task<Void, Never>?

    init(repository: CatalogRepository) {
        self.repository = repository
    }

    // MARK: - Search flow

    func submit() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            helperShowsError = true
            return
        }
        startSearch(trimmed)
    }

    func retry() {
        if !submittedQuery.isEmpty {
            startSearch(submittedQuery)
        }
    }

    func selectCategory(_ next: CatalogCategory) {
        guard next != category else { return }
        category = next
        helperShowsError = false
        var current = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if current.isEmpty {
            current = submittedQuery
        }
        if state == .welcome || current.isEmpty {
            resetToWelcome()
        } else {
            startSearch(current)
        }
    }

    private func startSearch(_ term: String) {
        cancelSearch()
        let generation = searchGeneration
        let category = self.category
        submittedQuery = term
        errorMessage = ""
        errorMirrors = nil
        errorCanRetry = true
        errorNoticeTitle = nil
        works = []
        render(.loading)
        pending = Task { [repository] in
            do {
                let result = try await repository.search(category, term)
                self.showResults(generation, result)
            } catch let notice as SearchError {
                let title: String?
                switch notice.notice {
                case .queryTooLong: title = Strings.queryTooLongTitle
                case .noOpenPdf: title = Strings.emptyTitle
                case nil: title = nil
                }
                self.showError(generation, notice.message, mirrors: MirrorFailure.list(notice.mirrorFailures),
                               canRetry: notice.retryable, title: title)
            } catch {
                // A superseded or cleared search is dropped by the generation guard. Any other ending, including a
                // cancellation nobody asked for, must leave the loading panel: loading never outlives its search.
                self.showError(generation, "", mirrors: nil)
            }
        }
    }

    private func cancelSearch() {
        searchGeneration += 1
        pending?.cancel()
        pending = nil
    }

    private func showResults(_ generation: Int, _ result: [Work]) {
        guard generation == searchGeneration, !Task.isCancelled else { return }
        pending = nil
        works = result
        render(result.isEmpty ? .empty : .results)
    }

    private func showError(_ generation: Int, _ message: String, mirrors: String?, canRetry: Bool = true,
                           title: String? = nil) {
        guard generation == searchGeneration, !Task.isCancelled else { return }
        pending = nil
        errorMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        errorMirrors = mirrors
        errorCanRetry = canRetry
        errorNoticeTitle = title
        render(.error)
    }

    private func resetToWelcome() {
        cancelSearch()
        submittedQuery = ""
        errorMessage = ""
        errorMirrors = nil
        errorCanRetry = true
        errorNoticeTitle = nil
        works = []
        render(.welcome)
    }

    /// Clearing the field is a reset: drop any in-flight search and old results.
    private func queryChanged() {
        if helperShowsError {
            helperShowsError = false
        }
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && state != .welcome {
            resetToWelcome()
        }
    }

    private func render(_ next: ScreenState) {
        state = next
        renderID &+= 1
    }

    // MARK: - Copy for the current state

    var searchHint: String {
        category == .books ? Strings.searchHintBooks : Strings.searchHintPapers
    }

    var helperText: String {
        if helperShowsError { return Strings.emptyQuery }
        return category == .books ? Strings.sourceBooks : Strings.sourcePapers
    }

    struct StateCopy: Equatable {
        var title: String?
        var body: String?
        var hint: String?
    }

    var stateCopy: StateCopy {
        let books = category == .books
        switch state {
        case .welcome:
            return StateCopy(title: Strings.welcomeTitle, body: Strings.welcomeBody,
                             hint: books ? Strings.welcomeHintBooks : Strings.welcomeHintPapers)
        case .loading:
            return StateCopy(title: nil, body: books ? Strings.loadingBooks : Strings.loadingPapers, hint: nil)
        case .empty:
            return StateCopy(title: Strings.emptyTitle, body: Strings.emptyBody(category, submittedQuery), hint: nil)
        case .error:
            let body = errorMessage.isEmpty ? Strings.errorFallback : errorMessage
            return StateCopy(title: errorNoticeTitle ?? Strings.errorTitle, body: body,
                             hint: Strings.errorHint(for: body, mirrors: errorMirrors))
        case .results:
            return StateCopy()
        }
    }
}
