import SwiftUI

struct SettingsView: View {
    let controller: PulsrController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Schnellstart") {
                    Toggle("Automatisch beim Öffnen starten", isOn: binding(\.autoStartOnLaunch))
                    Toggle("Display beim Warten aktiv lassen", isOn: binding(\.keepScreenAwakeWhileWaiting))
                }

                Section {
                    Picker("Apple Health", selection: binding(\.workoutMode)) {
                        Text("Sensor-Modus (verwerfen)").tag(PulsrWorkoutMode.discardSensorOnly)
                        Text("Workout speichern").tag(PulsrWorkoutMode.saveWorkout)
                    }

                    Picker("Watch GPS-Modus", selection: binding(\.locationMode)) {
                        Text("Indoor (Akku sparen)").tag(PulsrLocationMode.indoor)
                        Text("Outdoor (Watch-GPS)").tag(PulsrLocationMode.outdoor)
                    }
                } header: {
                    Text("Apple Watch & Health")
                } footer: {
                    Text("Im Sensor-Modus wird die Watch-Session am Ende verworfen, damit keine doppelten Trainings neben dem iGPSPORT-Sync in Apple Health entstehen.")
                }

                Section {
                    Toggle("Auto-Stopp bei BLE-Trennung", isOn: binding(\.autoStopOnDisconnect))

                    if controller.settings.autoStopOnDisconnect {
                        Picker("Karenzzeit", selection: binding(\.disconnectGraceSeconds)) {
                            Text("1 Minute").tag(60)
                            Text("3 Minuten").tag(180)
                            Text("5 Minuten").tag(300)
                            Text("10 Minuten").tag(600)
                        }
                    }

                    Picker("Signal-Timeout", selection: binding(\.staleHeartRateSeconds)) {
                        Text("10 Sekunden").tag(10)
                        Text("15 Sekunden").tag(15)
                        Text("20 Sekunden").tag(20)
                        Text("30 Sekunden").tag(30)
                    }
                } header: {
                    Text("Stabilität & Auto-Stopp")
                } footer: {
                    Text("Schaltet sich der BSC300T nach der Fahrt ab, beendet Pulsr die Watch-Session nach Ablauf der Karenzzeit automatisch.")
                }

                Section("Herzfrequenz & BLE-Sensor") {
                    Stepper(
                        "Max. Herzfrequenz: \(controller.settings.maxHeartRate) BPM",
                        value: binding(\.maxHeartRate),
                        in: 120...230,
                        step: 1
                    )

                    HStack {
                        Text("BLE-Name")
                        Spacer()
                        TextField("Pulsr HR", text: binding(\.advertisedName))
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Diagnose") {
                    LabeledContent("Bluetooth", value: controller.stateMachine.bluetoothState.rawValue)
                    LabeledContent("HealthKit", value: controller.healthAccessState.rawValue)
                    LabeledContent("Watch Mirroring", value: controller.stateMachine.isMirroringConnected ? "verbunden" : "inaktiv")
                    LabeledContent("Verbundene Empfänger", value: "\(controller.stateMachine.subscribedCentralCount)")
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<PulsrSettings, Value>) -> Binding<Value> {
        Binding(
            get: { controller.settings[keyPath: keyPath] },
            set: { newValue in
                controller.updateSettings { $0[keyPath: keyPath] = newValue }
            }
        )
    }
}
