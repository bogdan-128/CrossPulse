package com.crosspulse.presentation

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.wear.compose.foundation.lazy.TransformingLazyColumn
import androidx.wear.compose.foundation.lazy.rememberTransformingLazyColumnState
import androidx.wear.compose.material3.AppScaffold
import androidx.wear.compose.material3.Button
import androidx.wear.compose.material3.ButtonDefaults
import androidx.wear.compose.material3.Card
import androidx.wear.compose.material3.ListHeader
import androidx.wear.compose.material3.MaterialTheme
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.SurfaceTransformation
import androidx.wear.compose.material3.Text
import androidx.wear.compose.material3.lazy.rememberTransformationSpec
import androidx.wear.compose.material3.lazy.transformedHeight
import com.crosspulse.CrossPulseApplication
import com.crosspulse.HealthBleServer
import com.crosspulse.HealthDataRepository
import com.crosspulse.UserSleepStatus
import com.crosspulse.WearHealthService
import com.crosspulse.WorkoutType
import com.crosspulse.presentation.theme.CrossPulseTheme

class MainActivity : ComponentActivity() {

    private lateinit var repository: HealthDataRepository
    private lateinit var bleServer: HealthBleServer

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val runtime = (application as CrossPulseApplication).runtime
        repository = runtime.healthDataRepository
        bleServer = runtime.bleServer

        setContent {
            CrossPulseTheme {
                CrossPulseWearApp(repository = repository, bleServer = bleServer)
            }
        }
    }

    override fun onStart() {
        super.onStart()
        val heartRatePermission = if (Build.VERSION.SDK_INT >= 36) {
            "android.permission.health.READ_HEART_RATE"
        } else {
            Manifest.permission.BODY_SENSORS
        }
        val hasBluetoothPermission = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
        if (
            checkSelfPermission(heartRatePermission) == PackageManager.PERMISSION_GRANTED &&
            checkSelfPermission(Manifest.permission.ACTIVITY_RECOGNITION) == PackageManager.PERMISSION_GRANTED &&
            hasBluetoothPermission
        ) {
            WearHealthService.start(this)
        }
    }

}

