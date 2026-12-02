@preconcurrency import CoreBluetooth
import Foundation
import Observation

@Observable
final class BLEWatchManager {
    private(set) var bluetoothState: BluetoothAvailability = .unknown
    private(set) var connectionStatus: ConnectionStatus = .disconnected
    private(set) var discoveredWatches: [DiscoveredWatch] = []
    private(set) var connectedWatchID: UUID?
    private(set) var connectedRSSI: Int?
    private(set) var subscriptions = CharacteristicSubscriptionState()
    private(set) var isSimulatingWatch = false
    private(set) var packetsReceivedCount = 0
    private(set) var lastPacketDate: Date?
    private(set) var latestSleepState: SleepStateTelemetry?
    private(set) var latestHRVReading: HRVReadingTelemetry?

    var filterByCrossPulseService = true
    var autoConnectToCrossPulse = true

    var onHeartRateData: ((Data) -> Void)?
    var onStepCountData: ((Data) -> Void)?
    var onWorkoutData: ((Data) -> Void)?
    var onSleepStateData: ((Data) -> Void)?
    var onHRVData: ((Data) -> Void)?
    var onLogEvent: ((SyncLogEntry.Kind, String) -> Void)?
    var onDisconnected: ((String?) -> Void)?

    private var centralManager: CBCentralManager?
    private let delegateBridge = BLEDelegateBridge()
    private var peripheralsByID: [UUID: CBPeripheral] = [:]
    private var activePeripheral: CBPeripheral?
    private var rssiPollingTask: Task<Void, Never>?
    private var simulationTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectEnabled = false

    init() {
        delegateBridge.owner = self
        centralManager = CBCentralManager(
            delegate: delegateBridge,
            queue: .main,
            options: [CBCentralManagerOptionShowPowerAlertKey: true]
        )
    }

