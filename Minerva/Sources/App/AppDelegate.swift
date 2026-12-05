import UIKit

/// Receives background URLSession wake-ups: the system relaunches the app to deliver finished downloads,
/// and the stored completion handler tells it when every event has been handled.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == DownloadCenter.sessionIdentifier else {
            completionHandler()
            return
        }
        // Touching the shared center recreates the background session so its delegate receives the events.
        DownloadCenter.shared.storeBackgroundEventsCompletion(completionHandler)
    }
}
