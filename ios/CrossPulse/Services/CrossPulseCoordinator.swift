import Foundation
import Observation

@Observable
final class CrossPulseCoordinator {
    let bleManager: BLEWatchManager
    let healthManager: HealthKitManager

    private(set) var liveHeartRateBPM: Int?
    private(set) var liveHeartRateDate: Date?
    private(set) var watchStepCount: Int?
    private(set) var sessionSyncedSteps = 0
    private(set) var liveWorkout: WorkoutTelemetry = .idle
    private(set) var latestSleepState: SleepStateTelemetry?
    private(set) var latestHRVReading: HRVReadingTelemetry?
    private(set) var liveHeartRateHistory: [HeartRateSamplePoint] = []
    private(set) var syncLogs: [SyncLogEntry] = []
    private(set) var totalSyncedHeartRateCount = 0
    private(set) var totalSyncedWorkoutCount = 0

    var autoSyncToHealth = true

    private var lastWatchStepBaseline: Int?
    private var lastStepSampleTimestamp: Date?
    private var lastSavedHeartRateDate: Date?
    private var lastSavedHeartRateBPM: Int?
    private var lastHealthRefreshDate: Date?
    private var lastLoggedSleepStateDate: Date?
    private var lastLoggedHRVSampleDate: Date?
    private var activeSleepStartDate: Date?
    private var lastSavedSleepStartDate: Date?

    private var activeWorkoutDraft: ActiveWorkoutDraft?

    private struct ActiveWorkoutDraft {
        let type: WorkoutType
        let startDate: Date
        var lastUpdated: Date
        var maxDurationSeconds: Int
        var heartRates: [HeartRateSamplePoint]
        var accumulatedSteps: Int
    }

    init(
        bleManager: BLEWatchManager = BLEWatchManager(),
        healthManager: HealthKitManager = HealthKitManager()
    ) {
        self.bleManager = bleManager
        self.healthManager = healthManager
        wireCallbacks()
    }

    func bootstrap() async {
        await healthManager.checkAuthorizationStatus()
        if healthManager.authorizationState == .authorized {
            await healthManager.refreshHealthData()
        }
    }

    func connectAppleHealth() async {
        let granted = await healthManager.requestAuthorization()
        if granted {
            appendLog(.healthKit, "Apple Health authorization granted")
        } else {
            appendLog(.error, healthManager.lastSyncError ?? "Apple Health authorization was not granted")
        }
    }

    func refreshAppleHealth() async {
        await healthManager.checkAuthorizationStatus()
        await healthManager.refreshHealthData()
        lastHealthRefreshDate = Date()
        appendLog(.healthKit, "Refreshed Apple Health summary (\(healthManager.summary.todaySteps) steps today)")
    }

    func forceSyncCurrentSnapshot() async {
        guard healthManager.authorizationState == .authorized else {
            appendLog(.error, "Authorize Apple Health first before syncing")
            return
        }
        let deviceName = bleManager.connectionStatus.connectedDeviceName ?? "CrossPulse Watch"
        if let bpm = liveHeartRateBPM {
            let saved = await healthManager.saveHeartRate(bpm, date: liveHeartRateDate ?? Date(), deviceName: deviceName)
            if saved {
                totalSyncedHeartRateCount += 1
                lastSavedHeartRateDate = Date()
                lastSavedHeartRateBPM = bpm
                appendLog(.healthKit, "Manually synced Heart Rate \(bpm) BPM to Apple Health")
            }
        }
        await finalizeActiveWorkoutIfNeeded(reason: "manual sync")
        await healthManager.refreshHealthData()
    }

    func clearLogs() {
        syncLogs.removeAll()
    }

    // MARK: - BLE Wiring

    private func wireCallbacks() {
        bleManager.onHeartRateData = { [weak self] data in
            self?.processHeartRatePacket(data)
        }
        bleManager.onStepCountData = { [weak self] data in
            self?.processStepCountPacket(data)
        }
        bleManager.onWorkoutData = { [weak self] data in
            self?.processWorkoutPacket(data)
        }
        bleManager.onSleepStateData = { [weak self] data in
            self?.processSleepStatePacket(data)
        }
        bleManager.onHRVData = { [weak self] data in
            self?.processHRVPacket(data)
        }
        bleManager.onLogEvent = { [weak self] kind, message in
            self?.appendLog(kind, message)
        }
        bleManager.onDisconnected = { [weak self] _ in
            guard let self else { return }
            self.lastWatchStepBaseline = nil
            self.lastStepSampleTimestamp = nil
            Task { @MainActor [weak self] in
                await self?.finalizeActiveWorkoutIfNeeded(reason: "watch disconnected")
            }
        }
    }

