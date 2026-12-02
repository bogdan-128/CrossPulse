import Foundation
import HealthKit
import Observation

enum HealthAuthorizationState: Equatable {
    case unavailable
    case notDetermined
    case authorized
    case denied

    var label: String {
        switch self {
        case .unavailable:
            return "Health Unavailable"
        case .notDetermined:
            return "Not Connected"
        case .authorized:
            return "Connected to Apple Health"
        case .denied:
            return "Write Access Denied"
        }
    }
}

@Observable
final class HealthKitManager {
    enum SleepSaveResult: Equatable {
        case saved
        case alreadySynced
        case unauthorized
        case invalidData
        case failed
    }

    private(set) var authorizationState: HealthAuthorizationState = .notDetermined
    private(set) var sleepAuthorizationState: HealthAuthorizationState = .notDetermined
    private(set) var summary = HealthDashboardSummary()
    private(set) var isRefreshing = false
    private(set) var lastSyncError: String?
    private(set) var lastPushDate: Date?

    private let healthStore: HKHealthStore?

    private let shareTypes: Set<HKSampleType> = [
        HKQuantityType(.heartRate),
        HKQuantityType(.stepCount),
        HKQuantityType(.activeEnergyBurned),
        HKWorkoutType.workoutType(),
        HKCategoryType(.sleepAnalysis)
    ]

    private let readTypes: Set<HKObjectType> = [
        HKQuantityType(.heartRate),
        HKQuantityType(.stepCount),
        HKQuantityType(.activeEnergyBurned),
        HKWorkoutType.workoutType(),
        HKCategoryType(.sleepAnalysis)
    ]

    init() {
        if HKHealthStore.isHealthDataAvailable() {
            self.healthStore = HKHealthStore()
        } else {
            self.healthStore = nil
            self.authorizationState = .unavailable
            self.sleepAuthorizationState = .unavailable
        }
    }

    func checkAuthorizationStatus() async {
        guard let healthStore else {
            authorizationState = .unavailable
            sleepAuthorizationState = .unavailable
            return
        }

        let heartRateWriteStatus = healthStore.authorizationStatus(for: HKQuantityType(.heartRate))
        let stepsWriteStatus = healthStore.authorizationStatus(for: HKQuantityType(.stepCount))
        let workoutWriteStatus = healthStore.authorizationStatus(for: HKWorkoutType.workoutType())
        let sleepWriteStatus = healthStore.authorizationStatus(for: HKCategoryType(.sleepAnalysis))

        switch sleepWriteStatus {
        case .sharingAuthorized:
            sleepAuthorizationState = .authorized
        case .sharingDenied:
            sleepAuthorizationState = .denied
        case .notDetermined:
            sleepAuthorizationState = .notDetermined
        @unknown default:
            sleepAuthorizationState = .notDetermined
        }

        if heartRateWriteStatus == .sharingAuthorized ||
            stepsWriteStatus == .sharingAuthorized ||
            workoutWriteStatus == .sharingAuthorized ||
            sleepWriteStatus == .sharingAuthorized {
            authorizationState = .authorized
            return
        }

        if heartRateWriteStatus == .sharingDenied &&
            stepsWriteStatus == .sharingDenied &&
            workoutWriteStatus == .sharingDenied &&
            sleepWriteStatus == .sharingDenied {
            authorizationState = .denied
            return
        }

        do {
            let requestStatus = try await healthStore.statusForAuthorizationRequest(
                toShare: shareTypes,
                read: readTypes
            )
            switch requestStatus {
            case .shouldRequest:
                authorizationState = .notDetermined
            case .unnecessary:
                authorizationState = .authorized
            case .unknown:
                authorizationState = .notDetermined
            @unknown default:
                authorizationState = .notDetermined
            }
        } catch {
            lastSyncError = error.localizedDescription
        }
    }

    func requestAuthorization() async -> Bool {
        guard let healthStore else {
            authorizationState = .unavailable
            sleepAuthorizationState = .unavailable
            lastSyncError = "Apple Health is not available on this device."
            return false
        }

        do {
            try await healthStore.requestAuthorization(toShare: shareTypes, read: readTypes)
            lastSyncError = nil
            await checkAuthorizationStatus()
            await refreshHealthData()
            return authorizationState == .authorized
        } catch {
            lastSyncError = error.localizedDescription
            return false
        }
    }

