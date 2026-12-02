import Charts
import SwiftUI

struct HealthHistoryView: View {
    @Bindable var coordinator: CrossPulseCoordinator

    var body: some View {
        NavigationStack {
            List {
                if coordinator.healthManager.authorizationState != .authorized {
                    authorizationSection
                }

                todaySummarySection
                watchTelemetrySection
                heartRateHistorySection
                workoutsSection
                syncLogSection
            }
            .navigationTitle("Apple Health")
            .refreshable {
                await coordinator.refreshAppleHealth()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if coordinator.healthManager.isRefreshing {
                        ProgressView()
                    } else {
                        Button {
                            Task {
                                await coordinator.refreshAppleHealth()
                            }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
            }
        }
    }

    private var authorizationSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label("Apple Health Integration", systemImage: "heart.text.square.fill")
                    .font(.headline)
                    .foregroundStyle(.pink)

                Text("Grant read and write access so CrossPulse can push heart rate, step counts, and completed workouts from your Wear OS watch into Apple Health and display your history here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Button {
                    Task {
                        await coordinator.connectAppleHealth()
                    }
                } label: {
                    Text(
                        coordinator.healthManager.authorizationState == .denied
                            ? "Re-check Apple Health Access"
                            : "Authorize Apple Health"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.pink)

                if coordinator.healthManager.authorizationState == .denied {
                    Text("If previously denied, enable permissions in Settings → Privacy & Security → Health → CrossPulse.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var todaySummarySection: some View {
        let summary = coordinator.healthManager.summary

        return Section("Today in Apple Health") {
            LabeledContent {
                Text("\(summary.todaySteps.formatted()) steps")
                    .fontWeight(.semibold)
                    .monospacedDigit()
            } label: {
                Label("Steps", systemImage: "figure.walk")
                    .foregroundStyle(.green)
            }

            LabeledContent {
                Text("\(Int(summary.todayActiveEnergyKcal.rounded())) kcal")
                    .fontWeight(.semibold)
                    .monospacedDigit()
            } label: {
                Label("Active Energy", systemImage: "flame.fill")
                    .foregroundStyle(.orange)
            }

            LabeledContent {
                if let latest = summary.latestHeartRateBPM {
                    Text("\(latest) BPM")
                        .fontWeight(.semibold)
                        .monospacedDigit()
                } else {
                    Text("--")
                        .foregroundStyle(.secondary)
                }
            } label: {
                Label("Latest Heart Rate", systemImage: "heart.fill")
                    .foregroundStyle(.red)
            }

            if let avg = summary.averageHeartRateToday {
                LabeledContent {
                    Text("\(avg) BPM")
                        .fontWeight(.semibold)
                        .monospacedDigit()
                } label: {
                    Label("Today's Average HR", systemImage: "waveform.path.ecg")
                        .foregroundStyle(.pink)
                }
            }

            if let lastRefreshed = summary.lastRefreshed {
                Text("Synced with HealthKit \(lastRefreshed, style: .relative) ago")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var watchTelemetrySection: some View {
        Section("Wear OS Health Data") {
            if let sleep = coordinator.latestSleepState {
                LabeledContent {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(sleep.status.displayName)
                            .fontWeight(.semibold)
                        Text(sleep.stateChangedAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } label: {
                    Label("Sleep State", systemImage: sleep.status.systemImageName)
                        .foregroundStyle(.indigo)
                }
                Text("The watch reports high-level asleep/awake state only; detailed sleep sessions and stages are not available from its current Wear OS API.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("No sleep state received from the watch yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let hrv = coordinator.latestHRVReading {
                LabeledContent {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(hrv.formattedRMSSD)
                            .fontWeight(.semibold)
                        Text(hrv.sampleDate, format: .dateTime.month(.abbreviated).day().hour().minute())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } label: {
                    Label("HRV (RMSSD)", systemImage: "waveform.path.ecg")
                        .foregroundStyle(.purple)
                }
                Text("RMSSD is shown as context and is not a stress diagnosis.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("No recent HRV reading received from the watch.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var heartRateHistorySection: some View {
        let samples = coordinator.healthManager.summary.recentHeartRates

        return Section("Recent Heart Rate Samples") {
            if samples.isEmpty {
                ContentUnavailableView(
                    "No Heart Rate Samples",
                    systemImage: "heart.slash",
                    description: Text("Connect your Wear OS watch or simulate telemetry to push heart rate samples to Apple Health.")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } else {
                Chart(samples) { point in
                    LineMark(
                        x: .value("Time", point.timestamp),
                        y: .value("BPM", point.bpm)
                    )
                    .foregroundStyle(.red)
                    .interpolationMethod(.catmullRom)

                    PointMark(
                        x: .value("Time", point.timestamp),
                        y: .value("BPM", point.bpm)
                    )
                    .foregroundStyle(.red)
                    .symbolSize(24)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 180)
                .padding(.vertical, 8)

                ForEach(samples.suffix(6).reversed()) { sample in
                    HStack {
                        Text("\(sample.bpm) BPM")
                            .font(.body.weight(.semibold).monospacedDigit())
                        Spacer()
                        Text(sample.timestamp, format: .dateTime.month(.abbreviated).day().hour().minute())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var workoutsSection: some View {
        let workouts = coordinator.healthManager.summary.recentWorkouts

        return Section("Workouts in Apple Health") {
            if workouts.isEmpty {
                ContentUnavailableView(
                    "No Saved Workouts",
                    systemImage: "figure.run",
                    description: Text("Workouts tracked on your Wear OS watch automatically save here when finished.")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } else {
                ForEach(workouts) { workout in
                    HStack(spacing: 12) {
                        Image(systemName: workout.systemImageName)
                            .font(.title3)
                            .foregroundStyle(.orange)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.orange.opacity(0.14)))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(workout.title)
                                .font(.body.weight(.semibold))
                            Text("\(workout.sourceName) • \(workout.startDate, format: .dateTime.month(.abbreviated).day().hour().minute())")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text(workout.formattedDuration)
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                            if let kcal = workout.activeCalories {
                                Text("\(Int(kcal.rounded())) kcal")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var syncLogSection: some View {
        Section {
            if coordinator.syncLogs.isEmpty {
                Text("No sync events recorded yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(coordinator.syncLogs.prefix(20)) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(entry.kind.rawValue)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(entry.timestamp, format: .dateTime.hour().minute().second())
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text(entry.message)
                            .font(.caption)
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            HStack {
                Text("Sync Log")
                Spacer()
                if !coordinator.syncLogs.isEmpty {
                    Button("Clear") {
                        coordinator.clearLogs()
                    }
                    .font(.caption)
                }
            }
        }
    }
}
