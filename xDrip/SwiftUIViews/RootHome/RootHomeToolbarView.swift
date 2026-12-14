//
//  RootHomeToolbarView.swift
//  xdrip
//
//  Created by Paul Plant on 22/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI
import UserNotifications

/// Home toolbar with commands supplied by the tab and application coordinator.
struct RootHomeToolbarView: View {
    let state: RootHomeState
    let actions: RootHomeActions
    let beginOriginalGlucosePeek: () -> Void
    let endOriginalGlucosePeek: () -> Void

    private enum Layout {
        static let buttonSize: CGFloat = 44
        static let iconSize: CGFloat = 23
        static let horizontalPadding: CGFloat = 8
        static let verticalPadding: CGFloat = 3
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var deliveryTestFailed = false
    @State private var originalGlucosePeekIsActive = false
    @State private var shouldIgnoreNextPostProcessingTap = false

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize && !state.usesScreenLockNightLayout {
                VStack(spacing: 4) {
                    HStack(spacing: 0) { leadingButtons }
                    HStack(spacing: 0) { trailingButtons }
                }
            } else {
                HStack(spacing: 0) {
                    leadingButtons
                    trailingButtons
                }
            }
        }
        .padding(.horizontal, Layout.horizontalPadding)
        .padding(.vertical, Layout.verticalPadding)
        .frame(maxWidth: .infinity)
        .alert("Testbeskeden kunne ikke planlægges", isPresented: $deliveryTestFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    @ViewBuilder private var leadingButtons: some View {
        toolbarButton(systemImage: state.controls.snoozeSystemImage, title: RootHomeText.label("homeAlerts", "Alerts"),
                      label: Texts_HomeView.snoozeButton, action: actions.showSnooze)
            .contextMenu {
                Button("Test prognosevarsel om 15 sek.") {
                    Task {
                        do {
                            try await UNUserNotificationCenter.current().add(ForecastAlertDeliveryTest.request())
                        } catch {
                            deliveryTestFailed = true
                        }
                    }
                }
                ForEach(Array(SensorHealthTestKind.allCases.enumerated()), id: \.offset) { _, testKind in
                    Button(testKind.testMenuTitle) {
                        actions.queueSensorHealthTest(testKind)
                    }
                }
            }
        if state.usesScreenLockNightLayout {
            let readings = RootHomeText.label("homeReadings", "Readings")
            toolbarButton(systemImage: "drop", title: readings, label: readings, action: actions.showBgReadings)
        }
        sensorToolbarButton()
    }

    @ViewBuilder private var trailingButtons: some View {
        if state.usesScreenLockNightLayout {
            displayButton(adjustmentsOnly: true)
            toolbarButton(systemImage: "slider.horizontal.3", title: RootHomeText.label("homeDisplay", "Display"),
                          label: Texts_HomeView.showHideItemsTitle, action: actions.showHideItems)
        } else {
            displayButton(adjustmentsOnly: false)
        }
        screenLockToolbarButton()
    }

    private func sensorToolbarButton() -> some View {
        let isEnabled = state.controls.sensorButtonEnabled

        return toolbarLabel(systemImage: "sensor.tag.radiowaves.forward", title: Texts_HomeView.sensor)
            .gesture(
                LongPressGesture(minimumDuration: 0.35)
                    .exclusively(before: TapGesture())
                    .onEnded { result in
                        guard isEnabled else { return }

                        switch result {
                        case .first:
                            actions.toolbarLongPressActivated()
                            actions.showCalibration()
                        case .second:
                            actions.showSensorManagement()
                        }
                    }
            )
            .foregroundStyle(ConstantsAppColors.toolbarIcon)
            .frame(maxWidth: .infinity)
            .opacity(isEnabled ? 1 : 0.35)
            .allowsHitTesting(isEnabled)
            .accessibilityElement()
            .accessibilityLabel(Texts_HomeView.sensor)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                actions.showSensorManagement()
            }
            .accessibilityAction(named: Text(Texts_HomeView.calibrationButton)) {
                actions.showCalibration()
            }
    }

    private func displayButton(adjustmentsOnly: Bool) -> some View {
        let open = adjustmentsOnly ? actions.showBgAdjustments : actions.showHideItems
        let image = adjustmentsOnly || state.controls.postProcessingEnabled
            ? state.controls.postProcessingSystemImage : "slider.horizontal.3"
        return toolbarLabel(systemImage: image, title: RootHomeText.label("homeDisplay", "Display"))
            .onTapGesture {
                guard !shouldIgnoreNextPostProcessingTap else {
                    shouldIgnoreNextPostProcessingTap = false
                    return
                }

                open()
            }
            .simultaneousGesture(originalGlucosePeekGesture())
            .foregroundStyle(ConstantsAppColors.toolbarIcon)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(adjustmentsOnly ? Texts_HomeView.postProcessingTitle : Texts_HomeView.showHideItemsTitle)
            .accessibilityHint(state.controls.postProcessingEnabled
                ? RootHomeText.label("homeOriginalHint", "Touch and hold for original readings.") : "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open() }
    }

    private func originalGlucosePeekGesture() -> some Gesture {
        LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                guard case .second(true, _) = value else { return }
                guard state.controls.postProcessingEnabled, !originalGlucosePeekIsActive else { return }

                originalGlucosePeekIsActive = true
                shouldIgnoreNextPostProcessingTap = true
                actions.toolbarLongPressActivated()
                beginOriginalGlucosePeek()
            }
            .onEnded { _ in
                guard originalGlucosePeekIsActive else { return }

                originalGlucosePeekIsActive = false
                endOriginalGlucosePeek()

                // Do not let release of a completed peek also open the adjustments screen. Clear the
                // guard shortly afterwards if no tap event consumed it.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    shouldIgnoreNextPostProcessingTap = false
                }
            }
    }

    /// A tap toggles the full Clock Mode layout. A long press enables the existing silent
    /// keep-awake lock without also firing the tap action when the gesture completes.
    private func screenLockToolbarButton() -> some View {
        toolbarLabel(systemImage: state.isScreenLocked ? "lock.fill" : "lock", title: state.isScreenLocked ? Texts_HomeView.unlockButton : RootHomeText.label("homeLock", "Lock"))
            .gesture(
                LongPressGesture(minimumDuration: 0.5)
                    .exclusively(before: TapGesture())
                    .onEnded { result in
                        switch result {
                        case .first:
                            actions.keepScreenAwake()
                        case .second:
                            actions.toggleScreenLock()
                        }
                    }
            )
            .foregroundStyle(
                state.isScreenLocked && !state.usesScreenLockNightLayout
                    ? ConstantsAppColors.toolbarLockedIcon
                    : ConstantsAppColors.toolbarIcon
            )
            .frame(maxWidth: .infinity)
            .accessibilityElement()
            .accessibilityLabel(state.isScreenLocked ? Texts_HomeView.unlockButton : Texts_HomeView.lockButton)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                actions.toggleScreenLock()
            }
    }

    private func toolbarLabel(systemImage: String, title: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: systemImage)
                .font(.system(size: state.usesScreenLockNightLayout ? Layout.iconSize : 19, weight: .regular))
            if !state.usesScreenLockNightLayout {
                Text(title)
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: Layout.buttonSize)
        .contentShape(Rectangle())
    }

    private func toolbarButton(systemImage: String, title: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            toolbarLabel(systemImage: systemImage, title: title)
        }
        .buttonStyle(.plain)
        .foregroundStyle(ConstantsAppColors.toolbarIcon)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(label)
    }
}
