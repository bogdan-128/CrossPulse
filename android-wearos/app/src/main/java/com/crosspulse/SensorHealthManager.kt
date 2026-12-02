package com.crosspulse

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.util.Log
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

class SensorHealthManager(context: Context) : SensorEventListener {

    private val sensorManager = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager

    private val heartRateSensor: Sensor? = sensorManager.getDefaultSensor(Sensor.TYPE_HEART_RATE)
    private val stepCounterSensor: Sensor? = sensorManager.getDefaultSensor(Sensor.TYPE_STEP_COUNTER)

    private val _heartRate = MutableStateFlow(0)
    val heartRate: StateFlow<Int> = _heartRate.asStateFlow()

    private val _stepCount = MutableStateFlow(0)
    val stepCount: StateFlow<Int> = _stepCount.asStateFlow()

    private val _workoutState = MutableStateFlow(WorkoutState())
    val workoutState: StateFlow<WorkoutState> = _workoutState.asStateFlow()

    private val _isSimulating = MutableStateFlow(false)
    val isSimulating: StateFlow<Boolean> = _isSimulating.asStateFlow()

    private var initialStepCount = -1
    private var workoutJob: Job? = null
    private var simulationJob: Job? = null
    private val scope = CoroutineScope(Dispatchers.Default)

    fun startListening() {
        try {
            heartRateSensor?.let {
                sensorManager.registerListener(this, it, SensorManager.SENSOR_DELAY_NORMAL)
            } ?: Log.w("SensorHealthManager", "Heart Rate sensor not available")

            stepCounterSensor?.let {
                sensorManager.registerListener(this, it, SensorManager.SENSOR_DELAY_NORMAL)
            } ?: Log.w("SensorHealthManager", "Step Counter sensor not available")
        } catch (e: SecurityException) {
            Log.e("SensorHealthManager", "SecurityException registering sensors: missing BODY_SENSORS permission", e)
        }
    }

    fun stopListening() {
        try {
            sensorManager.unregisterListener(this)
        } catch (e: Exception) {
            Log.e("SensorHealthManager", "Error unregistering sensor listener", e)
        }
        stopWorkout()
        stopSimulation()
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
                _heartRate.value = simulatedBpm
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
                val hr = event.values.firstOrNull()?.toInt() ?: 0
                if (hr > 0) {
                    _heartRate.value = hr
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
