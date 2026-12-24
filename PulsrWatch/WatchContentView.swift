import SwiftUI

struct WatchContentView: View {
    let controller: WatchWorkoutController
    @State private var isChoosingPath = false

    var body: some View {
        VStack(spacing: 4) {
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }
            }
            .frame(maxHeight: .infinity)
            startStopButton
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 8)
        .ignoresSafeArea(edges: .bottom)
        .sheet(isPresented: $isChoosingPath) {
            WatchPathView(controller: controller)
        }
    }

    private var content: some View {
        VStack(spacing: 5) {
            Button {
                isChoosingPath = true
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                    Text("\(displayedPath.title) · \(statusLabel)")
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                }
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Übertragungsweg ändern")

            Spacer(minLength: 0)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(accentColor)

                Text(controller.currentBPM.map(String.init) ?? "––")
                    .font(.system(size: 46, weight: .heavy, design: .rounded))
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
            } else if notice == nil {
                Text(controller.isRunning ? "Messe Puls…" : workoutModeLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let notice {
                Text(notice)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let diagnostics {
                Text(diagnostics)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
    }

    private var startStopButton: some View {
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
            .lineLimit(1)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(controller.isRunning ? .red : accentColor)
        .disabled(controller.state == .stopping)
    }

    private var accentColor: Color {
        guard let zone = controller.currentZone else {
            return Color(red: 0.96, green: 0.28, blue: 0.42)
        }
        switch zone.level {
        case 1: return Color(red: 0.42, green: 0.76, blue: 0.98)
        case 2: return Color(red: 0.20, green: 0.84, blue: 0.58)
        case 3: return Color(red: 0.98, green: 0.75, blue: 0.22)
        case 4: return Color(red: 0.99, green: 0.49, blue: 0.20)
        default: return Color(red: 0.97, green: 0.24, blue: 0.36)
        }
    }

    private var workoutModeLabel: String {
        controller.settings.workoutMode == .discardSensorOnly ? "Nur Sensor" : "Speichert in Health"
    }

    private var displayedPath: HeartRatePath {
        controller.route.active ?? controller.chosenPath
    }

    private var directPhase: DirectBroadcastPhase? {
        controller.isRunning && controller.route.active == .direct ? controller.directStatus?.phase ?? .preparing : nil
    }

    private var notice: String? {
        if let reason = controller.route.fallbackReason {
            return "Direkt nicht möglich: \(reason.explanation)"
        }
        if controller.stoppedAfterDisconnect { return "Beendet: Radcomputer getrennt." }
        return nil
    }

    private var diagnostics: String? {
        guard directPhase != nil || controller.route.fallbackReason != nil else { return nil }
        return controller.directStatus?.diagnostics
    }

    private var statusColor: Color {
        if let directPhase { return directPhase.isConnected ? .green : .orange }
        if controller.isRunning && controller.isMirroringActive { return .green }
        if controller.isRunning { return .orange }
        return .gray
    }

    private var statusLabel: String {
        if let directPhase { return directPhase.label }
        if controller.isRunning && controller.isMirroringActive { return "Live" }
        if controller.isRunning { return "Verbinde…" }
        return "Bereit"
    }
}
