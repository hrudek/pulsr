import SwiftUI
import UIKit

@main
struct PulsrApp: App {
    @UIApplicationDelegateAdaptor(PulsrAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            PulsrRootView(controller: .shared)
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                PulsrController.shared.handleBecameActive()
            case .background:
                PulsrController.shared.handleEnteredBackground()
            default:
                break
            }
        }
    }
}

final class PulsrAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Register HealthKit Workout Mirroring and CoreBluetooth State Restoration immediately on launch.
        PulsrController.shared.bootstrap()
        return true
    }
}