    func saveHeartRate(_ bpm: Int, date: Date, deviceName: String) async -> Bool {
        guard let healthStore, authorizationState == .authorized, bpm > 0 else {
            return false
        }

        let unit = HKUnit.count().unitDivided(by: .minute())
        let quantity = HKQuantity(unit: unit, doubleValue: Double(bpm))
        let sample = HKQuantitySample(
            type: HKQuantityType(.heartRate),
            quantity: quantity,
            start: date,
            end: date,
            metadata: [
                HKMetadataKeyWasUserEntered: false,
                "CrossPulseWatchName": deviceName
            ]
        )

        do {
            try await healthStore.save(sample)
            lastPushDate = Date()
            lastSyncError = nil
            return true
        } catch {
            lastSyncError = error.localizedDescription
            return false
        }
    }

    func saveStepCountDelta(
        _ stepDelta: Int,
        startDate: Date,
        endDate: Date,
        deviceName: String
    ) async -> Bool {
        guard let healthStore, authorizationState == .authorized, stepDelta > 0 else {
            return false
        }

        let safeEnd = endDate > startDate ? endDate : startDate.addingTimeInterval(1)
        let quantity = HKQuantity(unit: .count(), doubleValue: Double(stepDelta))
        let sample = HKQuantitySample(
            type: HKQuantityType(.stepCount),
            quantity: quantity,
            start: startDate,
            end: safeEnd,
            metadata: [
                HKMetadataKeyWasUserEntered: false,
                "CrossPulseWatchName": deviceName
            ]
        )

        do {
            try await healthStore.save(sample)
            lastPushDate = Date()
            lastSyncError = nil
            return true
        } catch {
            lastSyncError = error.localizedDescription
            return false
        }
    }

    func saveSleepSession(
        startDate: Date,
        endDate: Date,
        deviceName: String
    ) async -> SleepSaveResult {
        guard let healthStore else {
            return .unauthorized
        }
        guard sleepAuthorizationState == .authorized else {
            return .unauthorized
        }
        guard endDate > startDate else {
            return .invalidData
        }

        let sample = HKCategorySample(
            type: HKCategoryType(.sleepAnalysis),
            value: HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
            start: startDate,
            end: endDate,
            metadata: [
                HKMetadataKeyWasUserEntered: false,
                HKMetadataKeyTimeZone: TimeZone.current.identifier,
                "CrossPulseWatchName": deviceName,
                "CrossPulseSleepSource": "Wear OS asleep-to-awake interval"
            ]
        )

        do {
            try await healthStore.save(sample)
            lastPushDate = Date()
            lastSyncError = nil
            return .saved
        } catch {
            lastSyncError = error.localizedDescription
            return .failed
        }
    }

    func saveWorkout(_ record: CompletedWorkoutRecord, deviceName: String) async -> Bool {
        guard let healthStore, authorizationState == .authorized, record.workoutType.isActive else {
            return false
        }

        let safeEnd = record.endDate > record.startDate
            ? record.endDate
            : record.startDate.addingTimeInterval(1)

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = record.workoutType.healthKitActivityType
        configuration.locationType = .unknown

        let builder = HKWorkoutBuilder(
            healthStore: healthStore,
            configuration: configuration,
            device: .local()
        )

        do {
            try await builder.beginCollection(at: record.startDate)

            if record.activeCalories > 0 {
                let energyQuantity = HKQuantity(unit: .kilocalorie(), doubleValue: record.activeCalories)
                let energySample = HKQuantitySample(
                    type: HKQuantityType(.activeEnergyBurned),
                    quantity: energyQuantity,
                    start: record.startDate,
                    end: safeEnd,
                    metadata: [
                        HKMetadataKeyWasUserEntered: false,
                        "CrossPulseWatchName": deviceName
                    ]
                )
                try await builder.addSamples([energySample])
            }

            try await builder.addMetadata([
                "CrossPulseWatchName": deviceName,
                "CrossPulseSteps": record.totalStepsDuringWorkout
            ])
            try await builder.endCollection(at: safeEnd)
            _ = try await builder.finishWorkout()

            lastPushDate = Date()
            lastSyncError = nil
            await refreshHealthData()
            return true
        } catch {
            builder.discardWorkout()
            lastSyncError = error.localizedDescription
            return false
        }
    }

