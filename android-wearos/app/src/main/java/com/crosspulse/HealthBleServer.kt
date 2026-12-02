package com.crosspulse

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.BluetoothLeAdvertiser
import android.content.Context
import android.os.ParcelUuid
import android.util.Log
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID

/**
 * Handles Bluetooth Low Energy (BLE) Peripheral functionality on Wear OS:
 * - Advertises GATT Service to nearby Central devices (iOS app).
 * - Hosts Heart Rate, Step Count, and Workout characteristics.
 * - Supports notifications via CCCD descriptor when iOS app subscribes.
 */
@SuppressLint("MissingPermission")
class HealthBleServer(private val context: Context) {

    companion object {
        private const val TAG = "HealthBleServer"
        private const val KEY_SHOULD_ADVERTISE = "should_advertise"

        // Custom GATT Service & Characteristics for iOS integration
        val SERVICE_UUID: UUID = UUID.fromString("0000FFE0-0000-1000-8000-00805F9B34FB")
        val HR_CHARACTERISTIC_UUID: UUID = UUID.fromString("0000FFE1-0000-1000-8000-00805F9B34FB")
        val STEPS_CHARACTERISTIC_UUID: UUID = UUID.fromString("0000FFE2-0000-1000-8000-00805F9B34FB")
        val WORKOUT_CHARACTERISTIC_UUID: UUID = UUID.fromString("0000FFE3-0000-1000-8000-00805F9B34FB")
        val HRV_CHARACTERISTIC_UUID: UUID = UUID.fromString("0000FFE5-0000-1000-8000-00805F9B34FB")
        val SLEEP_STATE_CHARACTERISTIC_UUID: UUID = UUID.fromString("0000FFE6-0000-1000-8000-00805F9B34FB")
        val CCCD_UUID: UUID = UUID.fromString("00002902-0000-1000-8000-00805F9B34FB")
    }

    private val bluetoothManager = context.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager
    private val bluetoothAdapter: BluetoothAdapter? = bluetoothManager.adapter
    private var advertiser: BluetoothLeAdvertiser? = null
    private var gattServer: BluetoothGattServer? = null

    private val connectedDevices = mutableSetOf<BluetoothDevice>()
    private val subscribedCharacteristics = mutableMapOf<BluetoothDevice, MutableSet<UUID>>()
    private val preferences = context.getSharedPreferences("crosspulse_ble", Context.MODE_PRIVATE)

    private val _isAdvertising = MutableStateFlow(false)
    val isAdvertising: StateFlow<Boolean> = _isAdvertising.asStateFlow()

    private val _statusMessage = MutableStateFlow<String?>(null)
    val statusMessage: StateFlow<String?> = _statusMessage.asStateFlow()

    private val _isConnected = MutableStateFlow(false)
    val isConnected: StateFlow<Boolean> = _isConnected.asStateFlow()

    private val _connectedDeviceName = MutableStateFlow<String?>(null)
    val connectedDeviceName: StateFlow<String?> = _connectedDeviceName.asStateFlow()

    private var hrCharacteristic: BluetoothGattCharacteristic? = null
    private var stepsCharacteristic: BluetoothGattCharacteristic? = null
    private var workoutCharacteristic: BluetoothGattCharacteristic? = null
    private var hrvCharacteristic: BluetoothGattCharacteristic? = null
    private var sleepStateCharacteristic: BluetoothGattCharacteristic? = null
    private var latestSleepState = SleepStateReading(
        status = UserSleepStatus.UNKNOWN,
        stateChangedAtMillis = System.currentTimeMillis()
    )

    private val advertiseCallback = object : AdvertiseCallback() {
        override fun onStartSuccess(settingsInEffect: AdvertiseSettings?) {
            Log.d(TAG, "BLE Advertising started successfully")
            _isAdvertising.value = true
            _statusMessage.value = null
        }

        override fun onStartFailure(errorCode: Int) {
            failStart("Bluetooth advertising failed (code $errorCode)")
        }
    }