    func startScanning() {
        stopDemoStream()
        guard let centralManager else {
            return
        }
        guard centralManager.state == .poweredOn else {
            connectionStatus = .failed(bluetoothState.title)
            onLogEvent?(.error, "Cannot scan: \(bluetoothState.title)")
            return
        }

        discoveredWatches.removeAll()
        connectionStatus = .scanning
        let services: [CBUUID]? = filterByCrossPulseService ? [CrossPulseUUIDs.service] : nil
        centralManager.scanForPeripherals(
            withServices: services,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        let scope = filterByCrossPulseService ? "CrossPulse service (FFE0)" : "all nearby BLE peripherals"
        onLogEvent?(.ble, "Scanning for \(scope)")
    }

    func stopScanning() {
        centralManager?.stopScan()
        if case .scanning = connectionStatus {
            connectionStatus = .disconnected
        }
    }

    func connect(to watch: DiscoveredWatch) {
        stopDemoStream()
        guard let centralManager, let peripheral = peripheralsByID[watch.id] else {
            return
        }
        reconnectEnabled = true
        reconnectTask?.cancel()
        reconnectTask = nil
        centralManager.stopScan()
        activePeripheral = peripheral
        peripheral.delegate = delegateBridge
        subscriptions = CharacteristicSubscriptionState()
        connectionStatus = .connecting(watch.name)
        onLogEvent?(.ble, "Connecting to \(watch.name)…")
        centralManager.connect(peripheral, options: nil)
    }

    func disconnect() {
        reconnectEnabled = false
        reconnectTask?.cancel()
        reconnectTask = nil
        if isSimulatingWatch {
            stopDemoStream()
            return
        }
        rssiPollingTask?.cancel()
        rssiPollingTask = nil
        centralManager?.stopScan()

        if let activePeripheral {
            centralManager?.cancelPeripheralConnection(activePeripheral)
        }
        resetConnectionState(reason: nil)
    }

    func startDemoStream() {
        centralManager?.stopScan()
        if let activePeripheral {
            centralManager?.cancelPeripheralConnection(activePeripheral)
        }
        resetConnectionState(reason: nil)

        isSimulatingWatch = true
        let simID = UUID()
        let simWatch = DiscoveredWatch(
            id: simID,
            name: "Wear OS Simulator",
            rssi: -48,
            advertisesCrossPulseService: true,
            lastSeen: Date()
        )
        discoveredWatches = [simWatch]
        connectedWatchID = simID
        connectedRSSI = -48
        subscriptions = CharacteristicSubscriptionState(
            heartRateSubscribed: true,
            stepCountSubscribed: true,
            workoutSubscribed: true,
            sleepStateSubscribed: true,
            hrvSubscribed: true
        )
        connectionStatus = .connected(simWatch.name)
        onLogEvent?(.ble, "Started simulated Wear OS BLE stream (FFE0–FFE6)")

        simulationTask?.cancel()
        simulationTask = Task { @MainActor [weak self] in
            var steps = 1200
            var tick = 0
            let now = Date()
            let demoSleepEnd = Calendar.current.date(byAdding: .hour, value: -2, to: now) ?? now.addingTimeInterval(-7200)
            let demoSleepState = SleepStateTelemetry(
                status: .asleep,
                stateChangedAt: demoSleepEnd
            )
            let demoSleepData = CrossPulsePacketDecoder.encodeSleepState(demoSleepState)

            while !Task.isCancelled {
                guard let self else { return }

                let phase = tick % 30
                let workoutType: WorkoutType
                let workoutSeconds: Int
                let bpm: Int

                if phase < 12 {
                    workoutType = .walking
                    workoutSeconds = (phase + 1) * 2
                    bpm = Int.random(in: 98...118)
                } else if phase < 22 {
                    workoutType = .running
                    workoutSeconds = (phase - 11) * 2
                    bpm = Int.random(in: 132...158)
                } else {
                    workoutType = .idle
                    workoutSeconds = 0
                    bpm = Int.random(in: 68...82)
                }

                if workoutType.isActive {
                    steps += Int.random(in: 3...7)
                } else if tick % 3 == 0 {
                    steps += 1
                }

                let hrData = Self.encodeLittleEndianInt32(bpm)
                let stepData = Self.encodeLittleEndianInt32(steps)
                let workoutData = Data("\(workoutType.rawValue):\(workoutSeconds)".utf8)

                self.recordIncomingPacket()
                self.onHeartRateData?(hrData)
                self.onStepCountData?(stepData)
                self.onWorkoutData?(workoutData)

                if tick == 0 || tick % 20 == 0 {
                    self.handleCharacteristicValue(
                        characteristicUUID: CrossPulseUUIDs.sleepState,
                        data: demoSleepData,
                        errorDescription: nil
                    )
                }

                if tick == 0 || tick % 8 == 0 {
                    let hrvReading = HRVReadingTelemetry(
                        sampleDate: Date(),
                        rmssdMillis: Double.random(in: 42.0...51.5)
                    )
                    let hrvData = CrossPulsePacketDecoder.encodeHRVReading(hrvReading)
                    self.handleCharacteristicValue(
                        characteristicUUID: CrossPulseUUIDs.hrv,
                        data: hrvData,
                        errorDescription: nil
                    )
                }

                tick += 1
                try? await Task.sleep(for: .milliseconds(1500))
            }
        }
    }

    func stopDemoStream() {
        guard isSimulatingWatch else { return }
        simulationTask?.cancel()
        simulationTask = nil
        isSimulatingWatch = false
        resetConnectionState(reason: "Simulation stopped")
    }

    // MARK: - Internal Delegate Handlers

    fileprivate func handleCentralStateUpdate(_ state: CBManagerState) {
        switch state {
        case .unknown:
            bluetoothState = .unknown
        case .resetting:
            bluetoothState = .resetting
        case .unsupported:
            bluetoothState = .unsupported
        case .unauthorized:
            bluetoothState = .unauthorized
        case .poweredOff:
            bluetoothState = .poweredOff
            resetConnectionState(reason: "Bluetooth turned off")
        case .poweredOn:
            bluetoothState = .poweredOn
            scheduleReconnectIfNeeded()
        @unknown default:
            bluetoothState = .unknown
        }
    }

    fileprivate func handleDiscoveredPeripheral(
        _ peripheral: CBPeripheral,
        name: String?,
        rssi: Int,
        advertisedServices: [CBUUID]
    ) {
        peripheralsByID[peripheral.identifier] = peripheral
        let displayName = (name?.isEmpty == false ? name : nil) ?? "Wear OS Watch"
        let advertisesService = advertisedServices.contains(CrossPulseUUIDs.service)
        let normalizedRSSI = rssi == 127 ? -99 : rssi

        let watch = DiscoveredWatch(
            id: peripheral.identifier,
            name: displayName,
            rssi: normalizedRSSI,
            advertisesCrossPulseService: advertisesService,
            lastSeen: Date()
        )

        if let existingIndex = discoveredWatches.firstIndex(where: { $0.id == watch.id }) {
            discoveredWatches[existingIndex] = watch
        } else {
            discoveredWatches.append(watch)
            onLogEvent?(.ble, "Discovered \(displayName) (RSSI \(normalizedRSSI) dBm)")
        }

        discoveredWatches.sort { lhs, rhs in
            if lhs.advertisesCrossPulseService != rhs.advertisesCrossPulseService {
                return lhs.advertisesCrossPulseService && !rhs.advertisesCrossPulseService
            }
            return lhs.rssi > rhs.rssi
        }

        if autoConnectToCrossPulse && advertisesService && activePeripheral == nil {
            connect(to: watch)
        }
    }

    fileprivate func handleConnectedPeripheral(id: UUID, name: String) {
        guard activePeripheral?.identifier == id else { return }
        connectedWatchID = id
        connectionStatus = .connected(name)
        onLogEvent?(.ble, "Connected to \(name). Discovering CrossPulse GATT services…")
        activePeripheral?.discoverServices([CrossPulseUUIDs.service])
        startRSSIPolling()
    }

    fileprivate func handleFailedConnection(id: UUID, name: String, errorDescription: String?) {
        guard activePeripheral?.identifier == id else { return }
        let message = errorDescription ?? "Unable to connect to \(name)"
        onLogEvent?(.error, "Connection failed: \(message)")
        resetConnectionState(reason: message)
        scheduleReconnectIfNeeded()
    }

    fileprivate func handleDisconnectedPeripheral(id: UUID, name: String, errorDescription: String?) {
        guard activePeripheral?.identifier == id else { return }
        let message = errorDescription ?? "Disconnected from \(name)"
        onLogEvent?(.ble, message)
        resetConnectionState(reason: errorDescription)
        scheduleReconnectIfNeeded()
    }

    fileprivate func handleDiscoveredServices(peripheralID: UUID, errorDescription: String?) {
        guard let peripheral = activePeripheral, peripheral.identifier == peripheralID else { return }
        if let errorDescription {
            onLogEvent?(.error, "Service discovery error: \(errorDescription)")
            return
        }
        guard let service = peripheral.services?.first(where: { $0.uuid == CrossPulseUUIDs.service }) else {
            onLogEvent?(.error, "CrossPulse service (FFE0) not found on device")
            return
        }
        peripheral.discoverCharacteristics(CrossPulseUUIDs.allCharacteristics, for: service)
    }

    fileprivate func handleDiscoveredCharacteristics(
        peripheralID: UUID,
        serviceUUID: CBUUID,
        errorDescription: String?
    ) {
        guard let peripheral = activePeripheral,
              peripheral.identifier == peripheralID,
              serviceUUID == CrossPulseUUIDs.service
        else { return }

        if let errorDescription {
            onLogEvent?(.error, "Characteristic discovery error: \(errorDescription)")
            return
        }

        guard let service = peripheral.services?.first(where: { $0.uuid == CrossPulseUUIDs.service }),
              let characteristics = service.characteristics
        else { return }

        for characteristic in characteristics where CrossPulseUUIDs.allCharacteristics.contains(characteristic.uuid) {
            if characteristic.properties.contains(.read) {
                peripheral.readValue(for: characteristic)
            }
            if characteristic.properties.contains(.notify) {
                peripheral.setNotifyValue(true, for: characteristic)
            }
        }
    }

    func handleNotificationStateUpdate(
        characteristicUUID: CBUUID,
        isNotifying: Bool,
        errorDescription: String?
    ) {
        if let errorDescription {
            onLogEvent?(.error, "Notify update failed for \(characteristicUUID.uuidString): \(errorDescription)")
            return
        }
        switch characteristicUUID {
        case CrossPulseUUIDs.heartRate:
            subscriptions.heartRateSubscribed = isNotifying
        case CrossPulseUUIDs.stepCount:
            subscriptions.stepCountSubscribed = isNotifying
        case CrossPulseUUIDs.workout:
            subscriptions.workoutSubscribed = isNotifying
        case CrossPulseUUIDs.sleepState:
            subscriptions.sleepStateSubscribed = isNotifying
        case CrossPulseUUIDs.hrv:
            subscriptions.hrvSubscribed = isNotifying
        default:
            break
        }
        if subscriptions.allSubscribed {
            onLogEvent?(.ble, "Subscribed to Heart Rate (FFE1), Steps (FFE2), Workout (FFE3), HRV (FFE5), and Sleep State (FFE6)")
        }
    }

    func handleCharacteristicValue(
        characteristicUUID: CBUUID,
        data: Data?,
        errorDescription: String?
    ) {
        if let errorDescription {
            onLogEvent?(.error, "Read error (\(characteristicUUID.uuidString)): \(errorDescription)")
            return
        }
        guard let data, !data.isEmpty else { return }

        recordIncomingPacket()
        switch characteristicUUID {
        case CrossPulseUUIDs.heartRate:
            onHeartRateData?(data)
        case CrossPulseUUIDs.stepCount:
            onStepCountData?(data)
        case CrossPulseUUIDs.workout:
            onWorkoutData?(data)
        case CrossPulseUUIDs.sleepState:
            if let decoded = CrossPulsePacketDecoder.decodeSleepState(from: data) {
                latestSleepState = decoded
            }
            onSleepStateData?(data)
        case CrossPulseUUIDs.hrv:
            if let decoded = CrossPulsePacketDecoder.decodeHRVReading(from: data) {
                latestHRVReading = decoded
            }
            onHRVData?(data)
        default:
            break
        }
    }

    fileprivate func handleReadRSSI(_ rssi: Int) {
        connectedRSSI = rssi
    }

    // MARK: - Private Helpers

    private func recordIncomingPacket() {
        packetsReceivedCount += 1
        lastPacketDate = Date()
    }

    private func startRSSIPolling() {
        rssiPollingTask?.cancel()
        rssiPollingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.activePeripheral?.readRSSI()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func scheduleReconnectIfNeeded() {
        guard reconnectEnabled, autoConnectToCrossPulse, centralManager?.state == .poweredOn else {
            return
        }
        reconnectTask?.cancel()
        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled,
                  let self,
                  self.reconnectEnabled,
                  self.autoConnectToCrossPulse,
                  self.activePeripheral == nil
            else { return }
            self.startScanning()
            self.reconnectTask = nil
        }
    }

    private func resetConnectionState(reason: String?) {
        rssiPollingTask?.cancel()
        rssiPollingTask = nil
        activePeripheral = nil
        connectedWatchID = nil
        connectedRSSI = nil
        subscriptions = CharacteristicSubscriptionState()
        latestSleepState = nil
        latestHRVReading = nil
        if let reason, !reason.isEmpty {
            connectionStatus = .failed(reason)
        } else {
            connectionStatus = .disconnected
        }
        onDisconnected?(reason)
    }

    private static func encodeLittleEndianInt32(_ value: Int) -> Data {
        var littleEndian = Int32(clamping: value).littleEndian
        return Data(bytes: &littleEndian, count: MemoryLayout<Int32>.size)
    }
}

private final class BLEDelegateBridge: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    weak var owner: BLEWatchManager?

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor [weak self] in
            self?.owner?.handleCentralStateUpdate(state)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let peripheralName = peripheral.name
        let resolvedName = (advName?.isEmpty == false ? advName : nil) ?? peripheralName
        let serviceUUIDs = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let rssiValue = RSSI.intValue

