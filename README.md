# CrossPulse ⌚📱

**CrossPulse** is a cross-platform real-time health telemetry bridge that streams pulse (heart rate), step counts, and active workout telemetry from any **Wear OS smartwatch** to an **iOS app** over **Bluetooth Low Energy (BLE)**.

---

## 🏗 Repository Structure (Monorepo)

```
CrossPulse/
├── android-wearos/   # Wear OS standalone application (Kotlin + Jetpack Compose)
├── ios/              # iOS companion application (Swift + CoreBluetooth)
└── README.md         # Documentation & BLE Protocol specifications
```

---

## 📡 BLE Service & Protocol Specifications

The Wear OS app operates as a **BLE Peripheral**, broadcasting a custom GATT Service. The iOS app acts as a **BLE Central** that scans for this service, connects, and subscribes to GATT notifications.

### GATT Service & Characteristics

| Entity | UUID | Properties | Data Format | Description |
| :--- | :--- | :--- | :--- | :--- |
| **GATT Service** | `0000FFE0-0000-1000-8000-00805F9B34FB` | Primary | - | CrossPulse Primary Telemetry Service |
| **Heart Rate (Pulse)** | `0000FFE1-0000-1000-8000-00805F9B34FB` | Read, Notify | 32-bit Int (Little Endian) | Real-time Heart Rate in BPM |
| **Step Count** | `0000FFE2-0000-1000-8000-00805F9B34FB` | Read, Notify | 32-bit Int (Little Endian) | Live Step Count |
| **Workout Telemetry** | `0000FFE3-0000-1000-8000-00805F9B34FB` | Read, Notify | UTF-8 String | Format: `"<WORKOUT_NAME>:<DURATION_SECONDS>"` |
| **CCCD Descriptor** | `00002902-0000-1000-8000-00805F9B34FB` | Read, Write | 16-bit Bitmask | Enables BLE Notifications (`0x0001`) |

---

## ⌚ Wear OS App Features (`android-wearos`)

- **Universal Wear OS Compatibility:** Compatible with all Wear OS 3.0+ smartwatches (Google Pixel Watch, Samsung Galaxy Watch series, Fossil, Mobvoi TicWatch, Xiaomi Watch, etc.).
- **Hardware Sensor Integration:** Direct reading of pulse (BPM) and step count via Wear OS hardware sensors (`SensorManager`).
- **BLE GATT Peripheral Server:** Broadcasts BLE advertising packets (`BluetoothLeAdvertiser`) and manages GATT connections.
- **Wear Compose UI:** Sleek round watch layout displaying pulse, steps, active workout elapsed time/calories, and BLE pairing connection state.
- **Built-in Demo Simulation Mode:** One-tap simulator mode to test step count and pulse updates on Android Studio emulators without needing a physical watch.

### Building & Running (Wear OS)
1. Open the `android-wearos` folder in **Android Studio**.
2. Select a **Wear OS Emulator** or connect any physical **Wear OS Watch** over Wi-Fi (`adb connect <IP>:<PORT>`).
3. Press **Run** (`Shift + F10`).

---

## 📱 iOS Integration Guide (`ios`)

To receive health data on iOS using **CoreBluetooth**:

```swift
import CoreBluetooth

class CrossPulseManager: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    var centralManager: CBCentralManager!
    var watchPeripheral: CBPeripheral?

    let serviceUUID = CBUUID(string: "0000FFE0-0000-1000-8000-00805F9B34FB")
    let hrCharUUID = CBUUID(string: "0000FFE1-0000-1000-8000-00805F9B34FB")

    override init() {
        super.init()
        centralManager = CBCentralManager(delegate: self, queue: nil)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            centralManager.scanForPeripherals(withServices: [serviceUUID], options: nil)
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        watchPeripheral = peripheral
        watchPeripheral?.delegate = self
        centralManager.connect(peripheral, options: nil)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for service in services where service.uuid == serviceUUID {
            peripheral.discoverCharacteristics([hrCharUUID], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let characteristics = service.characteristics else { return }
        for characteristic in characteristics where characteristic.uuid == hrCharUUID {
            // Subscribe to live notifications from Wear OS watch
            peripheral.setNotifyValue(true, for: characteristic)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if characteristic.uuid == hrCharUUID, let data = characteristic.value {
            let bpm = data.withUnsafeBytes { $0.load(as: Int32.self) }
            print("Received Pulse from Wear OS Watch: \(bpm) BPM")
        }
    }
}
```

---

## 📄 License
Copyright (c) 2026 Bogdan Pandele. All Rights Reserved.
