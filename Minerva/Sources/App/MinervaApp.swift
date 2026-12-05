import MinervaCore
import SwiftUI

@main
struct MinervaApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var search = SearchModel(repository: CatalogRepository(transport: AppEnvironment.transport))
    @StateObject private var downloads = DownloadCenter.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(search)
                .environmentObject(downloads)
                // Always dark: the OLED canvas never follows the system light appearance.
                .preferredColorScheme(.dark)
        }
    }
}

/// Picks the catalog transport and download engine once per launch.
enum AppEnvironment {
    /// DEBUG builds launched with `-MinervaUITestFixtures` serve canned catalog responses and fake downloads.
    static let usesFixtures: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-MinervaUITestFixtures")
        #else
        return false
        #endif
    }()

    /// One catalog transport (one ephemeral URLSession) shared by search and the LibGen download resolver.
    static let transport: HTTPTransport = {
        #if DEBUG
        if usesFixtures {
            return FixtureTransport()
        }
        #endif
        return URLSessionTransport()
    }()
}
