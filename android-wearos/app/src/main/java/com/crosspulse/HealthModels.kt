package com.crosspulse

data class HrvReading(
    val rmssdMillis: Double,
    val sampledAtMillis: Long
)

enum class UserSleepStatus {
    UNKNOWN,
    AWAKE,
    ASLEEP
}

data class SleepStateReading(
    val status: UserSleepStatus = UserSleepStatus.UNKNOWN,
    val stateChangedAtMillis: Long = 0
)