    private val gattServerCallback = object : BluetoothGattServerCallback() {
        override fun onServiceAdded(status: Int, service: BluetoothGattService) {
            if (service.uuid != SERVICE_UUID || gattServer == null) return
            if (!preferences.getBoolean(KEY_SHOULD_ADVERTISE, false)) return

            if (status != BluetoothGatt.GATT_SUCCESS) {
                failStart("Bluetooth service setup failed (status $status)")
                return
            }
            startBleAdvertising()
        }

        override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) {
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                Log.d(TAG, "Device connected: ${device.address}")
                connectedDevices.add(device)
                subscribedCharacteristics.getOrPut(device) { mutableSetOf() }
                _isConnected.value = true
                _connectedDeviceName.value = device.name ?: device.address
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                Log.d(TAG, "Device disconnected: ${device.address}")
                connectedDevices.remove(device)
                subscribedCharacteristics.remove(device)
                _isConnected.value = connectedDevices.isNotEmpty()
                if (connectedDevices.isEmpty()) {
                    _connectedDeviceName.value = null
                }
            }
        }

        override fun onDescriptorWriteRequest(
            device: BluetoothDevice,
            requestId: Int,
            descriptor: BluetoothGattDescriptor,
            preparedWrite: Boolean,
            responseNeeded: Boolean,
            offset: Int,
            value: ByteArray
        ) {
            if (descriptor.uuid == CCCD_UUID) {
                descriptor.value = value
                val characteristicUuid = descriptor.characteristic.uuid
                val isEnabled = value.contentEquals(BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE) ||
                    value.contentEquals(BluetoothGattDescriptor.ENABLE_INDICATION_VALUE)
                val deviceSubscriptions = subscribedCharacteristics.getOrPut(device) { mutableSetOf() }
                if (isEnabled) {
                    deviceSubscriptions.add(characteristicUuid)
                } else {
                    deviceSubscriptions.remove(characteristicUuid)
                }
                if (responseNeeded) {
                    gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)
                }
                Log.d(TAG, "Device ${device.address} ${if (isEnabled) "subscribed to" else "unsubscribed from"} $characteristicUuid")
                if (isEnabled) {
                    when (characteristicUuid) {
                        HRV_CHARACTERISTIC_UUID -> hrvCharacteristic?.let(::notifyCharacteristic)
                        SLEEP_STATE_CHARACTERISTIC_UUID -> {
                            Log.i(
                                TAG,
                                "Sleep-state subscribed by ${device.address}; sending ${latestSleepState.status}"
                            )
                            sleepStateCharacteristic?.let(::notifyCharacteristic)
                        }
                    }
                }
            }
        }

        override fun onCharacteristicReadRequest(
            device: BluetoothDevice,
            requestId: Int,
            offset: Int,
            characteristic: BluetoothGattCharacteristic
        ) {
            val value = if (characteristic.uuid == SLEEP_STATE_CHARACTERISTIC_UUID) {
                encodeSleepState(latestSleepState).also {
                    Log.i(
                        TAG,
                        "Serving sleep-state read to ${device.address}: ${latestSleepState.status}, " +
                            "payload=${it.joinToString("") { byte -> "%02X".format(byte) }}"
                    )
                }
            } else {
                characteristic.value ?: byteArrayOf()
            }
            gattServer?.sendResponse(
                device,
                requestId,
                BluetoothGatt.GATT_SUCCESS,
                offset,
                value
            )
        }

    }

    fun startAdvertisingAndServer() {
        if (_isAdvertising.value || gattServer != null) return

        if (bluetoothAdapter == null || !bluetoothAdapter.isEnabled) {
            failStart("Bluetooth is disabled or not available")
            return
        }

        try {
            preferences.edit().putBoolean(KEY_SHOULD_ADVERTISE, true).apply()
            _statusMessage.value = "Starting Bluetooth service…"
            advertiser = bluetoothAdapter.bluetoothLeAdvertiser
            if (advertiser == null) {
                failStart("Bluetooth advertising is not supported on this watch")
                return
            }

            gattServer = bluetoothManager.openGattServer(context, gattServerCallback)
            if (gattServer == null) {
                failStart("Could not open the Bluetooth GATT server")
                return
            }

            val serviceAdded = gattServer?.addService(setupGattService()) == true
            if (!serviceAdded) {
                failStart("Could not add the CrossPulse Bluetooth service")
            }
        } catch (e: SecurityException) {
            failStart("Bluetooth permission is missing: ${e.localizedMessage}", e)
        } catch (e: Exception) {
            failStart("Could not start Bluetooth: ${e.localizedMessage}", e)
        }
    }

    private fun startBleAdvertising() {
        val settings = AdvertiseSettings.Builder()
            .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_BALANCED)
            .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
            .setConnectable(true)
            .build()

        // Keep the 128-bit service UUID in the legacy advertisement without the device name,
        // which can push the payload over BLE's 31-byte limit on watches with long names.
        val data = AdvertiseData.Builder()
            .addServiceUuid(ParcelUuid(SERVICE_UUID))
            .build()

        advertiser?.startAdvertising(settings, data, advertiseCallback)
        Log.d(TAG, "Requested BLE advertising start after GATT service was added")
    }

    private fun failStart(message: String, error: Exception? = null) {
        Log.e(TAG, message, error)
        _isAdvertising.value = false
        _statusMessage.value = message
        gattServer?.close()
        gattServer = null
        advertiser = null
        connectedDevices.clear()
        subscribedCharacteristics.clear()
        _isConnected.value = false
        _connectedDeviceName.value = null
    }

    fun restoreAdvertisingIfRequested() {
        if (preferences.getBoolean(KEY_SHOULD_ADVERTISE, false)) {
            startAdvertisingAndServer()
        }
    }

    fun stopAdvertisingAndServer() {
        preferences.edit().putBoolean(KEY_SHOULD_ADVERTISE, false).apply()
        try {
            advertiser?.stopAdvertising(advertiseCallback)
        } catch (e: Exception) {
            Log.e(TAG, "Error stopping advertising", e)
        }
        _isAdvertising.value = false
        _statusMessage.value = null

        gattServer?.close()
        gattServer = null
        advertiser = null
        connectedDevices.clear()
        subscribedCharacteristics.clear()
        _isConnected.value = false
        _connectedDeviceName.value = null
    }

    private fun setupGattService(): BluetoothGattService {
        val service = BluetoothGattService(SERVICE_UUID, BluetoothGattService.SERVICE_TYPE_PRIMARY)

        // Heart Rate characteristic (Read + Notify)
        hrCharacteristic = BluetoothGattCharacteristic(
            HR_CHARACTERISTIC_UUID,
            BluetoothGattCharacteristic.PROPERTY_READ or BluetoothGattCharacteristic.PROPERTY_NOTIFY,
            BluetoothGattCharacteristic.PERMISSION_READ
        ).apply {
            addDescriptor(BluetoothGattDescriptor(CCCD_UUID, BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE))
        }

        // Steps characteristic (Read + Notify)
        stepsCharacteristic = BluetoothGattCharacteristic(
            STEPS_CHARACTERISTIC_UUID,
            BluetoothGattCharacteristic.PROPERTY_READ or BluetoothGattCharacteristic.PROPERTY_NOTIFY,
            BluetoothGattCharacteristic.PERMISSION_READ
        ).apply {
            addDescriptor(BluetoothGattDescriptor(CCCD_UUID, BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE))
        }

        // Workout characteristic (Read + Notify)
        workoutCharacteristic = BluetoothGattCharacteristic(
            WORKOUT_CHARACTERISTIC_UUID,
            BluetoothGattCharacteristic.PROPERTY_READ or BluetoothGattCharacteristic.PROPERTY_NOTIFY,
            BluetoothGattCharacteristic.PERMISSION_READ
        ).apply {
            addDescriptor(BluetoothGattDescriptor(CCCD_UUID, BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE))
        }

        hrvCharacteristic = BluetoothGattCharacteristic(
            HRV_CHARACTERISTIC_UUID,
            BluetoothGattCharacteristic.PROPERTY_READ or BluetoothGattCharacteristic.PROPERTY_NOTIFY,
            BluetoothGattCharacteristic.PERMISSION_READ
        ).apply {
            addDescriptor(BluetoothGattDescriptor(CCCD_UUID, BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE))
        }

        sleepStateCharacteristic = BluetoothGattCharacteristic(
            SLEEP_STATE_CHARACTERISTIC_UUID,
            BluetoothGattCharacteristic.PROPERTY_READ or BluetoothGattCharacteristic.PROPERTY_NOTIFY,
            BluetoothGattCharacteristic.PERMISSION_READ
        ).apply {
            value = encodeSleepState(latestSleepState)
            addDescriptor(BluetoothGattDescriptor(CCCD_UUID, BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE))
        }

        service.addCharacteristic(hrCharacteristic)
        service.addCharacteristic(stepsCharacteristic)
        service.addCharacteristic(workoutCharacteristic)
        service.addCharacteristic(hrvCharacteristic)
        service.addCharacteristic(sleepStateCharacteristic)

        return service
    }

    fun notifyHeartRate(bpm: Int) {
        val char = hrCharacteristic ?: return
        val buffer = ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(bpm).array()
        char.value = buffer
        notifyCharacteristic(char)
    }

    fun notifySteps(steps: Int) {
        val char = stepsCharacteristic ?: return
        val buffer = ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(steps).array()
        char.value = buffer
        notifyCharacteristic(char)
    }

    fun notifyWorkout(workoutName: String, durationSeconds: Long) {
        val char = workoutCharacteristic ?: return
        val payload = "$workoutName:$durationSeconds".toByteArray(Charsets.UTF_8)
        char.value = payload
        notifyCharacteristic(char)
    }

    fun notifyHrvReading(reading: HrvReading) {
        val char = hrvCharacteristic ?: return
        val hrvHundredths = (reading.rmssdMillis * 100)
            .toInt()
            .coerceIn(0, 0xFFFF)
        val payload = ByteBuffer.allocate(6)
            .order(ByteOrder.LITTLE_ENDIAN)
            .putInt((reading.sampledAtMillis / 1000L).toInt())
            .putShort(hrvHundredths.toShort())
            .array()
        char.value = payload
        notifyCharacteristic(char)
    }

    fun notifySleepState(reading: SleepStateReading) {
        latestSleepState = if (
            reading.status == UserSleepStatus.UNKNOWN && reading.stateChangedAtMillis <= 0
        ) {
            reading.copy(stateChangedAtMillis = System.currentTimeMillis())
        } else {
            reading
        }
        val char = sleepStateCharacteristic ?: return
        char.value = encodeSleepState(latestSleepState)
        Log.i(
            TAG,
            "Sleep-state value updated: ${latestSleepState.status} at ${latestSleepState.stateChangedAtMillis}, " +
                "payload=${char.value.joinToString("") { byte -> "%02X".format(byte) }}"
        )
        notifyCharacteristic(char)
    }

    private fun encodeSleepState(reading: SleepStateReading): ByteArray {
        val statusCode = when (reading.status) {
            UserSleepStatus.UNKNOWN -> 0
            UserSleepStatus.AWAKE -> 1
            UserSleepStatus.ASLEEP -> 2
        }
        return ByteBuffer.allocate(5)
            .order(ByteOrder.LITTLE_ENDIAN)
            .put(statusCode.toByte())
            .putInt((reading.stateChangedAtMillis / 1000L).coerceAtLeast(1L).toInt())
            .array()
    }

    @Suppress("DEPRECATION")
    private fun notifyCharacteristic(characteristic: BluetoothGattCharacteristic) {
        val server = gattServer ?: return
        val value = characteristic.value ?: return
        for (device in connectedDevices.toList()) {
            val status = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.TIRAMISU) {
                server.notifyCharacteristicChanged(device, characteristic, false, value)
            } else {
                @Suppress("DEPRECATION")
                server.notifyCharacteristicChanged(device, characteristic, false)
                BluetoothGatt.GATT_SUCCESS
            }
            if (status != BluetoothGatt.GATT_SUCCESS) {
                Log.w(TAG, "Notification failed for ${characteristic.uuid}: status=$status")
            } else if (characteristic.uuid == SLEEP_STATE_CHARACTERISTIC_UUID) {
                Log.d(TAG, "Sleep-state notification queued for ${device.address}")
            }
        }
    }
}
