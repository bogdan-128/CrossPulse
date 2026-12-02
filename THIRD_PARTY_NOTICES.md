# Third-Party Notices & Component Inventories

CrossPulse incorporates third-party software components, libraries, and SDKs. Their respective licenses and copyright notices govern their use. Nothing in the CrossPulse proprietary license restricts or overrides rights granted under these third-party licenses.

---

## A. Android Runtime & Build Dependencies

### 1. Jetpack Compose & AndroidX Libraries
- **Artifact Group & ID:** `androidx.compose.*`, `androidx.core:*`, `androidx.activity:*`, `androidx.lifecycle:*`
- **Version:** As defined in Gradle catalog (Compose BOM 2024.09.00, Core KTX 1.12.0, Activity Compose 1.13.0, Lifecycle 2.8.4)
- **License:** Apache License 2.0
- **Project URL:** https://developer.android.com/jetpack/androidx
- **Copyright Holder:** The Android Open Source Project / Google LLC
- **Usage:** Runtime UI & architectural components included in the distributed Wear OS application.

### 2. Wear OS Compose Material 3
- **Artifact Group & ID:** `androidx.wear.compose:compose-material3`, `androidx.wear.compose:compose-foundation`
- **Version:** 1.5.6
- **License:** Apache License 2.0
- **Project URL:** https://developer.android.com/training/wearables
- **Copyright Holder:** Google LLC
- **Usage:** Wear OS watch user interface components included in the distributed application.

### 3. Google Play Services Wearable
- **Artifact Group & ID:** `com.google.android.gms:play-services-wearable`
- **Version:** 18.0.0
- **License:** Apache License 2.0 / Google Play Services SDK License
- **Project URL:** https://developers.google.com/android/guides/setup
- **Copyright Holder:** Google LLC
- **Usage:** Wearable communication and connectivity utilities.

### 4. Kotlin Coroutines
- **Artifact Group & ID:** `org.jetbrains.kotlinx:kotlinx-coroutines-android`
- **Version:** 1.8.0
- **License:** Apache License 2.0
- **Project URL:** https://github.com/Kotlin/kotlinx.coroutines
- **Copyright Holder:** JetBrains s.r.o. and Kotlin Foundation
- **Usage:** Asynchronous programming and Flow handling.

---

## B. Development, Build Tools & Gradle Plugins

### 1. Android Gradle Plugin (AGP)
- **Artifact:** `com.android.application`
- **Version:** 9.4.1
- **License:** Apache License 2.0
- **Project URL:** https://developer.android.com/build/releases/gradle-plugin
- **Copyright Holder:** Google LLC
- **Usage:** Build-time Android compilation plugin.

### 2. Kotlin Compiler & Plugins
- **Artifact:** `org.jetbrains.kotlin.plugin.compose`
- **Version:** 2.2.10
- **License:** Apache License 2.0
- **Project URL:** https://kotlinlang.org
- **Copyright Holder:** JetBrains s.r.o.
- **Usage:** Build-time language compilation.

### 3. Gradle Wrapper
- **Component:** Gradle Build Tool
- **Version:** 9.6.0
- **License:** Apache License 2.0
- **Project URL:** https://gradle.org
- **Copyright Holder:** Gradle Inc.
- **Usage:** Build automation wrapper script and binaries.

---

## C. iOS Dependencies

### 1. Apple Native Frameworks
- **Frameworks:** CoreBluetooth, HealthKit, SwiftUI, Foundation
- **License:** Apple Inc. Software License Agreement / Xcode SDK Terms
- **Copyright Holder:** Apple Inc.
- **Usage:** Native iOS communication and health data storage. No external third-party Swift Package Manager packages or CocoaPods are bundled.

---

## D. Bundled Assets & Branding

### 1. CrossPulse Vector Icons & UI Design
- **Component:** App Icon vector paths, splash screen assets, and Wear OS UI layouts.
- **License:** Proprietary (Copyright (c) 2026 Bogdan Pandele. All Rights Reserved.)
- **Copyright Holder:** Bogdan Pandele.
- **Usage:** Shipped with application binaries.