    private func processHeartRatePacket(_ data: Data) {
        guard let bpm = CrossPulsePacketDecoder.decodeHeartRate(from: data) else {
            return
        }
        let now = Date()
        liveHeartRateBPM = bpm
        liveHeartRateDate = now

        let point = HeartRateSamplePoint(timestamp: now, bpm: bpm, source: .watch)
        liveHeartRateHistory.append(point)
        if liveHeartRateHistory.count > 120 {
            liveHeartRateHistory.removeFirst(liveHeartRateHistory.count - 120)
        }

        if activeWorkoutDraft != nil {
            activeWorkoutDraft?.heartRates.append(point)
            activeWorkoutDraft?.lastUpdated = now
        }

        guard autoSyncToHealth, healthManager.authorizationState == .authorized else {
            return
        }

        let shouldWriteHR: Bool = {
            guard let lastDate = lastSavedHeartRateDate, let lastBPM = lastSavedHeartRateBPM else {
                return true
            }
            return now.timeIntervalSince(lastDate) >= 5.0 || abs(bpm - lastBPM) >= 3
        }()

        guard shouldWriteHR else {
            return
        }

        lastSavedHeartRateDate = now
        lastSavedHeartRateBPM = bpm
        let deviceName = bleManager.connectionStatus.connectedDeviceName ?? "Wear OS Watch"

        Task { @MainActor [weak self] in
            guard let self else { return }
            let saved = await self.healthManager.saveHeartRate(bpm, date: now, deviceName: deviceName)
            if saved {
                self.totalSyncedHeartRateCount += 1
                self.appendLog(.healthKit, "Pushed Heart Rate \(bpm) BPM to Apple Health")
                await self.refreshSummaryIfStale()
            } else if let error = self.healthManager.lastSyncError {
                self.appendLog(.error, "HR sync failed: \(error)")
            }
        }
    }

    private func processStepCountPacket(_ data: Data) {
        guard let newWatchSteps = CrossPulsePacketDecoder.decodeStepCount(from: data) else {
            return
        }
        let now = Date()
        let previousBaseline = lastWatchStepBaseline
        let result = CrossPulsePacketDecoder.computeStepDelta(
            previousWatchSteps: previousBaseline,
            newWatchSteps: newWatchSteps
        )

        watchStepCount = newWatchSteps
        lastWatchStepBaseline = result.updatedBaseline

        let periodStart = lastStepSampleTimestamp ?? now.addingTimeInterval(-1.5)
        lastStepSampleTimestamp = now

        if previousBaseline == nil {
            appendLog(.ble, "Watch step baseline initialized at \(newWatchSteps) steps")
            return
        }

        guard result.delta > 0 else {
            return
        }

        sessionSyncedSteps += result.delta
        if activeWorkoutDraft != nil {
            activeWorkoutDraft?.accumulatedSteps += result.delta
            activeWorkoutDraft?.lastUpdated = now
        }

        guard autoSyncToHealth, healthManager.authorizationState == .authorized else {
            return
        }

        let deviceName = bleManager.connectionStatus.connectedDeviceName ?? "Wear OS Watch"
        let delta = result.delta

        Task { @MainActor [weak self] in
            guard let self else { return }
            let saved = await self.healthManager.saveStepCountDelta(
                delta,
                startDate: periodStart,
                endDate: now,
                deviceName: deviceName
            )
            if saved {
                self.appendLog(.healthKit, "Pushed +\(delta) steps to Apple Health")
                await self.refreshSummaryIfStale()
            } else if let error = self.healthManager.lastSyncError {
                self.appendLog(.error, "Step sync failed: \(error)")
            }
        }
    }

