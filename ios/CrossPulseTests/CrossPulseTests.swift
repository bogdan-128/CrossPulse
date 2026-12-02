import Foundation
import HealthKit
import Testing
@testable import CrossPulse

struct CrossPulseTests {

    @Test func decodesLittleEndianHeartRate() {
        var value = Int32(78).littleEndian
        let data = Data(bytes: &value, count: MemoryLayout<Int32>.size)
        #expect(CrossPulsePacketDecoder.decodeHeartRate(from: data) == 78)
    }

    @Test func rejectsInvalidOrShortHeartRateBuffers() {
        #expect(CrossPulsePacketDecoder.decodeHeartRate(from: Data()) == nil)
        #expect(CrossPulsePacketDecoder.decodeHeartRate(from: Data([0x4E, 0x00])) == nil)

        var zero = Int32(0).littleEndian
        #expect(CrossPulsePacketDecoder.decodeHeartRate(from: Data(bytes: &zero, count: 4)) == nil)

        var negative = Int32(-12).littleEndian
        #expect(CrossPulsePacketDecoder.decodeHeartRate(from: Data(bytes: &negative, count: 4)) == nil)

        var tooHigh = Int32(310).littleEndian
        #expect(CrossPulsePacketDecoder.decodeHeartRate(from: Data(bytes: &tooHigh, count: 4)) == nil)
    }

    @Test func decodesLittleEndianStepCount() {
        var steps = Int32(12_450).littleEndian
        let data = Data(bytes: &steps, count: MemoryLayout<Int32>.size)
        #expect(CrossPulsePacketDecoder.decodeStepCount(from: data) == 12_450)

        var zero = Int32(0).littleEndian
        #expect(CrossPulsePacketDecoder.decodeStepCount(from: Data(bytes: &zero, count: 4)) == 0)

        var negative = Int32(-1).littleEndian
        #expect(CrossPulsePacketDecoder.decodeStepCount(from: Data(bytes: &negative, count: 4)) == nil)
    }

    @Test func decodesWorkoutTelemetryFormats() {
        let idle = CrossPulsePacketDecoder.decodeWorkoutTelemetry(from: Data("IDLE:0".utf8))
        #expect(idle == WorkoutTelemetry(type: .idle, durationSeconds: 0))
        #expect(idle?.isActive == false)

        let running = CrossPulsePacketDecoder.decodeWorkoutTelemetry(from: Data("RUNNING:125\n".utf8))
        #expect(running == WorkoutTelemetry(type: .running, durationSeconds: 125))
        #expect(running?.isActive == true)
        #expect(running?.formattedDuration == "02:05")
        #expect(running?.type.healthKitActivityType == .running)

        let cycling = CrossPulsePacketDecoder.decodeWorkoutTelemetry(from: Data("cycling:3661".utf8))
        #expect(cycling == WorkoutTelemetry(type: .cycling, durationSeconds: 3661))
        #expect(cycling?.formattedDuration == "1:01:01")
        #expect(cycling?.type.healthKitActivityType == .cycling)
    }

    @Test func rejectsMalformedWorkoutTelemetry() {
        #expect(CrossPulsePacketDecoder.decodeWorkoutTelemetry(from: Data()) == nil)
        #expect(CrossPulsePacketDecoder.decodeWorkoutTelemetry(from: Data("RUNNING".utf8)) == nil)
        #expect(CrossPulsePacketDecoder.decodeWorkoutTelemetry(from: Data("SWIMMING:40".utf8)) == nil)
        #expect(CrossPulsePacketDecoder.decodeWorkoutTelemetry(from: Data("WALKING:abc".utf8)) == nil)
    }

