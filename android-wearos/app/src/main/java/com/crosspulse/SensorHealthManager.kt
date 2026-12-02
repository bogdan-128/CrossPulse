package com.crosspulse

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.util.Log
import androidx.health.services.client.HealthServices
import androidx.health.services.client.MeasureCallback
import androidx.health.services.client.MeasureClient
import androidx.health.services.client.PassiveListenerCallback
import androidx.health.services.client.data.Availability
import androidx.health.services.client.data.DataPointContainer
import androidx.health.services.client.data.DataType
import androidx.health.services.client.data.DeltaDataType
import androidx.health.services.client.data.PassiveListenerConfig
import androidx.health.services.client.data.UserActivityInfo
import androidx.health.services.client.data.UserActivityState
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlin.random.Random

enum class WorkoutType {
    IDLE, WALKING, RUNNING, CYCLING
}

data class WorkoutState(
    val type: WorkoutType = WorkoutType.IDLE,
    val durationSeconds: Long = 0,
    val activeCalories: Int = 0
)

data class HeartRateReading(
    val bpm: Int = 0,
    val sampledAtMillis: Long = 0
)

class SensorHealthManager(context: Context) : SensorEventListener {

    private val appContext = context.applicationContext
    private val sensorManager = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private val heartRateSensor: Sensor? = sensorManager.getDefaultSensor(Sensor.TYPE_HEART_RATE)
    private val stepCounterSensor: Sensor? = sensorManager.getDefaultSensor(Sensor.TYPE_STEP_COUNTER)
    private val heartRatePermission = if (Build.VERSION.SDK_INT >= 36) {
        "android.permission.health.READ_HEART_RATE"
    } else {
        Manifest.permission.BODY_SENSORS
    }

    private val measureClient: MeasureClient = HealthServices.getClient(appContext).measureClient
    private val passiveMonitoringClient = HealthServices.getClient(appContext).passiveMonitoringClient

    private val _heartRate = MutableStateFlow(HeartRateReading())
    val heartRate: StateFlow<HeartRateReading> = _heartRate.asStateFlow()

    private val _stepCount = MutableStateFlow(0)
    val stepCount: StateFlow<Int> = _stepCount.asStateFlow()

    private val _workoutState = MutableStateFlow(WorkoutState())
    val workoutState: StateFlow<WorkoutState> = _workoutState.asStateFlow()

    private val _isSimulating = MutableStateFlow(false)
    val isSimulating: StateFlow<Boolean> = _isSimulating.asStateFlow()

    private val _sleepState = MutableStateFlow(SleepStateReading())
    val sleepState: StateFlow<SleepStateReading> = _sleepState.asStateFlow()

    private val _sleepStateMonitoringStatus = MutableStateFlow("Waiting for Health Services")
    val sleepStateMonitoringStatus: StateFlow<String> = _sleepStateMonitoringStatus.asStateFlow()

    private var initialStepCount = -1
    private var workoutJob: Job? = null
    private var simulationJob: Job? = null
    private var isMonitoring = false
    private var isStepCounterRegistered = false
    private var isHeartRateSensorRegistered = false
    private var isMeasureCallbackRegistrationPending = false
    private var isMeasureCallbackRegistered = false
    private var isPassiveCallbackRegistrationPending = false
    private var isPassiveCallbackRegistered = false
    private val scope = CoroutineScope(Dispatchers.Main)

    private val heartRateCallback = object : MeasureCallback {
        override fun onRegistered() {
            isMeasureCallbackRegistrationPending = false
            if (isMonitoring) {
                isMeasureCallbackRegistered = true
                Log.d("SensorHealthManager", "Health Services heart rate callback registered")
            } else {
                unregisterHealthServicesCallback()
            }
        }

        override fun onRegistrationFailed(throwable: Throwable) {
            isMeasureCallbackRegistrationPending = false
            Log.e(
                "SensorHealthManager",
                "Health Services heart rate registration failed; using SensorManager fallback",
                throwable
            )
        }

        override fun onDataReceived(data: DataPointContainer) {
            val hrSamples = data.getData(DataType.HEART_RATE_BPM)
            val latest = hrSamples.lastOrNull()?.value
            if (latest != null && latest > 0) {
                publishHeartRate(latest.toInt())
                Log.d("SensorHealthManager", "Health Services HR received: ${latest.toInt()}")
            }
        }

        override fun onAvailabilityChanged(dataType: DeltaDataType<*, *>, availability: Availability) {
            Log.d("SensorHealthManager", "HR Availability changed: $availability")
        }
    }

