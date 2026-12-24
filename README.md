# Pulsr

**Pulsr** is an iOS + watchOS companion app that bridges live Apple Watch heart rate data over Bluetooth Low Energy (Standard Heart Rate Service `0x180D` / Measurement `0x2A37`) to bike computers — built specifically for seamless pairing with the **iGPSPORT BSC300T**.

## Goals

- **1-Tap Start from iPhone:** Opening Pulsr (or triggering via Shortcut / Action Button) starts BLE Heart Rate advertising (`0x180D`) in the foreground and automatically launches the Apple Watch workout session (`HKHealthStore.startWatchApp`).
- **Battery-Friendly Watch Session:** Runs `HKWorkoutSession` with `locationType = .indoor` so the Apple Watch does not duplicate GPS tracking already performed by the BSC300T.
- **Reliable Background Streaming:** Uses watchOS 10+ / iOS 17+ Workout Mirroring (`startMirroringToCompanionDevice` + `sendToRemoteWorkoutSession`) paired with CoreBluetooth `bluetooth-peripheral` background mode and State Preservation & Restoration.
- **Clean Apple Health Integration:** Supports discarding the sensor-only Watch session (`discardWorkout()`) to prevent duplicate workouts alongside synced bike computer rides, with an optional mode to save the workout if desired.
- **Personal Heart Rate Zones:** Uses the user's own Apple Health zones, or computes zones by heart rate reserve from recent resting and peak heart rate. Zones can be set by hand and are synced to the Watch.
- **Auto-Stop on Disconnect:** Automatically ends the Watch session when the bike computer disconnects after a ride (configurable grace period).

## Direct Mode (experimental)

The Watch can advertise the Heart Rate Service itself, without the iPhone. Choose **Direkt** with the path button on the Watch's main screen; the default stays **Über iPhone**.

- Apple documents no support for this: the watchOS SDK marks the needed CoreBluetooth initialisers unavailable. Pulsr calls them through a small Objective-C factory, and a watchOS update can break it. It has not been confirmed on a real Watch yet; the simulator has no Bluetooth.
- If direct sending cannot start, the Watch shows the reason and the raw Bluetooth state and continues over the iPhone.
- A session started from the iPhone always uses the iPhone. If one is started during a direct ride, the Watch stops sending and hands over. Changing the path during a ride applies to the next start.
- The Watch may change its Bluetooth address, so the bike computer may need to be paired again, for example after a restart.

## Conventions

- **Bundle IDs:** `dev.rudek.pulsr` (iOS), `dev.rudek.pulsr.watchkitapp` (watchOS)
- **App Group:** `group.dev.rudek.pulsr`
- **Apple Team ID:** `2ZNGF24932`
- **Local Testing:** Linux Swift tests (`swift test`) + `simbox` iOS/watchOS simulator smoke tests
- **Release Builds:** GitHub Actions macOS runner → signed IPA + TestFlight upload (following the `hrudek/orbit` CI/CD pattern)
