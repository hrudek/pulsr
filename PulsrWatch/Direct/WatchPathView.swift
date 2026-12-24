import SwiftUI

/// Lets the user choose how the Watch sends heart rate to the bike computer.
struct WatchPathView: View {
    @Bindable var controller: WatchWorkoutController

    var body: some View {
        List {
            Section {
                ForEach(HeartRatePath.allCases, id: \.self) { path in
                    Button {
                        controller.chosenPath = path
                    } label: {
                        HStack {
                            Label {
                                VStack(alignment: .leading) {
                                    Text(path.title)
                                    Text(path.explanation)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: path.symbolName)
                            }
                            Spacer()
                            if controller.chosenPath == path {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    .accessibilityAddTraits(controller.chosenPath == path ? .isSelected : [])
                }
            } footer: {
                if let active = controller.route.active {
                    Text("Aktiv: \(active.title). Eine Änderung gilt ab dem nächsten Start.")
                }
            }
        }
        .navigationTitle("Übertragung")
    }
}

extension HeartRatePath {
    var title: String {
        switch self {
        case .viaPhone: "Über iPhone"
        case .direct: "Direkt"
        }
    }

    var explanation: String {
        switch self {
        case .viaPhone: "Das iPhone sendet an den Radcomputer."
        case .direct: "Die Uhr sendet selbst, ohne iPhone. Experimentell."
        }
    }

    var symbolName: String {
        switch self {
        case .viaPhone: "iphone"
        case .direct: "antenna.radiowaves.left.and.right"
        }
    }
}

extension DirectBroadcastPhase {
    var isConnected: Bool {
        if case .connected = self { true } else { false }
    }

    var label: String {
        switch self {
        case .idle, .preparing: "Startet…"
        case .bluetoothOff: "Bluetooth aus"
        case .searching: "Sucht Radcomputer"
        case .connected: "Verbunden"
        case .failed: "Fehler"
        }
    }
}

extension DirectBroadcastFailure {
    var explanation: String {
        switch self {
        case .peripheralRoleUnavailable: "von watchOS nicht erlaubt"
        case .bluetoothUnsupported: "Bluetooth nicht unterstützt"
        case .bluetoothUnauthorized: "Bluetooth-Zugriff fehlt"
        case .serviceRejected: "Pulsdienst abgelehnt"
        case .advertisingRejected: "Senden abgelehnt"
        case .timedOut: "Bluetooth antwortet nicht"
        }
    }
}