    @Test func computesStepDeltasSafelyAcrossBaselineAndReset() {
        // Initial connection establishes baseline without dumping lifetime watch steps.
        let initial = CrossPulsePacketDecoder.computeStepDelta(previousWatchSteps: nil, newWatchSteps: 1200)
        #expect(initial.delta == 0)
        #expect(initial.updatedBaseline == 1200)

        // Normal incremental progress.
        let increment = CrossPulsePacketDecoder.computeStepDelta(previousWatchSteps: 1200, newWatchSteps: 1207)
        #expect(increment.delta == 7)
        #expect(increment.updatedBaseline == 1207)

        // Watch reboot / demo reset drops counter below baseline without injecting bogus steps.
        let reset = CrossPulsePacketDecoder.computeStepDelta(previousWatchSteps: 1207, newWatchSteps: 50)
        #expect(reset.delta == 0)
        #expect(reset.updatedBaseline == 50)
    }

    @Test func decodesSleepAndHRVPacketsWithExactLengths() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let sleep = SleepStateTelemetry(status: .asleep, stateChangedAt: start)
        let sleepData = CrossPulsePacketDecoder.encodeSleepState(sleep)
        let decodedSleep = CrossPulsePacketDecoder.decodeSleepState(from: sleepData)
        #expect(decodedSleep == sleep)
        #expect(CrossPulsePacketDecoder.decodeSleepState(from: Data(repeating: 0, count: 4)) == nil)
        #expect(CrossPulsePacketDecoder.decodeSleepState(from: sleepData + Data([0])) == nil)

        let hrv = HRVReadingTelemetry(sampleDate: start, rmssdMillis: 48.25)
        let hrvData = CrossPulsePacketDecoder.encodeHRVReading(hrv)
        let decodedHRV = CrossPulsePacketDecoder.decodeHRVReading(from: hrvData)
        #expect(decodedHRV == hrv)
        #expect(CrossPulsePacketDecoder.decodeHRVReading(from: Data(repeating: 0, count: 5)) == nil)
        #expect(CrossPulsePacketDecoder.decodeHRVReading(from: hrvData + Data([0])) == nil)
    }

    @Test @MainActor func coordinatorReceivesSleepAndHRVTelemetry() {
        let coordinator = CrossPulseCoordinator()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let sleep = SleepStateTelemetry(status: .asleep, stateChangedAt: start)
        let hrv = HRVReadingTelemetry(sampleDate: start, rmssdMillis: 46.5)

        coordinator.bleManager.onSleepStateData?(CrossPulsePacketDecoder.encodeSleepState(sleep))
        coordinator.bleManager.onHRVData?(CrossPulsePacketDecoder.encodeHRVReading(hrv))

        #expect(coordinator.latestSleepState == sleep)
        #expect(coordinator.latestHRVReading == hrv)
        #expect(coordinator.syncLogs.contains { $0.kind == .sleep })
        #expect(coordinator.syncLogs.contains { $0.kind == .hrv })
    }

    @Test @MainActor func coordinatorUpdatesLiveTelemetryFromBLEPackets() {
        let coordinator = CrossPulseCoordinator()

        var hr = Int32(104).littleEndian
        coordinator.bleManager.onHeartRateData?(Data(bytes: &hr, count: 4))
        #expect(coordinator.liveHeartRateBPM == 104)
        #expect(coordinator.liveHeartRateHistory.count == 1)

        var baseline = Int32(1200).littleEndian
        coordinator.bleManager.onStepCountData?(Data(bytes: &baseline, count: 4))
        #expect(coordinator.watchStepCount == 1200)
        #expect(coordinator.sessionSyncedSteps == 0)

        var nextSteps = Int32(1212).littleEndian
        coordinator.bleManager.onStepCountData?(Data(bytes: &nextSteps, count: 4))
        #expect(coordinator.watchStepCount == 1212)
        #expect(coordinator.sessionSyncedSteps == 12)

        coordinator.bleManager.onWorkoutData?(Data("RUNNING:45".utf8))
        #expect(coordinator.liveWorkout == WorkoutTelemetry(type: .running, durationSeconds: 45))
        #expect(coordinator.liveWorkout.estimatedActiveCalories == 6.75)
    }
}
