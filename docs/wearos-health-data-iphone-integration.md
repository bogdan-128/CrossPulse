# CrossPulse Wear OS → iPhone health data

The Wear OS app and iPhone app are separate apps. Use their existing BLE GATT connection to sync health data. Google's Wearable Data Layer is only for Wear OS plus an Android handheld; it cannot be bridged from an iOS app and is not part of this design.

The watch can currently send pulse, steps, workout telemetry, and a high-level asleep/awake state to the iPhone. The Sleep and Stress Context cards are separate items in the watch's normal scrolling list; Bluetooth pairing and the existing controls stay visible there too.

## BLE service

Service: `0000FFE0-0000-1000-8000-00805F9B34FB`

| Characteristic | UUID | Direction | Payload |
|---|---|---|---|
| Heart rate | `0000FFE1-0000-1000-8000-00805F9B34FB` | Watch → iPhone | Existing 4-byte little-endian Int32 BPM |
| Steps | `0000FFE2-0000-1000-8000-00805F9B34FB` | Watch → iPhone | Existing 4-byte little-endian Int32 count |
| Workout | `0000FFE3-0000-1000-8000-00805F9B34FB` | Watch → iPhone | Existing UTF-8 `TYPE:seconds` |
| HRV / stress context | `0000FFE5-0000-1000-8000-00805F9B34FB` | Watch → iPhone (notify/read) | 6 bytes, little-endian; no live source wired yet |
| Sleep state | `0000FFE6-0000-1000-8000-00805F9B34FB` | Watch → iPhone (notify/read) | 5 bytes, little-endian |

Subscribe to FFE5 and FFE6 notifications using the standard CCCD (`00002902-0000-1000-8000-00805F9B34FB`). The watch sends the current value again when the iPhone subscribes.

## Sleep state (FFE6)

The watch registers a passive Health Services listener requesting `UserActivityInfo`. This is a local watch signal; it does not depend on Health Connect, Samsung Health on the phone, or iOS sending data back to the watch.

| Offset | Size | Value |
|---:|---:|---|
| 0 | 1 | State: `0` unknown, `1` awake, `2` asleep |
| 1 | 4 | State-change time, Unix seconds, unsigned 32-bit little-endian |

Health Services states `USER_ACTIVITY_ASLEEP` as asleep, `USER_ACTIVITY_PASSIVE` and `USER_ACTIVITY_EXERCISE` as awake, and other values as unknown. Use the event timestamp, which can be earlier than delivery time. This is only a high-level state; it does **not** contain a sleep session, duration, or sleep stages.

### iPhone work

1. Add FFE6 to `CrossPulseUUIDs.allCharacteristics`.
2. Subscribe to notifications when discovering it and add a `sleepStateSubscribed` field to the subscription UI/state.
3. Decode exactly 5 bytes: state byte plus unsigned little-endian 32-bit Unix seconds. Preserve unknown as unknown; don't interpret it as awake.
4. Surface the latest state/time in the app and make the value available to the phone's separate Shortcuts/automation work. The watch only reports a status; automation policy belongs on the phone.

## Why detailed sleep isn't sent yet

Health Services passive monitoring documents a high-level asleep/awake signal but not sleep-session history or stages. The standard Health Connect client is not available in this Galaxy Watch 4 Classic runtime. Samsung Health Sensor SDK documents heart rate with inter-beat intervals, accelerometer and other sensor streams, but no sleep-session tracker; Samsung Health Data SDK reads the Samsung Health phone app's store, not a local Wear OS sleep-history API. Do not fabricate sleep duration or stages from an asleep/awake state.

If Samsung or Google exposes a supported on-watch session/stage API for this device later, it can be added as a separate outbound GATT characteristic. Until then, FFE6 is the verified platform path to tell the iPhone that the watch is asleep or awake.

## HRV / stress context (FFE5)

| Offset | Size | Value |
|---:|---:|---|
| 0 | 4 | Sample time, Unix seconds, unsigned 32-bit little-endian |
| 4 | 2 | RMSSD in hundredths of a millisecond, unsigned 16-bit little-endian (`encoded / 100 = ms`) |

The Samsung Health Sensor SDK supports continuous heart-rate data with inter-beat intervals on Galaxy Watch 4 and later. The standard Wear OS heart-rate sensor only provides BPM and cannot produce valid RMSSD by itself. The Android app still needs that Samsung SDK integration before FFE5 has live data. Samsung's SDK download currently redirects to Samsung sign-in; local development requires Health Sensor Service developer mode, and production distribution requires partner approval/signature registration. HRV is personal wellness context, not a medical stress score.

## Other platform limits

- The Wearable Data Layer is for Wear OS and an Android handheld, not iOS. CrossPulse should use BLE directly.
- Samsung Health Data SDK reads records in Samsung Health on an Android phone; it is not the on-watch source for this Wear OS app.
- EDA is documented only for Galaxy Watch 8 and later, so it is not a Watch 4 option.
