package com.crosspulse

import android.app.Application
import android.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch

class CrossPulseApplication : Application() {
    lateinit var runtime: CrossPulseRuntime
        private set

    override fun onCreate() {
        super.onCreate()
        runtime = CrossPulseRuntime(this)
    }
}

class CrossPulseRuntime(context: Application) {
    val healthDataRepository = HealthDataRepository(context)
    val bleServer = HealthBleServer(context)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var dataForwardingJob: Job? = null

    fun startMonitoring() {
        healthDataRepository.startMonitoring()
        if (dataForwardingJob?.isActive == true) return

        dataForwardingJob = scope.launch {
            launch {
                healthDataRepository.heartRate.collect { reading ->
                    if (reading.bpm > 0) bleServer.notifyHeartRate(reading.bpm)
                }
            }
            launch {
                healthDataRepository.stepCount.collect { steps ->
                    if (steps > 0) bleServer.notifySteps(steps)
                }
            }
            launch {
                healthDataRepository.workoutState.collect { workout ->
                    bleServer.notifyWorkout(workout.type.name, workout.durationSeconds)
                }
            }
            launch {
                healthDataRepository.sleepState.collect { sleepState ->
                    Log.i(
                        "CrossPulseRuntime",
                        "Forwarding sleep state to BLE: ${sleepState.status} at ${sleepState.stateChangedAtMillis}"
                    )
                    bleServer.notifySleepState(sleepState)
                }
            }
        }
    }

    fun stopMonitoring() {
        dataForwardingJob?.cancel()
        dataForwardingJob = null
        healthDataRepository.stopMonitoring()
        bleServer.stopAdvertisingAndServer()
    }

}
