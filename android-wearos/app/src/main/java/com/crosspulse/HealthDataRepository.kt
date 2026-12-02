package com.crosspulse

import android.content.Context
import kotlinx.coroutines.flow.StateFlow

/**
 * Repository delegating to SensorHealthManager for hardware sensors and simulation on Wear OS.
 */
class HealthDataRepository(context: Context) {
    private val sensorHealthManager = SensorHealthManager(context)

    val heartRate: StateFlow<Int> = sensorHealthManager.heartRate
    val stepCount: StateFlow<Int> = sensorHealthManager.stepCount
    val workoutState: StateFlow<WorkoutState> = sensorHealthManager.workoutState
    val isSimulating: StateFlow<Boolean> = sensorHealthManager.isSimulating

    fun startMonitoring() {
        sensorHealthManager.startListening()
    }

    fun stopMonitoring() {
        sensorHealthManager.stopListening()
    }

    fun startWorkout(type: WorkoutType) {
        sensorHealthManager.startWorkout(type)
    }

    fun stopWorkout() {
        sensorHealthManager.stopWorkout()
    }

    fun toggleSimulation() {
        sensorHealthManager.toggleSimulation()
    }
}
