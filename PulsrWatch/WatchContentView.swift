import SwiftUI

struct WatchContentView: View {
    let controller: WatchWorkoutController

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(statusLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text(controller.settings.workoutMode == .discardSensorOnly ? "Sensor" : "Health")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.white.opacity(0.12), in: Capsule())
            }

            Spacer(minLength: 2)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(accentColor)

                Text(controller.currentBPM.map(String.init) ?? "––")
                    .font(.system(size: 52, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
            }

            if let zone = controller.currentZone {
                Text("\(zone.code) · \(zone.name)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(accentColor)
            } else if let error = controller.lastError {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            } else {
                Text(controller.isRunning ? "Messe Puls…" : "Pulsr HR Bridge")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Button {
                Task {
                    if controller.isRunning {
                        await controller.stop()
                    } else {
                        await controller.startLocally()
                    }
                }
            } label: {
                Label(
                    controller.isRunning ? "Stopp" : "Start",
                    systemImage: controller.isRunning ? "stop.fill" : "play.fill"
                )
                .font(.headline)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(controller.isRunning ? .red : accentColor)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
    }

    private var accentColor: Color {
        guard let zone = controller.currentZone else {
            return Color(red: 0.96, green: 0.28, blue: 0.42)
        }
        switch zone.number {
        case 1: return Color(red: 0.42, green: 0.76, blue: 0.98)
        case 2: return Color(red: 0.20, green: 0.84, blue: 0.58)
        case 3: return Color(red: 0.98, green: 0.75, blue: 0.22)
        case 4: return Color(red: 0.99, green: 0.49, blue: 0.20)
        default: return Color(red: 0.97, green: 0.24, blue: 0.36)
        }
    }

    private var statusColor: Color {
        if controller.isRunning && controller.isMirroringActive { return .green }
        if controller.isRunning { return .orange }
        return .gray
    }

    private var statusLabel: String {
        if controller.isRunning && controller.isMirroringActive { return "iPhone live" }
        if controller.isRunning { return "Verbinde…" }
        return "Bereit"
    }
}
