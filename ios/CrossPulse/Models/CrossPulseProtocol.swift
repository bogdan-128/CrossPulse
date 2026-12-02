import CoreBluetooth
import Foundation
import HealthKit

nonisolated enum CrossPulseUUIDs {
    static let service = CBUUID(string: "0000FFE0-0000-1000-8000-00805F9B34FB")
    static let heartRate = CBUUID(string: "0000FFE1-0000-1000-8000-00805F9B34FB")
    static let stepCount = CBUUID(string: "0000FFE2-0000-1000-8000-00805F9B34FB")
    static let workout = CBUUID(string: "0000FFE3-0000-1000-8000-00805F9B34FB")
    static let hrv = CBUUID(string: "0000FFE5-0000-1000-8000-00805F9B34FB")
    static let sleepState = CBUUID(string: "0000FFE6-0000-1000-8000-00805F9B34FB")

    static let allCharacteristics: [CBUUID] = [
        heartRate,
        stepCount,
        workout,
        hrv,
        sleepState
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

nonisolated struct SleepSummaryTelemetry: Equatable, Sendable {
    let sessionStart: Date
    let sessionEnd: Date
    let totalSleepMinutes: Int
    let awakeMinutes: Int
    let lightSleepMinutes: Int
    let deepSleepMinutes: Int
    let remSleepMinutes: Int

    var sessionDurationMinutes: Int {
        max(0, Int(sessionEnd.timeIntervalSince(sessionStart) / 60))
    }

    var hasStageBreakdown: Bool {
        lightSleepMinutes > 0 || deepSleepMinutes > 0 || remSleepMinutes > 0 || awakeMinutes > 0
    }

    var formattedTotalSleep: String {
        Self.formatMinutes(totalSleepMinutes)
    }

    static func formatMinutes(_ minutes: Int) -> String {
        let clamped = max(0, minutes)
        let hours = clamped / 60
        let remainingMinutes = clamped % 60
        if hours > 0 {
            return "\(hours)h \(remainingMinutes)m"
        }
        return "\(remainingMinutes)m"
    }
}

nonisolated struct HRVReadingTelemetry: Equatable, Sendable {
    let sampleDate: Date
    let rmssdMillis: Double

    var formattedRMSSD: String {
        "\(rmssdMillis.formatted(.number.precision(.fractionLength(1...2)))) ms"
    }
}

nonisolated enum UserSleepStatus: Int, Equatable, Sendable {
    case unknown = 0
    case awake = 1
    case asleep = 2

    var displayName: String {
        switch self {
        case .unknown:
            return "Unavailable"
        case .awake:
            return "Awake"
        case .asleep:
            return "Asleep"
        }
    }

    var systemImageName: String {
        switch self {
        case .unknown:
            return "questionmark.circle"
        case .awake:
            return "sun.max.fill"
        case .asleep:
            return "moon.zzz.fill"
        }
    }
}

nonisolated struct SleepStateTelemetry: Equatable, Sendable {
    let status: UserSleepStatus
    let stateChangedAt: Date

    var statusDescription: String {
        "Watch detected \(status.displayName.lowercased())"
    }
}

nonisolated enum CrossPulsePacketDecoder {
    static let sleepPacketByteCount = 18
    static let hrvPacketByteCount = 6
    static let sleepStatePacketByteCount = 5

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

    static func decodeLittleEndianUInt32(from data: Data, at offset: Int = 0) -> UInt32? {
        guard offset >= 0, data.count >= offset + 4 else {
            return nil
        }
        let start = data.startIndex + offset
        let b0 = UInt32(data[start])
        let b1 = UInt32(data[start + 1]) << 8
        let b2 = UInt32(data[start + 2]) << 16
        let b3 = UInt32(data[start + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    static func decodeLittleEndianUInt16(from data: Data, at offset: Int = 0) -> UInt16? {
        guard offset >= 0, data.count >= offset + 2 else {
            return nil
        }
        let start = data.startIndex + offset
        let b0 = UInt16(data[start])
        let b1 = UInt16(data[start + 1]) << 8
        return b0 | b1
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

    static func decodeSleepSummary(from data: Data) -> SleepSummaryTelemetry? {
        guard data.count == sleepPacketByteCount,
              let startUnix = decodeLittleEndianUInt32(from: data, at: 0),
              let endUnix = decodeLittleEndianUInt32(from: data, at: 4),
              let totalSleep = decodeLittleEndianUInt16(from: data, at: 8),
              let awake = decodeLittleEndianUInt16(from: data, at: 10),
              let light = decodeLittleEndianUInt16(from: data, at: 12),
              let deep = decodeLittleEndianUInt16(from: data, at: 14),
              let rem = decodeLittleEndianUInt16(from: data, at: 16),
              startUnix > 0,
              endUnix >= startUnix
        else {
            return nil
        }

        return SleepSummaryTelemetry(
            sessionStart: Date(timeIntervalSince1970: TimeInterval(startUnix)),
            sessionEnd: Date(timeIntervalSince1970: TimeInterval(endUnix)),
            totalSleepMinutes: Int(totalSleep),
            awakeMinutes: Int(awake),
            lightSleepMinutes: Int(light),
            deepSleepMinutes: Int(deep),
            remSleepMinutes: Int(rem)
        )
    }

    static func decodeHRVReading(from data: Data) -> HRVReadingTelemetry? {
        guard data.count == hrvPacketByteCount,
              let sampleUnix = decodeLittleEndianUInt32(from: data, at: 0),
              let encodedHundredths = decodeLittleEndianUInt16(from: data, at: 4),
              sampleUnix > 0
        else {
            return nil
        }

        return HRVReadingTelemetry(
            sampleDate: Date(timeIntervalSince1970: TimeInterval(sampleUnix)),
            rmssdMillis: Double(encodedHundredths) / 100.0
        )
    }

    static func decodeSleepState(from data: Data) -> SleepStateTelemetry? {
        guard data.count == sleepStatePacketByteCount,
              let rawStatus = UserSleepStatus(rawValue: Int(data[data.startIndex])),
              let changedUnix = decodeLittleEndianUInt32(from: data, at: 1),
              changedUnix > 0
        else {
            return nil
        }

        return SleepStateTelemetry(
            status: rawStatus,
            stateChangedAt: Date(timeIntervalSince1970: TimeInterval(changedUnix))
        )
    }

    static func encodeSleepState(_ state: SleepStateTelemetry) -> Data {
        var data = Data(capacity: sleepStatePacketByteCount)
        data.append(UInt8(state.status.rawValue))
        appendLittleEndian(
            UInt32(clamping: Int64(state.stateChangedAt.timeIntervalSince1970)),
            to: &data
        )
        return data
    }

    static func encodeSleepSummary(_ summary: SleepSummaryTelemetry) -> Data {
        var data = Data(capacity: sleepPacketByteCount)
        appendLittleEndian(UInt32(clamping: Int64(summary.sessionStart.timeIntervalSince1970)), to: &data)
        appendLittleEndian(UInt32(clamping: Int64(summary.sessionEnd.timeIntervalSince1970)), to: &data)
        appendLittleEndian(UInt16(clamping: summary.totalSleepMinutes), to: &data)
        appendLittleEndian(UInt16(clamping: summary.awakeMinutes), to: &data)
        appendLittleEndian(UInt16(clamping: summary.lightSleepMinutes), to: &data)
        appendLittleEndian(UInt16(clamping: summary.deepSleepMinutes), to: &data)
        appendLittleEndian(UInt16(clamping: summary.remSleepMinutes), to: &data)
        return data
    }

    static func encodeHRVReading(_ reading: HRVReadingTelemetry) -> Data {
        var data = Data(capacity: hrvPacketByteCount)
        appendLittleEndian(UInt32(clamping: Int64(reading.sampleDate.timeIntervalSince1970)), to: &data)
        let hundredths = Int((reading.rmssdMillis * 100.0).rounded())
        appendLittleEndian(UInt16(clamping: hundredths), to: &data)
        return data
    }

    private static func appendLittleEndian(_ value: UInt32, to data: inout Data) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
    }

    private static func appendLittleEndian(_ value: UInt16, to data: inout Data) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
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
