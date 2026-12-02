import Charts
import SwiftUI

struct LiveDashboardView: View {
    @Bindable var coordinator: CrossPulseCoordinator
    var onSelectWatchTab: () -> Void
    var onSelectHealthTab: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    statusBannerRow
                    heartRateHeroCard
                    metricsGrid
                    SleepCard(sleepState: coordinator.latestSleepState)
                    StressContextCard(hrvReading: coordinator.latestHRVReading)
                    quickActionsCard
                    recentActivityCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("CrossPulse")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            await coordinator.refreshAppleHealth()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Refresh Apple Health")
                }
            }
        }
    }

    private var statusBannerRow: some View {
        HStack(spacing: 10) {
            Button(action: onSelectWatchTab) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(watchStatusColor)
                        .frame(width: 9, height: 9)
                    Text(coordinator.bleManager.connectionStatus.label)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if let rssi = coordinator.bleManager.connectedRSSI {
                        Text("\(rssi) dBm")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .crossPulseCard(cornerRadius: 14, tint: watchStatusColor)
            }
            .buttonStyle(.plain)

            Button {
                if coordinator.healthManager.authorizationState == .authorized {
                    onSelectHealthTab()
                } else {
                    Task {
                        await coordinator.connectAppleHealth()
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "heart.fill")
                        .font(.caption)
                        .foregroundStyle(healthStatusColor)
                    Text(healthStatusShortLabel)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .crossPulseCard(cornerRadius: 14, tint: healthStatusColor)
            }
            .buttonStyle(.plain)
        }
    }

    private var heartRateHeroCard: some View {
        let displayBPM = coordinator.liveHeartRateBPM ?? coordinator.healthManager.summary.latestHeartRateBPM
        let displayDate = coordinator.liveHeartRateDate ?? coordinator.healthManager.summary.latestHeartRateDate
        let isLiveWatchReading = coordinator.liveHeartRateBPM != nil
        let chartData = coordinator.liveHeartRateHistory.isEmpty
            ? coordinator.healthManager.summary.recentHeartRates.suffix(20).map { $0 }
            : coordinator.liveHeartRateHistory

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                Label("Heart Rate", systemImage: "heart.fill")
                    .font(.headline)
                    .foregroundStyle(.red)

                Spacer()

                Text(isLiveWatchReading ? "Live Watch (FFE1)" : "Apple Health")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(isLiveWatchReading ? Color.red.opacity(0.15) : Color.secondary.opacity(0.15))
                    )
                    .foregroundStyle(isLiveWatchReading ? .red : .secondary)
            }

            HStack(alignment: .lastTextBaseline, spacing: 8) {
                if let displayBPM {
                    Text("\(displayBPM)")
                        .font(.system(size: 52, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("BPM")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                } else {
                    Text("--")
                        .font(.system(size: 52, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text("BPM")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "waveform.path.ecg")
                    .font(.title)
                    .foregroundStyle(.red.opacity(isLiveWatchReading ? 0.95 : 0.45))
                    .symbolEffect(.pulse, isActive: isLiveWatchReading)
            }

            if !chartData.isEmpty {
                Chart(chartData) { point in
                    AreaMark(
                        x: .value("Time", point.timestamp),
                        y: .value("BPM", point.bpm)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.red.opacity(0.28), .red.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)

                    LineMark(
                        x: .value("Time", point.timestamp),
                        y: .value("BPM", point.bpm)
                    )
                    .foregroundStyle(.red)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .interpolationMethod(.catmullRom)
                }
                .chartXAxis(.hidden)
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 92)
            } else {
                Text("Connect your Wear OS watch or enable Apple Health to view live heart rate trends.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            }

            if let displayDate {
                HStack {
                    Text("Updated \(displayDate, style: .relative) ago")
                    Spacer()
                    if coordinator.totalSyncedHeartRateCount > 0 {
                        Text("\(coordinator.totalSyncedHeartRateCount) synced")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .crossPulseCard(tint: .red)
    }

    private var metricsGrid: some View {
        HStack(spacing: 12) {
            stepsCard
            workoutCard
        }
    }

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Steps Today", systemImage: "figure.walk")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.green)

            Text("\(coordinator.healthManager.summary.todaySteps.formatted())")
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            VStack(alignment: .leading, spacing: 2) {
                if coordinator.sessionSyncedSteps > 0 {
                    Text("+\(coordinator.sessionSyncedSteps) from watch")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                }
                if let watchSteps = coordinator.watchStepCount {
                    Text("Watch counter: \(watchSteps.formatted())")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Apple Health total")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
        .padding(16)
        .crossPulseCard(tint: .green)
    }

    private var workoutCard: some View {
        let workout = coordinator.liveWorkout

        return VStack(alignment: .leading, spacing: 10) {
            Label("Workout", systemImage: workout.type.systemImageName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(workout.isActive ? .orange : .blue)

            Text(workout.type.displayName)
                .font(.title3.weight(.bold))
                .lineLimit(1)

            if workout.isActive {
                Text(workout.formattedDuration)
                    .font(.title2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.orange)
                Text("~\(Int(workout.estimatedActiveCalories.rounded())) kcal")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Waiting for watch")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("\(coordinator.healthManager.summary.recentWorkouts.count) saved in Health")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
        .padding(16)
        .crossPulseCard(tint: workout.isActive ? .orange : .blue)
    }

    private var quickActionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Controls")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                if coordinator.bleManager.connectionStatus.isConnected {
                    Button(role: .destructive) {
                        coordinator.bleManager.disconnect()
                    } label: {
                        Label("Disconnect", systemImage: "xmark.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                } else {
                    Button {
                        if coordinator.bleManager.bluetoothState.isReady {
                            coordinator.bleManager.startScanning()
                            onSelectWatchTab()
                        } else {
                            onSelectWatchTab()
                        }
                    } label: {
                        Label("Scan Watch", systemImage: "dot.radiowaves.left.and.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }

                Button {
                    if coordinator.bleManager.isSimulatingWatch {
                        coordinator.bleManager.stopDemoStream()
                    } else {
                        coordinator.bleManager.startDemoStream()
                    }
                } label: {
                    Label(
                        coordinator.bleManager.isSimulatingWatch ? "Stop Demo" : "Simulate",
                        systemImage: coordinator.bleManager.isSimulatingWatch ? "stop.fill" : "play.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(coordinator.bleManager.isSimulatingWatch ? .orange : .accentColor)
            }

            if coordinator.healthManager.authorizationState != .authorized {
                Button {
                    Task {
                        await coordinator.connectAppleHealth()
                    }
                } label: {
                    Label("Connect Apple Health", systemImage: "heart.text.square.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.pink)
            } else {
                Button {
                    Task {
                        await coordinator.forceSyncCurrentSnapshot()
                    }
                } label: {
                    Label("Sync Snapshot to Apple Health", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .crossPulseCard()
    }

    private var recentActivityCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Recent Activity")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("See All", action: onSelectHealthTab)
                    .font(.caption.weight(.semibold))
            }

            if coordinator.syncLogs.isEmpty {
                Text("No watch or Apple Health sync events yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ForEach(coordinator.syncLogs.prefix(4)) { entry in
                    HStack(alignment: .top, spacing: 8) {
                        Text(entry.kind.rawValue)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(logColor(for: entry.kind).opacity(0.16)))
                            .foregroundStyle(logColor(for: entry.kind))

                        Text(entry.message)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Text(entry.timestamp, format: .dateTime.hour().minute().second())
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(16)
        .crossPulseCard()
    }

    private var watchStatusColor: Color {
        switch coordinator.bleManager.connectionStatus {
        case .connected:
            return .green
        case .scanning, .connecting:
            return .orange
        case .disconnected:
            return .secondary
        case .failed:
            return .red
        }
    }

    private var healthStatusColor: Color {
        switch coordinator.healthManager.authorizationState {
        case .authorized:
            return .pink
        case .notDetermined:
            return .orange
        case .denied, .unavailable:
            return .secondary
        }
    }

    private var healthStatusShortLabel: String {
        switch coordinator.healthManager.authorizationState {
        case .authorized:
            return "Health OK"
        case .notDetermined:
            return "Link Health"
        case .denied:
            return "Health Denied"
        case .unavailable:
            return "No Health"
        }
    }

    private func logColor(for kind: SyncLogEntry.Kind) -> Color {
        switch kind {
        case .ble:
            return .blue
        case .healthKit:
            return .pink
        case .workout:
            return .orange
        case .sleep:
            return .indigo
        case .hrv:
            return .purple
        case .error:
            return .red
        }
    }
}

private struct SleepCard: View {
    let sleepState: SleepStateTelemetry?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Sleep", systemImage: sleepState?.status.systemImageName ?? "bed.double.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.indigo)

            healthMetric(
                title: "Status",
                value: sleepState?.status.displayName ?? "Waiting",
                detail: sleepState.map {
                    $0.stateChangedAt.formatted(date: .abbreviated, time: .shortened)
                } ?? "No watch state yet",
                color: .indigo
            )
        }
        .padding(16)
        .crossPulseCard(tint: .indigo)
    }

    private func healthMetric(
        title: String,
        value: String,
        detail: String,
        color: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
            Text(value)
                .font(.title3.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StressContextCard: View {
    let hrvReading: HRVReadingTelemetry?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Stress Context", systemImage: "waveform.path.ecg")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.purple)

            VStack(alignment: .leading, spacing: 5) {
                Text(hrvReading?.formattedRMSSD ?? "No HRV")
                    .font(.title3.weight(.bold))
                Text(
                    hrvReading.map {
                        "RMSSD • \($0.sampleDate.formatted(date: .abbreviated, time: .shortened))"
                    } ?? "The watch is not sending an HRV reading"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Text("HRV/RMSSD is context only, not a medical stress score.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .crossPulseCard(tint: .purple)
    }
}
