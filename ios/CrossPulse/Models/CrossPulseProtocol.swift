import CoreBluetooth
import Foundation
import HealthKit

nonisolated enum CrossPulseUUIDs {
    static let service = CBUUID(string: "0000FFE0-0000-1000-8000-00805F9B34FB")
    static let heartRate = CBUUID(string: "0000FFE1-0000-1000-8000-00805F9B34FB")
    static let stepCount = CBUUID(string: "0000FFE2-0000-1000-8000-00805F9B34FB")
    static let workout = CBUUID(string: "0000FFE3-0000-1000-8000-00805F9B34FB")

    static let allCharacteristics: [CBUUID] = [
        heartRate,
        stepCount,
        workout
    ]
}

nonisolated enum WorkoutType: String, CaseIterable, Codable, Sendable {
    case idle = "IDLE"
    case walking = "WALKING"
    case running = "RUNNING"
    case cycling = "CYCLING"

    var isActive: Bool {
        self != .idle
    }

    var displayName: String {
        switch self {
        case .idle:
            return "Idle"
        case .walking:
            return "Walking"
        case .running:
            return "Running"
        case .cycling:
            return "Cycling"
        }
    }

    var systemImageName: String {
        switch self {
        case .idle:
            return "figure.stand"
        case .walking:
            return "figure.walk"
        case .running:
            return "figure.run"
        case .cycling:
            return "figure.outdoor.cycle"
        }
    }

    var healthKitActivityType: HKWorkoutActivityType {
        switch self {
        case .idle:
            return .other
        case .walking:
            return .walking
        case .running:
            return .running
        case .cycling:
            return .cycling
        }
    }

    var estimatedCaloriesPerSecond: Double {
        switch self {
        case .idle:
            return 0
        case .walking:
            return 0.12
        case .running:
            return 0.18
        case .cycling:
            return 0.15
        }
    }
}

nonisolated struct WorkoutTelemetry: Equatable, Sendable {
    let type: WorkoutType
    let durationSeconds: Int

    var isActive: Bool {
        type.isActive
    }

    var estimatedActiveCalories: Double {
        guard type.isActive, durationSeconds > 0 else {
            return 0
        }
        return Double(durationSeconds) * 0.15
    }

    var formattedDuration: String {
        let clamped = max(0, durationSeconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let seconds = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    static let idle = WorkoutTelemetry(type: .idle, durationSeconds: 0)
}

nonisolated enum CrossPulsePacketDecoder {
    static func decodeLittleEndianInt32(from data: Data) -> Int? {
        guard data.count >= 4 else {
            return nil
        }
        let start = data.startIndex
        let b0 = UInt32(data[start])
        let b1 = UInt32(data[start + 1]) << 8
        let b2 = UInt32(data[start + 2]) << 16
        let b3 = UInt32(data[start + 3]) << 24
        let raw = b0 | b1 | b2 | b3
        return Int(Int32(bitPattern: raw))
    }

    static func decodeHeartRate(from data: Data) -> Int? {
        guard let bpm = decodeLittleEndianInt32(from: data), (1...260).contains(bpm) else {
            return nil
        }
        return bpm
    }

    static func decodeStepCount(from data: Data) -> Int? {
        guard let steps = decodeLittleEndianInt32(from: data), steps >= 0 else {
            return nil
        }
        return steps
    }

    static func decodeWorkoutTelemetry(from data: Data) -> WorkoutTelemetry? {
        guard let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !text.isEmpty
        else {
            return nil
        }

        let parts = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else {
            return nil
        }

        let rawType = String(parts[0]).trimmingCharacters(in: .whitespaces).uppercased()
        let rawDuration = String(parts[1]).trimmingCharacters(in: .whitespaces)

        guard let workoutType = WorkoutType(rawValue: rawType),
              let duration = Int(rawDuration)
        else {
            return nil
        }

        return WorkoutTelemetry(type: workoutType, durationSeconds: max(0, duration))
    }

    static func computeStepDelta(previousWatchSteps: Int?, newWatchSteps: Int) -> (delta: Int, updatedBaseline: Int) {
        guard newWatchSteps >= 0 else {
            return (delta: 0, updatedBaseline: previousWatchSteps ?? 0)
        }
        guard let previousWatchSteps else {
            return (delta: 0, updatedBaseline: newWatchSteps)
        }
        if newWatchSteps >= previousWatchSteps {
            return (delta: newWatchSteps - previousWatchSteps, updatedBaseline: newWatchSteps)
        }
        // Watch counter reset (e.g. reboot or Wear OS demo restart).
        return (delta: 0, updatedBaseline: newWatchSteps)
    }
}
