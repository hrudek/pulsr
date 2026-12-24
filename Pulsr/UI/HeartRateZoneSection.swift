import SwiftUI

struct HeartRateZoneSection: View {
    let controller: PulsrController

    var body: some View {
        Section {
            Picker("Zonen", selection: zoneMode) {
                Text("Automatisch").tag(HeartRateZoneMode.automatic)
                Text("Manuell").tag(HeartRateZoneMode.manual)
            }
            .pickerStyle(.segmented)

            LabeledContent("Quelle", value: sourceText)
            LabeledContent("Ruhepuls", value: bpmText(settings.healthZoneData.restingHeartRate))
            LabeledContent("Maximalpuls", value: bpmText(settings.effectiveMaxHeartRate))

            if settings.zoneMode == .automatic {
                Toggle("Maximalpuls selbst festlegen", isOn: usesCustomMaxHeartRate)
                if settings.usesCustomMaxHeartRate {
                    Stepper("\(settings.maxHeartRate) BPM", value: maxHeartRate, in: 120...230)
                }
            }

            ForEach(profile.zones, id: \.number) { zone in
                if settings.zoneMode == .manual, zone.number > 1 {
                    Stepper(value: manualLowerBound(zone.number - 2), in: manualRange(zone.number - 2)) {
                        VStack(alignment: .leading) {
                            Text(title(zone))
                            Text(zone.rangeText).foregroundStyle(.secondary)
                        }
                        .monospacedDigit()
                    }
                } else {
                    LabeledContent(title(zone), value: zone.rangeText)
                        .monospacedDigit()
                }
            }

            if settings.zoneMode == .manual {
                Button("Automatische Werte übernehmen") {
                    controller.updateSettings { $0.manualZoneLowerBounds = $0.automaticZoneProfile.lowerBounds }
                }
            }
        } header: {
            Text("Herzfrequenzzonen")
        } footer: {
            Text("Automatisch nutzt zuerst deine eigenen Zonen aus Apple Health, dann Ruhepuls und höchste Pulswerte der letzten Wochen. Die Zonen gelten auch auf der Apple Watch.")
        }
    }

    private var settings: PulsrSettings { controller.settings }
    private var profile: HeartRateZoneProfile { settings.activeZoneProfile }

    private var sourceText: String {
        switch profile.source {
        case .manual: "Manuell"
        case .appleUser: "Apple Health (eigene Zonen)"
        case .heartRateReserve: "Ruhe- und Maximalpuls"
        case .appleSystem: "Apple Health (Standard)"
        case .maxHeartRate:
            settings.usesCustomMaxHeartRate
                ? "% vom Maximalpuls"
                : "Standard (max. \(settings.maxHeartRate) BPM)"
        }
    }

    private func bpmText(_ bpm: Int?) -> String {
        bpm.map { "\($0) BPM" } ?? "Keine Daten"
    }

    private func title(_ zone: HeartRateZone) -> String {
        "\(zone.code) · \(zone.name)"
    }

    private var zoneMode: Binding<HeartRateZoneMode> {
        Binding(
            get: { settings.zoneMode },
            set: { mode in
                controller.updateSettings {
                    if mode == .manual, $0.manualZoneLowerBounds.isEmpty {
                        $0.manualZoneLowerBounds = $0.automaticZoneProfile.lowerBounds
                    }
                    $0.zoneMode = mode
                }
            }
        )
    }

    private var usesCustomMaxHeartRate: Binding<Bool> {
        Binding(
            get: { settings.usesCustomMaxHeartRate },
            set: { isCustom in
                controller.updateSettings {
                    if isCustom, let observed = $0.healthZoneData.observedMaxHeartRate {
                        $0.maxHeartRate = observed
                    } else if !isCustom {
                        $0.maxHeartRate = PulsrConstants.defaultMaxHeartRate
                    }
                    $0.usesCustomMaxHeartRate = isCustom
                }
            }
        )
    }

    private var maxHeartRate: Binding<Int> {
        Binding(
            get: { settings.maxHeartRate },
            set: { value in controller.updateSettings { $0.maxHeartRate = value } }
        )
    }

    private func manualLowerBound(_ index: Int) -> Binding<Int> {
        Binding(
            get: { profile.lowerBounds[index] },
            set: { value in controller.updateSettings { $0.manualZoneLowerBounds[index] = value } }
        )
    }

    private func manualRange(_ index: Int) -> ClosedRange<Int> {
        let bounds = profile.lowerBounds
        let lower = index == 0 ? HeartRateZoneProfile.plausibleBounds.lowerBound : bounds[index - 1] + 1
        let upper = index == bounds.count - 1 ? HeartRateZoneProfile.plausibleBounds.upperBound : bounds[index + 1] - 1
        return lower...upper
    }
}