        Task { @MainActor [weak self] in
            self?.owner?.handleDiscoveredPeripheral(
                peripheral,
                name: resolvedName,
                rssi: rssiValue,
                advertisedServices: serviceUUIDs
            )
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let id = peripheral.identifier
        let name = peripheral.name ?? "Wear OS Watch"
        Task { @MainActor [weak self] in
            self?.owner?.handleConnectedPeripheral(id: id, name: name)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: (any Error)?
    ) {
        let id = peripheral.identifier
        let name = peripheral.name ?? "Wear OS Watch"
        let errorDesc = error?.localizedDescription
        Task { @MainActor [weak self] in
            self?.owner?.handleFailedConnection(id: id, name: name, errorDescription: errorDesc)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: (any Error)?
    ) {
        let id = peripheral.identifier
        let name = peripheral.name ?? "Wear OS Watch"
        let errorDesc = error?.localizedDescription
        Task { @MainActor [weak self] in
            self?.owner?.handleDisconnectedPeripheral(id: id, name: name, errorDescription: errorDesc)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        let id = peripheral.identifier
        let errorDesc = error?.localizedDescription
        Task { @MainActor [weak self] in
            self?.owner?.handleDiscoveredServices(peripheralID: id, errorDescription: errorDesc)
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: (any Error)?
    ) {
        let id = peripheral.identifier
        let serviceUUID = service.uuid
        let errorDesc = error?.localizedDescription
        Task { @MainActor [weak self] in
            self?.owner?.handleDiscoveredCharacteristics(
                peripheralID: id,
                serviceUUID: serviceUUID,
                errorDescription: errorDesc
            )
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        let uuid = characteristic.uuid
        let isNotifying = characteristic.isNotifying
        let errorDesc = error?.localizedDescription
        Task { @MainActor [weak self] in
            self?.owner?.handleNotificationStateUpdate(
                characteristicUUID: uuid,
                isNotifying: isNotifying,
                errorDescription: errorDesc
            )
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        let uuid = characteristic.uuid
        let data = characteristic.value
        let errorDesc = error?.localizedDescription
        Task { @MainActor [weak self] in
            self?.owner?.handleCharacteristicValue(
                characteristicUUID: uuid,
                data: data,
                errorDescription: errorDesc
            )
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: (any Error)?) {
        guard error == nil else { return }
        let rssiValue = RSSI.intValue
        Task { @MainActor [weak self] in
            self?.owner?.handleReadRSSI(rssiValue)
        }
    }
}
