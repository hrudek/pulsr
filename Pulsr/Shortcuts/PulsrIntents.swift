import AppIntents
import Foundation

struct StartPulsrBridgeIntent: AppIntent {
    static let title: LocalizedStringResource = "Pulsr starten"
    static let description = IntentDescription("Startet die Herzfrequenz-Bridge für den Fahrradcomputer und weckt die Apple Watch.")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        PulsrController.shared.bootstrap()
        PulsrController.shared.startBridge()
        return .result(dialog: "Pulsr sendet Herzfrequenz per Bluetooth.")
    }
}

struct StopPulsrBridgeIntent: AppIntent {
    static let title: LocalizedStringResource = "Pulsr stoppen"
    static let description = IntentDescription("Beendet die Herzfrequenz-Bridge und stoppt die Apple-Watch-Session.")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        PulsrController.shared.bootstrap()
        PulsrController.shared.stopBridge()
        return .result(dialog: "Pulsr wurde gestoppt.")
    }
}

struct PulsrShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartPulsrBridgeIntent(),
            phrases: [
                "Starte \(.applicationName)",
                "Herzfrequenz mit \(.applicationName) senden",
                "Start \(.applicationName)",
            ],
            shortTitle: "Pulsr starten",
            systemImageName: "heart.circle.fill"
        )
        AppShortcut(
            intent: StopPulsrBridgeIntent(),
            phrases: [
                "Stoppe \(.applicationName)",
                "Stop \(.applicationName)",
            ],
            shortTitle: "Pulsr stoppen",
            systemImageName: "stop.circle.fill"
        )
    }
}