    private val passiveListenerCallback = object : PassiveListenerCallback {
        override fun onRegistered() {
            isPassiveCallbackRegistrationPending = false
            if (isMonitoring) {
                isPassiveCallbackRegistered = true
                _sleepStateMonitoringStatus.value = "Listening for asleep/awake updates"
                Log.d("SensorHealthManager", "Health Services sleep-state callback registered")
            } else {
                unregisterPassiveCallback()
            }
        }

        override fun onRegistrationFailed(throwable: Throwable) {
            isPassiveCallbackRegistrationPending = false
            _sleepStateMonitoringStatus.value =
                "Sleep detection unavailable: ${throwable.localizedMessage ?: "Health Services registration failed"}"
            Log.e("SensorHealthManager", "Health Services sleep-state registration failed", throwable)
        }

        override fun onPermissionLost() {
            isPassiveCallbackRegistered = false
            _sleepStateMonitoringStatus.value = "Activity recognition permission lost"
            Log.e("SensorHealthManager", "Activity recognition permission lost for sleep-state monitoring")
        }

        override fun onUserActivityInfoReceived(info: UserActivityInfo) {
            val status = when (info.userActivityState) {
                UserActivityState.USER_ACTIVITY_ASLEEP -> UserSleepStatus.ASLEEP
                UserActivityState.USER_ACTIVITY_PASSIVE,
                UserActivityState.USER_ACTIVITY_EXERCISE -> UserSleepStatus.AWAKE
                else -> UserSleepStatus.UNKNOWN
            }
            _sleepState.value = SleepStateReading(status, info.stateChangeTime.toEpochMilli())
            _sleepStateMonitoringStatus.value = when (status) {
                UserSleepStatus.ASLEEP -> "Health Services detected asleep"
                UserSleepStatus.AWAKE -> "Health Services detected awake"
                UserSleepStatus.UNKNOWN -> "Health Services state is unknown"
            }
            Log.i("SensorHealthManager", "Health Services user state: $status")
        }
    }

    fun startListening() {
        isMonitoring = true

        if (!isStepCounterRegistered &&
            appContext.checkSelfPermission(Manifest.permission.ACTIVITY_RECOGNITION) == PackageManager.PERMISSION_GRANTED
        ) {
            stepCounterSensor?.let { sensor ->
                try {
                    isStepCounterRegistered =
                        sensorManager.registerListener(this, sensor, SensorManager.SENSOR_DELAY_NORMAL)
                    if (!isStepCounterRegistered) {
                        Log.w("SensorHealthManager", "Failed to register step counter sensor")
                    }
                } catch (e: SecurityException) {
                    Log.e("SensorHealthManager", "SecurityException registering step sensor", e)
                }
            } ?: Log.w("SensorHealthManager", "Step counter sensor not available")
        }

        registerPassiveSleepStateCallback()

        if (appContext.checkSelfPermission(heartRatePermission) != PackageManager.PERMISSION_GRANTED) {
            Log.w("SensorHealthManager", "Heart-rate permission is not granted; skipping heart rate sensors")
            return
        }

        if (!isHeartRateSensorRegistered) {
            heartRateSensor?.let { sensor ->
                try {
                    isHeartRateSensorRegistered =
                        sensorManager.registerListener(this, sensor, SensorManager.SENSOR_DELAY_NORMAL)
                    if (!isHeartRateSensorRegistered) {
                        Log.w("SensorHealthManager", "Failed to register heart rate sensor")
                    }
                } catch (e: SecurityException) {
                    Log.e("SensorHealthManager", "SecurityException registering heart rate sensor", e)
                }
            } ?: Log.w("SensorHealthManager", "Heart rate sensor not available through SensorManager")
        }

        if (!isMeasureCallbackRegistered && !isMeasureCallbackRegistrationPending) {
            try {
                isMeasureCallbackRegistrationPending = true
                measureClient.registerMeasureCallback(DataType.HEART_RATE_BPM, heartRateCallback)
            } catch (e: Exception) {
                isMeasureCallbackRegistrationPending = false
                Log.e("SensorHealthManager", "Failed to register Health Services heart rate callback", e)
            }
        }
    }

    fun stopListening() {
        isMonitoring = false
        try {
            sensorManager.unregisterListener(this)
            isStepCounterRegistered = false
            isHeartRateSensorRegistered = false
        } catch (e: Exception) {
            Log.e("SensorHealthManager", "Error unregistering sensor listener", e)
        }

        if (isMeasureCallbackRegistered) {
            unregisterHealthServicesCallback()
        }
        isMeasureCallbackRegistered = false
        if (isPassiveCallbackRegistered) {
            unregisterPassiveCallback()
        }
        isPassiveCallbackRegistered = false

        stopWorkout()
        stopSimulation()
    }

