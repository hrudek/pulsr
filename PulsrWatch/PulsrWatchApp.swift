import HealthKit
import SwiftUI
import WatchKit

@main
struct PulsrWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            WatchContentView(controller: .shared)
        }
    }
}

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        Task { @MainActor in
            await WatchWorkoutController.shared.handleRemoteLaunch(configuration: workoutConfiguration)
        }
    }
}