    private func processSleepStatePacket(_ data: Data) {
        guard let state = CrossPulsePacketDecoder.decodeSleepState(from: data) else {
            return
        }

        let previousState = latestSleepState
        latestSleepState = state
        guard lastLoggedSleepStateDate != state.stateChangedAt else {
            return
        }
        lastLoggedSleepStateDate = state.stateChangedAt
        appendLog(.sleep, "Received sleep state: \(state.status.displayName)")

        if state.status == .asleep,
           previousState?.status != .asleep {
            activeSleepStartDate = state.stateChangedAt
            return
        }

        guard state.status == .awake,
              let startDate = activeSleepStartDate,
              state.stateChangedAt > startDate
        else {
            return
        }

        activeSleepStartDate = nil
        guard lastSavedSleepStartDate != startDate else {
            return
        }
        lastSavedSleepStartDate = startDate

        let endDate = state.stateChangedAt
        guard autoSyncToHealth else {
            appendLog(.sleep, "Sleep interval captured but Apple Health sync is disabled")
            return
        }

        let deviceName = bleManager.connectionStatus.connectedDeviceName ?? "Wear OS Watch"
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.healthManager.saveSleepSession(
                startDate: startDate,
                endDate: endDate,
                deviceName: deviceName
            )
            switch result {
            case .saved:
                let minutes = Int(endDate.timeIntervalSince(startDate) / 60)
                self.appendLog(.healthKit, "Saved \(minutes)m sleep interval to Apple Health")
                await self.refreshSummaryIfStale()
            case .alreadySynced:
                break
            case .unauthorized:
                self.appendLog(.sleep, "Sleep captured; grant Apple Health sleep write access to save it")
            case .invalidData:
                self.appendLog(.error, "Sleep interval was invalid and was not saved")
            case .failed:
                self.appendLog(.error, "Sleep sync failed: \(self.healthManager.lastSyncError ?? "Unknown error")")
            }
        }
    }

    private func processHRVPacket(_ data: Data) {
        guard let reading = CrossPulsePacketDecoder.decodeHRVReading(from: data) else {
            return
        }

        latestHRVReading = reading
        guard lastLoggedHRVSampleDate != reading.sampleDate else {
            return
        }
        lastLoggedHRVSampleDate = reading.sampleDate
        appendLog(.hrv, "Received HRV context: \(reading.formattedRMSSD) RMSSD")
    }

    private func processWorkoutPacket(_ data: Data) {
        guard let telemetry = CrossPulsePacketDecoder.decodeWorkoutTelemetry(from: data) else {
            return
        }

        let previousTelemetry = liveWorkout
        liveWorkout = telemetry
        let now = Date()

        if telemetry.isActive {
            if let existing = activeWorkoutDraft, existing.type == telemetry.type {
                activeWorkoutDraft?.lastUpdated = now
                activeWorkoutDraft?.maxDurationSeconds = max(existing.maxDurationSeconds, telemetry.durationSeconds)
            } else {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    await self.finalizeActiveWorkoutIfNeeded(reason: "switched workout type")
                    let startDate = now.addingTimeInterval(-TimeInterval(max(1, telemetry.durationSeconds)))
                    self.activeWorkoutDraft = ActiveWorkoutDraft(
                        type: telemetry.type,
                        startDate: startDate,
                        lastUpdated: now,
                        maxDurationSeconds: telemetry.durationSeconds,
                        heartRates: [],
                        accumulatedSteps: 0
                    )
                    self.appendLog(.workout, "Started \(telemetry.type.displayName) session on watch")
                }
            }
        } else if previousTelemetry.isActive || activeWorkoutDraft != nil {
            Task { @MainActor [weak self] in
                await self?.finalizeActiveWorkoutIfNeeded(reason: "completed on watch")
            }
        }
    }

    private func finalizeActiveWorkoutIfNeeded(reason: String) async {
        guard let draft = activeWorkoutDraft else {
            return
        }
        activeWorkoutDraft = nil

        let elapsed = max(TimeInterval(draft.maxDurationSeconds), draft.lastUpdated.timeIntervalSince(draft.startDate))
        guard elapsed >= 3 else {
            return
        }

        let endDate = max(draft.lastUpdated, draft.startDate.addingTimeInterval(elapsed))
        let calories = elapsed * draft.type.estimatedCaloriesPerSecond
        let record = CompletedWorkoutRecord(
            workoutType: draft.type,
            startDate: draft.startDate,
            endDate: endDate,
            activeCalories: calories,
            heartRateSamples: draft.heartRates,
            totalStepsDuringWorkout: draft.accumulatedSteps
        )

        guard autoSyncToHealth, healthManager.authorizationState == .authorized else {
            appendLog(.workout, "\(draft.type.displayName) ended (\(Int(elapsed))s) — Apple Health sync disabled/unauthorized")
            return
        }

        let deviceName = bleManager.connectionStatus.connectedDeviceName ?? "Wear OS Watch"
        let saved = await healthManager.saveWorkout(record, deviceName: deviceName)
        if saved {
            totalSyncedWorkoutCount += 1
            appendLog(
                .workout,
                "Saved \(draft.type.displayName) (\(Int(elapsed))s, \(Int(calories.rounded())) kcal) to Apple Health (\(reason))"
            )
        } else if let error = healthManager.lastSyncError {
            appendLog(.error, "Workout save failed: \(error)")
        }
    }

    private func refreshSummaryIfStale() async {
        let now = Date()
        if let lastRefresh = lastHealthRefreshDate, now.timeIntervalSince(lastRefresh) < 6 {
            return
        }
        lastHealthRefreshDate = now
        await healthManager.refreshHealthData()
    }

    private func appendLog(_ kind: SyncLogEntry.Kind, _ message: String) {
        syncLogs.insert(SyncLogEntry(kind: kind, message: message), at: 0)
        if syncLogs.count > 80 {
            syncLogs.removeLast(syncLogs.count - 80)
        }
    }
}
