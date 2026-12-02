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

        // Custom GATT Service & Characteristics for iOS integration
        val SERVICE_UUID: UUID = UUID.fromString("0000FFE0-0000-1000-8000-00805F9B34FB")
        val HR_CHARACTERISTIC_UUID: UUID = UUID.fromString("0000FFE1-0000-1000-8000-00805F9B34FB")
        val STEPS_CHARACTERISTIC_UUID: UUID = UUID.fromString("0000FFE2-0000-1000-8000-00805F9B34FB")
        val WORKOUT_CHARACTERISTIC_UUID: UUID = UUID.fromString("0000FFE3-0000-1000-8000-00805F9B34FB")
        val CCCD_UUID: UUID = UUID.fromString("00002902-0000-1000-8000-00805F9B34FB")
    }

    private val bluetoothManager = context.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager
    private val bluetoothAdapter: BluetoothAdapter? = bluetoothManager.adapter
    private var advertiser: BluetoothLeAdvertiser? = null
    private var gattServer: BluetoothGattServer? = null

    private val connectedDevices = mutableSetOf<BluetoothDevice>()

    private val _isAdvertising = MutableStateFlow(false)
    val isAdvertising: StateFlow<Boolean> = _isAdvertising.asStateFlow()

    private val _isConnected = MutableStateFlow(false)
    val isConnected: StateFlow<Boolean> = _isConnected.asStateFlow()

    private val _connectedDeviceName = MutableStateFlow<String?>(null)
    val connectedDeviceName: StateFlow<String?> = _connectedDeviceName.asStateFlow()

    private var hrCharacteristic: BluetoothGattCharacteristic? = null
    private var stepsCharacteristic: BluetoothGattCharacteristic? = null
    private var workoutCharacteristic: BluetoothGattCharacteristic? = null

    private val advertiseCallback = object : AdvertiseCallback() {
        override fun onStartSuccess(settingsInEffect: AdvertiseSettings?) {
            Log.d(TAG, "BLE Advertising started successfully")
            _isAdvertising.value = true
        }

        override fun onStartFailure(errorCode: Int) {
            Log.e(TAG, "BLE Advertising failed with error code: $errorCode")
            _isAdvertising.value = false
        }
    }

    private val gattServerCallback = object : BluetoothGattServerCallback() {
        override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) {
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                Log.d(TAG, "Device connected: ${device.address}")
                connectedDevices.add(device)
                _isConnected.value = true
                _connectedDeviceName.value = device.name ?: device.address
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                Log.d(TAG, "Device disconnected: ${device.address}")
                connectedDevices.remove(device)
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
                if (responseNeeded) {
                    gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)
                }
                Log.d(TAG, "iOS Client subscribed to notifications for device: ${device.address}")
            }
        }

        override fun onCharacteristicReadRequest(
            device: BluetoothDevice,
            requestId: Int,
            offset: Int,
            characteristic: BluetoothGattCharacteristic
        ) {
            gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, characteristic.value)
        }
    }

    fun startAdvertisingAndServer() {
        if (bluetoothAdapter == null || !bluetoothAdapter.isEnabled) {
            Log.e(TAG, "Bluetooth adapter is disabled or not available")
            return
        }

        try {
            // Setup GATT Server
            gattServer = bluetoothManager.openGattServer(context, gattServerCallback)
            setupGattService()

            // Setup Advertiser
            advertiser = bluetoothAdapter.bluetoothLeAdvertiser
            if (advertiser == null) {
                Log.e(TAG, "BLE Advertiser is not supported on this device")
                return
            }

            val settings = AdvertiseSettings.Builder()
                .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_BALANCED)
                .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
                .setConnectable(true)
                .build()

            val data = AdvertiseData.Builder()
                .setIncludeDeviceName(true)
                .addServiceUuid(ParcelUuid(SERVICE_UUID))
                .build()

            advertiser?.startAdvertising(settings, data, advertiseCallback)
            Log.d(TAG, "Requested BLE advertising start...")
        } catch (e: SecurityException) {
            Log.e(TAG, "SecurityException starting BLE advertising: missing Bluetooth permissions", e)
        } catch (e: Exception) {
            Log.e(TAG, "Exception starting BLE advertising", e)
        }
    }

    fun stopAdvertisingAndServer() {
        try {
            advertiser?.stopAdvertising(advertiseCallback)
        } catch (e: Exception) {
            Log.e(TAG, "Error stopping advertising", e)
        }
        _isAdvertising.value = false

        gattServer?.close()
        gattServer = null
        connectedDevices.clear()
        _isConnected.value = false
        _connectedDeviceName.value = null
    }

    private fun setupGattService() {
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

        service.addCharacteristic(hrCharacteristic)
        service.addCharacteristic(stepsCharacteristic)
        service.addCharacteristic(workoutCharacteristic)

        gattServer?.addService(service)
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

    @Suppress("DEPRECATION")
    private fun notifyCharacteristic(characteristic: BluetoothGattCharacteristic) {
        val server = gattServer ?: return
        for (device in connectedDevices) {
            server.notifyCharacteristicChanged(device, characteristic, false)
        }
    }
}