    private fun registerPassiveSleepStateCallback() {
        if (appContext.checkSelfPermission(Manifest.permission.ACTIVITY_RECOGNITION) != PackageManager.PERMISSION_GRANTED) {
            _sleepStateMonitoringStatus.value = "Activity recognition permission is required"
            Log.w("SensorHealthManager", "Activity-recognition permission is not granted; skipping sleep-state monitoring")
            return
        }
        if (isPassiveCallbackRegistered || isPassiveCallbackRegistrationPending) return

        try {
            isPassiveCallbackRegistrationPending = true
            val config = PassiveListenerConfig.builder()
                .setShouldUserActivityInfoBeRequested(true)
                .build()
            passiveMonitoringClient.setPassiveListenerCallback(config, passiveListenerCallback)
        } catch (e: Exception) {
            isPassiveCallbackRegistrationPending = false
            _sleepStateMonitoringStatus.value =
                "Sleep detection unavailable: ${e.localizedMessage ?: "Health Services registration failed"}"
            Log.e("SensorHealthManager", "Failed to register Health Services sleep-state callback", e)
        }
    }

    private fun unregisterPassiveCallback() {
        try {
            val unregistration = passiveMonitoringClient.clearPassiveListenerCallbackAsync()
            unregistration.addListener({
                try {
                    unregistration.get()
                } catch (e: Exception) {
                    Log.e("SensorHealthManager", "Sleep-state callback unregistration failed", e.cause ?: e)
                }
            }, appContext.mainExecutor)
        } catch (e: Exception) {
            Log.e("SensorHealthManager", "Error unregistering sleep-state callback", e)
        }
    }

    private fun unregisterHealthServicesCallback() {
        try {
            val unregistration =
                measureClient.unregisterMeasureCallbackAsync(DataType.HEART_RATE_BPM, heartRateCallback)
            unregistration.addListener({
                try {
                    unregistration.get()
                } catch (e: Exception) {
                    Log.e("SensorHealthManager", "Health Services callback unregistration failed", e.cause ?: e)
                }
            }, appContext.mainExecutor)
        } catch (e: Exception) {
            Log.e("SensorHealthManager", "Error unregistering Health Services callback", e)
        }
    }

    private fun publishHeartRate(bpm: Int) {
        val nextTimestamp = maxOf(System.currentTimeMillis(), _heartRate.value.sampledAtMillis + 1)
        _heartRate.value = HeartRateReading(bpm, nextTimestamp)
    }

    fun toggleSimulation() {
        if (_isSimulating.value) {
            stopSimulation()
        } else {
            startSimulation()
        }
    }

    fun startSimulation() {
        _isSimulating.value = true
        startWorkout(WorkoutType.WALKING)

        simulationJob?.cancel()
        simulationJob = scope.launch {
            var currentSteps = if (_stepCount.value > 0) _stepCount.value else 1200
            while (isActive) {
                delay(1500)
                currentSteps += Random.nextInt(2, 6)
                _stepCount.value = currentSteps

                val simulatedBpm = Random.nextInt(95, 119)
                publishHeartRate(simulatedBpm)
            }
        }
    }

    fun stopSimulation() {
        simulationJob?.cancel()
        simulationJob = null
        _isSimulating.value = false
    }

    fun startWorkout(type: WorkoutType) {
        if (type == WorkoutType.IDLE) {
            stopWorkout()
            return
        }
        workoutJob?.cancel()
        _workoutState.value = WorkoutState(type = type, durationSeconds = 0, activeCalories = 0)

        workoutJob = scope.launch {
            var seconds = 0L
            while (isActive) {
                delay(1000)
                seconds++
                val estCalories = (seconds * 0.15).toInt()
                _workoutState.value = _workoutState.value.copy(
                    durationSeconds = seconds,
                    activeCalories = estCalories
                )
            }
        }
    }

    fun stopWorkout() {
        workoutJob?.cancel()
        workoutJob = null
        _workoutState.value = WorkoutState(type = WorkoutType.IDLE)
    }

    override fun onSensorChanged(event: SensorEvent?) {
        if (_isSimulating.value) return

        event ?: return
        when (event.sensor.type) {
            Sensor.TYPE_HEART_RATE -> {
                val bpm = event.values.firstOrNull()?.toInt() ?: 0
                if (bpm > 0) {
                    publishHeartRate(bpm)
                    Log.d("SensorHealthManager", "SensorManager HR received: $bpm")
                }
            }
            Sensor.TYPE_STEP_COUNTER -> {
                val totalSteps = event.values.firstOrNull()?.toInt() ?: 0
                if (initialStepCount < 0) {
                    initialStepCount = totalSteps
                }
                _stepCount.value = totalSteps
            }
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
}
