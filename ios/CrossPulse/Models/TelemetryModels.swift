import CoreBluetooth
import Foundation
import HealthKit

nonisolated enum BluetoothAvailability: Equatable, Sendable {
    case unknown
    case poweredOn
    case poweredOff
    case unauthorized
    case unsupported
    case resetting

    var title: String {
        switch self {
        case .unknown:
            return "Checking Bluetooth"
        case .poweredOn:
            return "Bluetooth Ready"
        case .poweredOff:
            return "Bluetooth Off"
        case .unauthorized:
            return "Bluetooth Permission Denied"
        case .unsupported:
            return "Bluetooth Unavailable"
        case .resetting:
            return "Bluetooth Resetting"
        }
    }

    var isReady: Bool {
        self == .poweredOn
    }
}

nonisolated enum ConnectionStatus: Equatable, Sendable {
    case disconnected
    case scanning
    case connecting(String)
    case connected(String)
    case failed(String)

    var label: String {
        switch self {
        case .disconnected:
            return "Disconnected"
        case .scanning:
            return "Scanning for Watch…"
        case .connecting(let name):
            return "Connecting to \(name)…"
        case .connected(let name):
            return "Connected to \(name)"
        case .failed(let reason):
            return reason
        }
    }

    var isConnected: Bool {
        if case .connected = self {
            return true
        }
        return false
    }

    var connectedDeviceName: String? {
        if case .connected(let name) = self {
            return name
        }
        return nil
    }
}

nonisolated struct DiscoveredWatch: Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var rssi: Int
    var advertisesCrossPulseService: Bool
    var lastSeen: Date

    var signalQualityLabel: String {
        switch rssi {
        case -60...0:
            return "Strong"
        case -75 ..< -60:
            return "Good"
        case -90 ..< -75:
            return "Fair"
        default:
            return "Weak"
        }
    }

    var signalBars: Int {
        switch rssi {
        case -60...0:
            return 3
        case -78 ..< -60:
            return 2
        case -95 ..< -78:
            return 1
        default:
            return 0
        }
    }
}

nonisolated enum SampleSource: String, Sendable {
    case watch = "Wear OS Watch"
    case appleHealth = "Apple Health"
}

nonisolated struct HeartRateSamplePoint: Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let bpm: Int
    let source: SampleSource

    init(id: UUID = UUID(), timestamp: Date, bpm: Int, source: SampleSource) {
        self.id = id
        self.timestamp = timestamp
        self.bpm = bpm
        self.source = source
    }
}

nonisolated struct WorkoutHistoryRecord: Identifiable, Equatable, Sendable {
    let id: UUID
    let activityType: HKWorkoutActivityType
    let title: String
    let systemImageName: String
    let startDate: Date
    let endDate: Date
    let durationSeconds: TimeInterval
    let activeCalories: Double?
    let sourceName: String

    var formattedDuration: String {
        let total = max(0, Int(durationSeconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%dh %02dm", hours, minutes)
        }
        if minutes > 0 {
            return String(format: "%dm %02ds", minutes, seconds)
        }
        return "\(seconds)s"
    }
}

nonisolated struct CompletedWorkoutRecord: Equatable, Sendable {
    let workoutType: WorkoutType
    let startDate: Date
    let endDate: Date
    let activeCalories: Double
    let heartRateSamples: [HeartRateSamplePoint]
    let totalStepsDuringWorkout: Int
}

nonisolated struct SyncLogEntry: Identifiable, Equatable, Sendable {
    nonisolated enum Kind: String, Sendable {
        case ble = "BLE"
        case healthKit = "Health"
        case workout = "Workout"
        case sleep = "Sleep"
        case hrv = "HRV"
        case error = "Warning"
    }

    let id: UUID
    let timestamp: Date
    let kind: Kind
    let message: String

    init(id: UUID = UUID(), timestamp: Date = Date(), kind: Kind, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.message = message
    }
}

nonisolated struct CharacteristicSubscriptionState: Equatable, Sendable {
    var heartRateSubscribed = false
    var stepCountSubscribed = false
    var workoutSubscribed = false
    var sleepStateSubscribed = false
    var hrvSubscribed = false

    var allSubscribed: Bool {
        heartRateSubscribed &&
        stepCountSubscribed &&
        workoutSubscribed &&
        sleepStateSubscribed &&
        hrvSubscribed
    }
}

nonisolated struct HealthDashboardSummary: Equatable, Sendable {
    var todaySteps: Int = 0
    var todayActiveEnergyKcal: Double = 0
    var latestHeartRateBPM: Int?
    var latestHeartRateDate: Date?
    var averageHeartRateToday: Int?
    var recentHeartRates: [HeartRateSamplePoint] = []
    var recentWorkouts: [WorkoutHistoryRecord] = []
    var latestSleepSession: SleepSummaryTelemetry?
    var lastRefreshed: Date?
}
