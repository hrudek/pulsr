import SwiftUI

struct PulsrRootView: View {
    let controller: PulsrController
    @State private var showingSettings = false
    @State private var pulseScale: CGFloat = 1.0

    var body: some View {
        NavigationStack {
            ZStack {
                backgroundGradient
                    .ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        headerBar
                        heroHeartRateCard
                        pipelineCard
                        statusGuidanceBanner
                        permissionCalloutIfNeeded
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 100)
                }
            }
            .safeAreaInset(edge: .bottom) {
                bottomActionBar
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView(controller: controller)
                    .preferredColorScheme(.dark)
            }
        }
        .onAppear {
            controller.markReadyForSimulator()
        }
    }

    private var accentColor: Color {
        guard let zone = controller.currentZone else {
            return controller.stateMachine.isBridgeActive ? Color(red: 0.24, green: 0.78, blue: 0.96) : Color(red: 0.95, green: 0.30, blue: 0.42)
        }
        switch zone.number {
        case 1: return Color(red: 0.42, green: 0.76, blue: 0.98)
        case 2: return Color(red: 0.20, green: 0.84, blue: 0.58)
        case 3: return Color(red: 0.98, green: 0.75, blue: 0.22)
        case 4: return Color(red: 0.99, green: 0.49, blue: 0.20)
        default: return Color(red: 0.97, green: 0.24, blue: 0.36)
        }
    }

    private var backgroundGradient: some View {
        ZStack {
            Color(red: 0.05, green: 0.06, blue: 0.09)
            RadialGradient(
                colors: [accentColor.opacity(controller.stateMachine.isBridgeActive ? 0.24 : 0.12), .clear],
                center: .top,
                startRadius: 20,
                endRadius: 420
            )
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(accentColor.opacity(0.18))
                        .frame(width: 34, height: 34)
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(accentColor)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("PULSR")
                        .font(.system(size: 17, weight: .heavy, design: .rounded))
                        .tracking(1.6)
                        .foregroundStyle(.white)
                    Text(controller.settings.advertisedName)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.55))
                }
            }

            Spacer()

            modePill

            Button {
                showingSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 38, height: 38)
                    .background(.white.opacity(0.08), in: Circle())
            }
            .accessibilityLabel("Einstellungen")
        }
    }

    private var modePill: some View {
        let isSensorOnly = controller.settings.workoutMode == .discardSensorOnly
        return HStack(spacing: 5) {
            Circle()
                .fill(controller.isStreaming ? Color.green : (controller.stateMachine.isBridgeActive ? accentColor : Color.gray))
                .frame(width: 7, height: 7)
            Text(isSensorOnly ? "Sensor" : "Workout")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.white.opacity(0.08), in: Capsule())
    }

    private var heroHeartRateCard: some View {
        VStack(spacing: 16) {
            HStack {
                if let zone = controller.currentZone {
                    HStack(spacing: 6) {
                        Text(zone.code)
                            .font(.caption.weight(.black))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(accentColor.opacity(0.24), in: Capsule())
                            .foregroundStyle(accentColor)
                        Text("\(zone.name) · \(zone.percentOfMax)%")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                } else {
                    Text(controller.stateMachine.isBridgeActive ? "Warte auf Pulssignal…" : "Bereit für deine Fahrt")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.65))
                }

                Spacer()

                if let battery = controller.stateMachine.watchBatteryPercent {
                    Label("\(battery)%", systemImage: "applewatch")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.72))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(.white.opacity(0.07), in: Capsule())
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(accentColor)
                    .scaleEffect(pulseScale)
                    .onChange(of: controller.stateMachine.lastHeartRateAt) { _, _ in
                        withAnimation(.spring(response: 0.18, dampingFraction: 0.45)) {
                            pulseScale = 1.18
                        }
                        withAnimation(.easeOut(duration: 0.25).delay(0.14)) {
                            pulseScale = 1.0
                        }
                    }

                Text(controller.displayedBPM.map(String.init) ?? "––")
                    .font(.system(size: 80, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())

                Text("BPM")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2)

            if controller.heartRateHistory.count >= 2 {
                HeartRateSparkline(values: controller.heartRateHistory, tint: accentColor)
                    .frame(height: 36)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .foregroundStyle(.white.opacity(0.45))
                    Text("Standard BLE HRM · Service 0x180D / 0x2A37")
                        .font(.caption.monospaced())
                        .foregroundStyle(.white.opacity(0.48))
                }
                .padding(.top, 4)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(accentColor.opacity(controller.isStreaming ? 0.45 : 0.16), lineWidth: 1)
                )
        )
    }

    private var pipelineCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("VERBINDUNGS-PIPELINE")
                .font(.caption2.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(.white.opacity(0.5))

            HStack(spacing: 8) {
                PipelineNodeView(
                    icon: "applewatch",
                    title: "Watch",
                    subtitle: watchSubtitle,
                    state: watchNodeState
                )

                PipelineConnector(active: controller.stateMachine.isMirroringConnected)

                PipelineNodeView(
                    icon: "iphone",
                    title: "iPhone",
                    subtitle: phoneSubtitle,
                    state: phoneNodeState
                )

                PipelineConnector(active: controller.stateMachine.subscribedCentralCount > 0)

                PipelineNodeView(
                    icon: "bicycle",
                    title: "BSC300T",
                    subtitle: bikeSubtitle,
                    state: bikeNodeState
                )
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.white.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(.white.opacity(0.08), lineWidth: 1)
                )
        )
    }

    private var watchSubtitle: String {
        switch controller.stateMachine.watchState {
        case .running: return "Aktiv"
        case .starting: return "Startet…"
        case .paused: return "Pausiert"
        case .stopping: return "Stoppt…"
        case .failed: return "Fehler"
        case .idle, .ended: return "Bereit"
        }
    }

    private var watchNodeState: PipelineNodeState {
        if controller.stateMachine.isMirroringConnected && controller.stateMachine.watchState == .running {
            return .active
        }
        if controller.stateMachine.watchState == .starting {
            return .pending
        }
        if controller.stateMachine.watchState == .failed {
            return .warning
        }
        return .inactive
    }

    private var phoneSubtitle: String {
        switch controller.stateMachine.bluetoothState {
        case .poweredOn:
            return controller.stateMachine.isAdvertising ? "Sendet BLE" : "Bereit"
        case .poweredOff:
            return "BT aus"
        case .unauthorized:
            return "Kein Recht"
        case .unsupported:
            return "Kein BLE"
        default:
            return "Initial…"
        }
    }

    private var phoneNodeState: PipelineNodeState {
        switch controller.stateMachine.bluetoothState {
        case .poweredOn:
            return controller.stateMachine.isAdvertising ? .active : .inactive
        case .poweredOff, .unauthorized, .unsupported:
            return .warning
        default:
            return .pending
        }
    }

    private var bikeSubtitle: String {
        let count = controller.stateMachine.subscribedCentralCount
        if count > 0 {
            return count == 1 ? "Verbunden" : "\(count) Geräte"
        }
        if let seconds = controller.disconnectSecondsRemaining {
            return formatCountdown(seconds)
        }
        return controller.stateMachine.isAdvertising ? "Suche…" : "Getrennt"
    }

    private var bikeNodeState: PipelineNodeState {
        if controller.stateMachine.subscribedCentralCount > 0 { return .active }
        if controller.disconnectSecondsRemaining != nil { return .warning }
        if controller.stateMachine.isAdvertising { return .pending }
        return .inactive
    }

    @ViewBuilder
    private var statusGuidanceBanner: some View {
        let banner = guidanceContent
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: banner.icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(banner.tint)
                .frame(width: 24)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(banner.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(banner.detail)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(15)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(banner.tint.opacity(0.13))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(banner.tint.opacity(0.32), lineWidth: 1)
                )
        )
    }

    private var guidanceContent: (icon: String, title: String, detail: String, tint: Color) {
        if let override = controller.statusBannerOverride {
            return ("info.circle.fill", "Hinweis", override, .orange)
        }
        if let error = controller.stateMachine.lastError, !controller.isStreaming {
            return ("exclamationmark.triangle.fill", "Watch-Start prüfen", error, .orange)
        }
        switch controller.pipelineStage {
        case .streaming:
            return (
                "lock.shield.fill",
                "Verbunden – iPhone kann jetzt gesperrt werden",
                "Dein Fahrradcomputer empfängt den Live-Puls stabil im Hintergrund (1 Hz Keep-Alive).",
                Color(red: 0.20, green: 0.84, blue: 0.58)
            )
        case .waitingForBikeComputer:
            return (
                "dot.radiowaves.left.and.right",
                "Bereit zur Kopplung",
                "Wähle auf dem BSC300T den Herzfrequenzsensor „\(controller.settings.advertisedName)“ aus.",
                Color(red: 0.24, green: 0.78, blue: 0.96)
            )
        case .startingWatch:
            return (
                "applewatch.radiowaves.left.and.right",
                "Apple Watch wird gestartet…",
                "BLE-Sensor „\(controller.settings.advertisedName)“ ist bereits sichtbar. Falls die Watch nicht reagiert, öffne Pulsr kurz auf der Watch.",
                Color(red: 0.98, green: 0.75, blue: 0.22)
            )
        case .reconnecting(let seconds):
            let countdown = seconds.map(formatCountdown) ?? "aktiv"
            return (
                "clock.arrow.circlepath",
                "Radcomputer getrennt",
                "Warte auf Wiederverbindung – automatischer Stopp in \(countdown).",
                .orange
            )
        case .bluetoothUnavailable(let state):
            let reason = state == .poweredOff
                ? "Aktiviere Bluetooth in den iPhone-Einstellungen."
                : "Erlaube Pulsr Bluetooth-Zugriff in den iOS-Einstellungen."
            return ("bolt.horizontal.circle.fill", "Bluetooth nicht verfügbar", reason, .red)
        case .idle:
            return (
                "bolt.heart.fill",
                "1-Klick-Start für deine Ausfahrt",
                "Tippe auf Starten: Pulsr aktiviert den BLE-Sensor und startet automatisch deine Apple Watch im akkuschonenden Indoor-Modus.",
                Color.white.opacity(0.75)
            )
        }
    }

    @ViewBuilder
    private var permissionCalloutIfNeeded: some View {
        if controller.healthAccessState == .needsAuthorization {
            HStack(spacing: 12) {
                Image(systemName: "heart.text.square.fill")
                    .font(.title3)
                    .foregroundStyle(.pink)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple Health Zugriff benötigt")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("Erforderlich, um die Apple Watch automatisch zu starten.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.68))
                }
                Spacer()
                Button("Erlauben") {
                    Task { await controller.requestHealthAccess() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.pink)
                .controlSize(.small)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.pink.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(.pink.opacity(0.32), lineWidth: 1)
                    )
            )
        }
    }

    private var bottomActionBar: some View {
        VStack(spacing: 0) {
            Button {
                if controller.stateMachine.isBridgeActive {
                    controller.stopBridge()
                } else {
                    controller.startBridge()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: controller.stateMachine.isBridgeActive ? "stop.fill" : "play.fill")
                        .font(.system(size: 18, weight: .bold))
                    Text(controller.stateMachine.isBridgeActive ? "Übertragung stoppen" : "Herzfrequenz starten")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 58)
                .foregroundStyle(controller.stateMachine.isBridgeActive ? .white : .black)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(controller.stateMachine.isBridgeActive ? Color(red: 0.90, green: 0.22, blue: 0.32) : accentColor)
                )
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .background(.ultraThinMaterial)
    }

    private func formatCountdown(_ seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

private enum PipelineNodeState {
    case active
    case pending
    case warning
    case inactive

    var color: Color {
        switch self {
        case .active: return Color(red: 0.20, green: 0.84, blue: 0.58)
        case .pending: return Color(red: 0.98, green: 0.75, blue: 0.22)
        case .warning: return .orange
        case .inactive: return .white.opacity(0.35)
        }
    }
}

private struct PipelineNodeView: View {
    let icon: String
    let title: String
    let subtitle: String
    let state: PipelineNodeState

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(state.color.opacity(0.16))
                    .frame(width: 42, height: 42)
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(state.color)
            }
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
            Text(subtitle)
                .font(.caption2.weight(.medium))
                .foregroundStyle(state.color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct PipelineConnector: View {
    let active: Bool

    var body: some View {
        Rectangle()
            .fill(active ? Color(red: 0.20, green: 0.84, blue: 0.58) : .white.opacity(0.16))
            .frame(width: 24, height: 2)
            .padding(.bottom, 26)
    }
}

private struct HeartRateSparkline: View {
    let values: [Int]
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            let minVal = Double((values.min() ?? 60) - 4)
            let maxVal = Double((values.max() ?? 180) + 4)
            let range = max(12.0, maxVal - minVal)

            Path { path in
                for (idx, bpm) in values.enumerated() {
                    let x = proxy.size.width * CGFloat(idx) / CGFloat(max(1, values.count - 1))
                    let y = proxy.size.height * (1.0 - CGFloat((Double(bpm) - minVal) / range))
                    if idx == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(
                LinearGradient(colors: [tint.opacity(0.45), tint], startPoint: .leading, endPoint: .trailing),
                style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
            )
        }
    }
}
