// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct FanControlFeatureStrings {
    let title = "Fan Control"
    let hubDescription = "Control fans manually or with temperature curves while seeing live and target RPM"
    let showInPanel = "Show Fan Control in the panel"
    let settingsCaption = "Adds manual fan speeds and temperature curves to the menu bar panel."
    let fanNameFormat = "Fan %d"
    let rpmFormat = "%d RPM"
    let allowControl = "Allow fan control"
    let approvalCaption = "Allow Bento in Login Items to use the protected fan controller."
    let openSettings = "Open System Settings"
    let noFans = "This Mac has no controllable fan."
    let unsupported = "Fan control is not available on this Mac."
    let alreadyControlled = "Another process is controlling the fans. Return it to system control first."
    let failed = "The fans returned to system control because the requested control could not be verified."
    let controlStopped = "The system is controlling the fans. To resume custom control, apply your fan settings."
    let applyFailed = "The requested fan settings could not be applied. The fans are back under system control."
    let controlUnconfirmed = "Control unconfirmed"
    let awaitingSystemControl = "The fan controller has not yet confirmed the return to system control."
    let safetyCaption = "Control stays active until you return to System. It returns automatically if the app disconnects, the Mac sleeps, sensor readings fail or thermal pressure rises."
    let safetyStopped = "Returned to system control because fan control was interrupted."
    let menuBarTitle = "Fan speed"
    let systemControl = "System"
    let manualControl = "Manual"
    let customCurve = "Curve"
    let mode = "Control mode"
    let coolingIntensity = "Fan speed"
    let currentRPMFormat = "Current %d RPM"
    let targetRPMFormat = "Target %d RPM"
    let applyManual = "Apply manual control"
    let applyCurve = "Apply fan curve"
    let returnToSystem = "Use system control"
    let temperatureUnavailable = "The selected temperature sensor stopped responding. Fan control returned to System."
    let curveUnavailable = "A selected temperature sensor is not available on this Mac."
    let sensor = "Temperature sensor"
    let temperature = "Temperature"
    let fanSpeed = "Fan speed"
    let addPoint = "Add point"
    let addSensor = "Add sensor"
    let removePoint = "Remove point"
    let removeSensor = "Remove sensor"
    let curveGraph = "Temperature and fan speed curve"
    let averageSoC = "Average SoC"
    let hottestSoC = "Hottest SoC"
    let averageCPU = "Average CPU"
    let hottestCPU = "Hottest CPU"
    let hottestGPU = "Hottest GPU"
    let gpuIdle = "GPU idle"
    let helperUnavailable = "The protected fan controller is unavailable. Allow Bento in Login Items, then try again."
    let resumeAfterRestart = "Resume after restart or sleep"
}

extension FeatureStrings {
    static func fanControl(_ language: AppLanguage) -> FanControlFeatureStrings { .enUS }
}

extension FanControlFeatureStrings {
    static let enUS = FanControlFeatureStrings()
}
