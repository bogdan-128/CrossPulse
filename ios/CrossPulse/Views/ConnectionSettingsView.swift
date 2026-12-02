import CoreBluetooth
import SwiftUI

struct ConnectionSettingsView: View {
    @Bindable var coordinator: CrossPulseCoordinator

    var body: some View {
        let ble = coordinator.bleManager

        NavigationStack {
            List {
                bluetoothSection
                discoveredWatchesSection(ble: ble)
                gattCharacteristicsSection(ble: ble)
                healthSyncSection
                protocolInfoSection
            }
            .navigationTitle("Watch & Sync")
        }
    }

    private var bluetoothSection: some View {
        @Bindable var ble = coordinator.bleManager

        return Section("Bluetooth & Watch Connection") {
            LabeledContent("Bluetooth Radio") {
                Text(ble.bluetoothState.title)
                    .foregroundStyle(ble.bluetoothState.isReady ? .green : .orange)
            }

            LabeledContent("Status") {
                Text(ble.connectionStatus.label)
                    .foregroundStyle(ble.connectionStatus.isConnected ? .green : .secondary)
            }

            if ble.connectionStatus.isConnected {
                Button(role: .destructive) {
                    ble.disconnect()
                } label: {
                    Label(
                        ble.isSimulatingWatch ? "Stop Watch Simulation" : "Disconnect Watch",
                        systemImage: "xmark.circle"
                    )
                }
            } else {
                if ble.connectionStatus == .scanning {
                    Button {
                        ble.stopScanning()
                    } label: {
                        HStack {
                            Label("Stop Scanning", systemImage: "stop.circle")
                            Spacer()
                            ProgressView()
                        }
                    }
                } else {
                    Button {
                        ble.startScanning()
                    } label: {
                        Label("Scan for Wear OS Watch", systemImage: "dot.radiowaves.left.and.right")
                    }
                    .disabled(!ble.bluetoothState.isReady)
                }

                Button {
                    ble.startDemoStream()
                } label: {
                    Label("Simulate Wear OS Watch (Demo)", systemImage: "play.circle")
                }
            }

            Toggle("Filter by CrossPulse Service (FFE0)", isOn: $ble.filterByCrossPulseService)
            Toggle("Auto-Connect on Discovery", isOn: $ble.autoConnectToCrossPulse)

            if ble.bluetoothState == .unsupported {
                Text("CoreBluetooth is unavailable on iOS Simulator. Use \"Simulate Wear OS Watch\" above to test live heart rate, step delta, and workout syncing into Apple Health.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func discoveredWatchesSection(ble: BLEWatchManager) -> some View {
        Section("Discovered BLE Devices") {
            if ble.discoveredWatches.isEmpty {
                Text(
                    ble.connectionStatus == .scanning
                        ? "Listening for CrossPulse peripherals…"
                        : "Tap \"Scan for Wear OS Watch\" to discover nearby watches."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            } else {
                ForEach(ble.discoveredWatches) { watch in
                    Button {
                        if !ble.isSimulatingWatch {
                            ble.connect(to: watch)
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(watch.name)
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if watch.advertisesCrossPulseService {
                                        Text("FFE0")
                                            .font(.caption2.weight(.bold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color.green.opacity(0.16)))
                                            .foregroundStyle(.green)
                                    }
                                }
                                Text(watch.id.uuidString)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer()

                            VStack(alignment: .trailing, spacing: 2) {
                                Text("\(watch.rssi) dBm")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text(watch.signalQualityLabel)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(ble.connectedWatchID == watch.id)
                }
            }
        }
    }

    private func gattCharacteristicsSection(ble: BLEWatchManager) -> some View {
        Section("GATT Telemetry Channels") {
            characteristicRow(
                title: "Heart Rate (FFE1)",
                detail: "32-bit LE Int (BPM)",
                active: ble.subscriptions.heartRateSubscribed
            )
            characteristicRow(
                title: "Step Count (FFE2)",
                detail: "32-bit LE Int (Delta Synced)",
                active: ble.subscriptions.stepCountSubscribed
            )
            characteristicRow(
                title: "Workout Telemetry (FFE3)",
                detail: "UTF-8 \"TYPE:SECONDS\"",
                active: ble.subscriptions.workoutSubscribed
            )
            characteristicRow(
                title: "Sleep State (FFE6)",
                detail: "5-byte status and LE Unix timestamp",
                active: ble.subscriptions.sleepStateSubscribed
            )
            characteristicRow(
                title: "HRV Context (FFE5)",
                detail: "6-byte LE RMSSD in milliseconds",
                active: ble.subscriptions.hrvSubscribed
            )

            LabeledContent("Packets Received") {
                Text("\(ble.packetsReceivedCount)")
                    .monospacedDigit()
            }
        }
    }

    private var healthSyncSection: some View {
        Section("Apple Health Bridge") {
            LabeledContent("Authorization") {
                Text(coordinator.healthManager.authorizationState.label)
                    .foregroundStyle(coordinator.healthManager.authorizationState == .authorized ? .green : .orange)
            }

            Toggle("Auto-Sync Watch Data to Health", isOn: $coordinator.autoSyncToHealth)

            Button {
                Task {
                    await coordinator.connectAppleHealth()
                }
            } label: {
                Label("Request / Verify Health Permissions", systemImage: "heart.text.square")
            }

            LabeledContent("HR Samples Pushed") {
                Text("\(coordinator.totalSyncedHeartRateCount)")
                    .monospacedDigit()
            }

            LabeledContent("Session Steps Pushed") {
                Text("\(coordinator.sessionSyncedSteps)")
                    .monospacedDigit()
            }

            LabeledContent("Workouts Saved") {
                Text("\(coordinator.totalSyncedWorkoutCount)")
                    .monospacedDigit()
            }
        }
    }

    private var protocolInfoSection: some View {
        Section("Wear OS GATT Protocol") {
            LabeledContent("Service UUID", value: "0000FFE0")
            LabeledContent("Heart Rate", value: "0000FFE1 (Int32 LE)")
            LabeledContent("Step Count", value: "0000FFE2 (Int32 LE)")
            LabeledContent("Workout", value: "0000FFE3 (UTF-8)")
            LabeledContent("HRV", value: "0000FFE5 (6-byte LE RMSSD)")
            LabeledContent("Sleep State", value: "0000FFE6 (5-byte LE)")
        }
        .font(.caption)
    }

    private func characteristicRow(title: String, detail: String, active: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: active ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(active ? .green : .secondary)
        }
    }
}