@Composable
fun CrossPulseWearApp(
    repository: HealthDataRepository,
    bleServer: HealthBleServer
) {
    val context = LocalContext.current

    val heartRatePermission = if (Build.VERSION.SDK_INT >= 36) {
        "android.permission.health.READ_HEART_RATE"
    } else {
        Manifest.permission.BODY_SENSORS
    }

    val heartRateReading by repository.heartRate.collectAsState()
    val heartRate = heartRateReading.bpm
    val stepCount by repository.stepCount.collectAsState()
    val workoutState by repository.workoutState.collectAsState()
    val isSimulating by repository.isSimulating.collectAsState()
    val sleepState by repository.sleepState.collectAsState()
    val sleepStateMonitoringStatus by repository.sleepStateMonitoringStatus.collectAsState()
    var heartRatePermissionGranted by remember {
        mutableStateOf(
            ContextCompat.checkSelfPermission(context, heartRatePermission) ==
                PackageManager.PERMISSION_GRANTED
        )
    }
    var requiredPermissionsGranted by remember { mutableStateOf(false) }

    val isAdvertising by bleServer.isAdvertising.collectAsState()
    val isConnected by bleServer.isConnected.collectAsState()
    val connectedDeviceName by bleServer.connectedDeviceName.collectAsState()
    val bleStatusMessage by bleServer.statusMessage.collectAsState()

    val requiredPermissions = remember {
        mutableListOf(
            Manifest.permission.ACTIVITY_RECOGNITION
        ).apply {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                add(Manifest.permission.BLUETOOTH_ADVERTISE)
                add(Manifest.permission.BLUETOOTH_CONNECT)
                add(Manifest.permission.BLUETOOTH_SCAN)
            }
        }.toTypedArray()
    }

    val heartRatePermissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission()
    ) { granted ->
        heartRatePermissionGranted = granted ||
            ContextCompat.checkSelfPermission(context, heartRatePermission) ==
            PackageManager.PERMISSION_GRANTED
    }

    val permissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestMultiplePermissions()
    ) { _ ->
        requiredPermissionsGranted = requiredPermissions.all {
            ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED
        }
    }

    LaunchedEffect(Unit) {
        heartRatePermissionGranted =
            ContextCompat.checkSelfPermission(context, heartRatePermission) ==
                PackageManager.PERMISSION_GRANTED
        if (!heartRatePermissionGranted) {
            heartRatePermissionLauncher.launch(heartRatePermission)
        }
    }

    LaunchedEffect(heartRatePermissionGranted) {
        if (!heartRatePermissionGranted) return@LaunchedEffect

        val ungranted = requiredPermissions.filter {
            ContextCompat.checkSelfPermission(context, it) != PackageManager.PERMISSION_GRANTED
        }
        if (ungranted.isNotEmpty()) {
            permissionLauncher.launch(ungranted.toTypedArray())
        } else {
            requiredPermissionsGranted = true
        }
    }

    LaunchedEffect(heartRatePermissionGranted, requiredPermissionsGranted) {
        if (heartRatePermissionGranted && requiredPermissionsGranted) {
            WearHealthService.start(context)
        }
    }

    AppScaffold {
        val listState = rememberTransformingLazyColumnState()
        val transformationSpec = rememberTransformationSpec()

        ScreenScaffold(scrollState = listState) { contentPadding ->
            TransformingLazyColumn(
                contentPadding = contentPadding,
                state = listState,
                modifier = Modifier.fillMaxSize()
            ) {
                // Header
                item {
                    ListHeader(
                        modifier = Modifier.fillMaxWidth().transformedHeight(this, transformationSpec),
                        transformation = SurfaceTransformation(transformationSpec)
                    ) {
                        Text(
                            text = "CrossPulse Wear",
                            style = MaterialTheme.typography.titleMedium
                        )
                    }
                }

                if (!heartRatePermissionGranted) {
                    item {
                        Card(
                            onClick = {
                                heartRatePermissionLauncher.launch(heartRatePermission)
                            },
                            modifier = Modifier.fillMaxWidth().transformedHeight(this, transformationSpec),
                            transformation = SurfaceTransformation(transformationSpec)
                        ) {
                            Column(modifier = Modifier.padding(8.dp)) {
                                Text(
                                    text = "HEART RATE PERMISSION REQUIRED",
                                    style = MaterialTheme.typography.labelSmall,
                                    color = Color(0xFFFF5252)
                                )
                                Spacer(modifier = Modifier.height(2.dp))
                                Text(
                                    text = "Tap to allow heart rate access",
                                    style = MaterialTheme.typography.bodySmall
                                )
                            }
                        }
                    }
                }

                // Bluetooth & Pairing Settings Card
                item {
                    Card(
                        onClick = {
                            val allBleGranted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                ContextCompat.checkSelfPermission(context, Manifest.permission.BLUETOOTH_ADVERTISE) == PackageManager.PERMISSION_GRANTED &&
                                ContextCompat.checkSelfPermission(context, Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
                            } else {
                                true
                            }
                            if (!allBleGranted) {
                                val ungranted = requiredPermissions.filter {
                                    ContextCompat.checkSelfPermission(context, it) != PackageManager.PERMISSION_GRANTED
                                }
                                if (ungranted.isNotEmpty()) {
                                    permissionLauncher.launch(ungranted.toTypedArray())
                                }
                            } else {
                                if (!isAdvertising) {
                                    bleServer.startAdvertisingAndServer()
                                } else {
                                    bleServer.stopAdvertisingAndServer()
                                }
                            }
                        },
                        modifier = Modifier.fillMaxWidth().transformedHeight(this, transformationSpec),
                        transformation = SurfaceTransformation(transformationSpec)
                    ) {
                        Column(modifier = Modifier.padding(8.dp)) {
                            Text(
                                text = "Bluetooth Pairing",
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            Spacer(modifier = Modifier.height(4.dp))
                            val statusText = when {
                                isConnected -> "Connected: ${connectedDeviceName ?: "iOS App"}"
                                isAdvertising -> "Advertising — connect from the phone app"
                                bleStatusMessage != null -> bleStatusMessage!!
                                else -> "Offline (tap to advertise)"
                            }
                            val statusColor = when {
                                isConnected -> Color(0xFF4CAF50)
                                isAdvertising -> Color(0xFFFF9800)
                                bleStatusMessage?.startsWith("Starting") == true -> Color(0xFFFF9800)
                                else -> Color(0xFFE57373)
                            }
                            Text(
                                text = statusText,
                                style = MaterialTheme.typography.bodySmall,
                                color = statusColor
                            )
                        }
                    }
                }

                // Emulator Walking Simulation Toggle Button
                item {
                    Button(
                        onClick = { repository.toggleSimulation() },
                        modifier = Modifier.fillMaxWidth().transformedHeight(this, transformationSpec),
                        transformation = SurfaceTransformation(transformationSpec),
                        colors = ButtonDefaults.buttonColors(
                            containerColor = if (isSimulating) Color(0xFFE91E63) else MaterialTheme.colorScheme.tertiaryContainer
                        )
                    ) {
                        Text(if (isSimulating) "Stop Demo Walk" else "Simulate Walking Data")
                    }
                }

                // Heart Rate Card
                item {
                    Card(
                        onClick = {},
                        modifier = Modifier.fillMaxWidth().transformedHeight(this, transformationSpec),
                        transformation = SurfaceTransformation(transformationSpec)
                    ) {
                        Column(modifier = Modifier.padding(8.dp)) {
                            Text(
                                text = "PULSE / HR",
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            Spacer(modifier = Modifier.height(2.dp))
                            Text(
                                text = if (heartRate > 0) "$heartRate BPM" else "-- BPM",
                                style = MaterialTheme.typography.titleLarge,
                                color = Color(0xFFFF5252)
                            )
                        }
                    }
                }

                // Step Count Card
                item {
                    Card(
                        onClick = {},
                        modifier = Modifier.fillMaxWidth().transformedHeight(this, transformationSpec),
                        transformation = SurfaceTransformation(transformationSpec)
                    ) {
                        Column(modifier = Modifier.padding(8.dp)) {
                            Text(
                                text = "STEPS",
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            Spacer(modifier = Modifier.height(2.dp))
                            Text(
                                text = "$stepCount steps",
                                style = MaterialTheme.typography.titleMedium
                            )
                        }
                    }
                }

                item {
                    Card(
                        onClick = {},
                        modifier = Modifier.fillMaxWidth().transformedHeight(this, transformationSpec),
                        transformation = SurfaceTransformation(transformationSpec)
                    ) {
                        Column(modifier = Modifier.padding(8.dp)) {
                            Text(
                                text = "STRESS CONTEXT",
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            Spacer(modifier = Modifier.height(4.dp))
                            Text(
                                "Live stress context requires Samsung Health Sensor SDK inter-beat intervals (IBI). Standard Wear OS sensors provide pulse, but not IBI.",
                                style = MaterialTheme.typography.bodySmall
                            )
                            Spacer(modifier = Modifier.height(4.dp))
                            Text(
                                "HRV is context only, not a medical stress score.",
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                }

                // Workout Controls Card
                item {
                    Card(
                        onClick = {},
                        modifier = Modifier.fillMaxWidth().transformedHeight(this, transformationSpec),
                        transformation = SurfaceTransformation(transformationSpec)
                    ) {
                        Column(
                            modifier = Modifier.padding(8.dp),
                            horizontalAlignment = Alignment.Start
                        ) {
                            Text(
                                text = "WORKOUT TRACKING",
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            Spacer(modifier = Modifier.height(2.dp))

                            if (workoutState.type == WorkoutType.IDLE) {
                                Text(
                                    text = "Status: Idle",
                                    style = MaterialTheme.typography.bodySmall
                                )
                                Spacer(modifier = Modifier.height(6.dp))
                                Button(
                                    onClick = { repository.startWorkout(WorkoutType.RUNNING) },
                                    modifier = Modifier.fillMaxWidth(),
                                    colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.primary)
                                ) {
                                    Text("Start Run")
                                }
                            } else {
                                Text(
                                    text = "${workoutState.type.name} - ${workoutState.durationSeconds}s",
                                    style = MaterialTheme.typography.titleMedium,
                                    color = MaterialTheme.colorScheme.primary
                                )
                                Text(
                                    text = "${workoutState.activeCalories} kcal burned",
                                    style = MaterialTheme.typography.bodySmall
                                )
                                Spacer(modifier = Modifier.height(6.dp))
                                Button(
                                    onClick = { repository.stopWorkout() },
                                    modifier = Modifier.fillMaxWidth(),
                                    colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.error)
                                ) {
                                    Text("Stop Workout")
                                }
                            }
                        }
                    }
                }

                // Sleep status is intentionally the final card in the watch list.
                item {
                    Card(
                        onClick = {},
                        modifier = Modifier.fillMaxWidth().transformedHeight(this, transformationSpec),
                        transformation = SurfaceTransformation(transformationSpec)
                    ) {
                        Column(modifier = Modifier.padding(8.dp)) {
                            Text("SLEEP", style = MaterialTheme.typography.labelSmall)
                            Spacer(modifier = Modifier.height(4.dp))
                            val statusText = when (sleepState.status) {
                                UserSleepStatus.ASLEEP -> "Watch detected asleep"
                                UserSleepStatus.AWAKE -> "Watch detected awake"
                                UserSleepStatus.UNKNOWN -> "Sleep status unavailable"
                            }
                            Text(statusText, style = MaterialTheme.typography.titleMedium)
                            Text(sleepStateMonitoringStatus, style = MaterialTheme.typography.labelSmall)
                            Text(
                                "Health Services provides a high-level asleep/awake state only; detailed sleep sessions and stages are not exposed by this watch API.",
                                style = MaterialTheme.typography.bodySmall
                            )
                            if (sleepState.stateChangedAtMillis > 0) {
                                Text(
                                    "Changed ${java.text.DateFormat.getDateTimeInstance().format(java.util.Date(sleepState.stateChangedAtMillis))}",
                                    style = MaterialTheme.typography.labelSmall
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