    func refreshHealthData() async {
        guard let healthStore else {
            authorizationState = .unavailable
            return
        }

        isRefreshing = true
        defer { isRefreshing = false }

        do {
            async let stepsTask = fetchTodayCumulativeSum(for: .stepCount, unit: .count(), store: healthStore)
            async let energyTask = fetchTodayCumulativeSum(for: .activeEnergyBurned, unit: .kilocalorie(), store: healthStore)
            async let heartRatesTask = fetchRecentHeartRates(limit: 40, store: healthStore)
            async let workoutsTask = fetchRecentWorkouts(limit: 15, store: healthStore)

            let steps = try await stepsTask
            let activeEnergy = try await energyTask
            let heartRates = try await heartRatesTask
            let workouts = try await workoutsTask

            let startOfDay = Calendar.current.startOfDay(for: Date())
            let todayHeartRates = heartRates.filter { $0.timestamp >= startOfDay }
            let averageToday: Int? = if todayHeartRates.isEmpty {
                nil
            } else {
                Int((Double(todayHeartRates.map(\.bpm).reduce(0, +)) / Double(todayHeartRates.count)).rounded())
            }

            summary = HealthDashboardSummary(
                todaySteps: Int(steps.rounded()),
                todayActiveEnergyKcal: activeEnergy,
                latestHeartRateBPM: heartRates.first?.bpm,
                latestHeartRateDate: heartRates.first?.timestamp,
                averageHeartRateToday: averageToday,
                recentHeartRates: heartRates.sorted { $0.timestamp < $1.timestamp },
                recentWorkouts: workouts,
                lastRefreshed: Date()
            )
            lastSyncError = nil
        } catch {
            lastSyncError = error.localizedDescription
        }
    }

    // MARK: - HealthKit Query Helpers

    private func fetchTodayCumulativeSum(
        for identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        store: HKHealthStore
    ) async throws -> Double {
        let startOfDay = Calendar.current.startOfDay(for: Date())
        let predicate = HKQuery.predicateForSamples(
            withStart: startOfDay,
            end: Date(),
            options: .strictStartDate
        )
        let quantityType = HKQuantityType(identifier)
        let descriptor = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: quantityType, predicate: predicate),
            options: .cumulativeSum
        )
        let result = try await descriptor.result(for: store)
        return result?.sumQuantity()?.doubleValue(for: unit) ?? 0
    }

    private func fetchRecentHeartRates(
        limit: Int,
        store: HKHealthStore
    ) async throws -> [HeartRateSamplePoint] {
        let sevenDaysAgo = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
        let predicate = HKQuery.predicateForSamples(withStart: sevenDaysAgo, end: Date())
        let heartRateType = HKQuantityType(.heartRate)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: heartRateType, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: limit
        )
        let samples = try await descriptor.result(for: store)
        let bpmUnit = HKUnit.count().unitDivided(by: .minute())

        return samples.map { sample in
            HeartRateSamplePoint(
                id: sample.uuid,
                timestamp: sample.endDate,
                bpm: Int(sample.quantity.doubleValue(for: bpmUnit).rounded()),
                source: .appleHealth
            )
        }
    }

    private func fetchRecentWorkouts(
        limit: Int,
        store: HKHealthStore
    ) async throws -> [WorkoutHistoryRecord] {
        let thirtyDaysAgo = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        let predicate = HKQuery.predicateForSamples(withStart: thirtyDaysAgo, end: Date())
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(predicate)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: limit
        )
        let workouts = try await descriptor.result(for: store)
        let energyType = HKQuantityType(.activeEnergyBurned)

        return workouts.map { workout in
            let energyKcal = workout.statistics(for: energyType)?
                .sumQuantity()?
                .doubleValue(for: .kilocalorie())
            let display = Self.displayInfo(for: workout.workoutActivityType)
            return WorkoutHistoryRecord(
                id: workout.uuid,
                activityType: workout.workoutActivityType,
                title: display.title,
                systemImageName: display.symbol,
                startDate: workout.startDate,
                endDate: workout.endDate,
                durationSeconds: workout.duration,
                activeCalories: energyKcal,
                sourceName: workout.sourceRevision.source.name
            )
        }
    }

    private static func displayInfo(for activityType: HKWorkoutActivityType) -> (title: String, symbol: String) {
        switch activityType {
        case .walking:
            return ("Walking", "figure.walk")
        case .running:
            return ("Running", "figure.run")
        case .cycling:
            return ("Cycling", "figure.outdoor.cycle")
        case .traditionalStrengthTraining, .functionalStrengthTraining:
            return ("Strength", "dumbbell.fill")
        case .hiking:
            return ("Hiking", "figure.hiking")
        case .swimming:
            return ("Swimming", "figure.pool.swim")
        case .yoga:
            return ("Yoga", "figure.mind.and.body")
        default:
            return ("Workout", "heart.circle.fill")
        }
    }
}
