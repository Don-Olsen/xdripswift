//
//  ConstantsAppColors.swift
//  xdrip
//
//  Created by Paul Plant on 11/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI
import UIKit

/// Shared semantic colour palette for the application interface.
enum ConstantsAppColors {

    // MARK: - Base

    // The app follows the system. Keep the shared black glucose plot and its
    // asset colours independent of the surrounding interface and other targets.
    static let background = Color(uiColor: .systemBackground)
    static let groupedBackground = Color(uiColor: .secondarySystemBackground)
    static let primaryText = Color.primary
    static let secondaryText = Color.secondary
    static let tertiaryText = Color(uiColor: .secondaryLabel)
    static let disabledText = Color.secondary

    // MARK: - Conventional rows

    /// Default text hierarchy for ordinary title/detail rows. Semantic status and indicator
    /// colours remain owned by their individual presentations.
    static let rowTitleText = primaryText
    static let rowDetailText = secondaryText

    // MARK: - Status

    static let normal = SharedStatusColors.normal
    static let warning = SharedStatusColors.warning
    static let caution = SharedStatusColors.caution
    static let urgent = Color.red
    static let accent = Color.blue

    // MARK: - Home

    static let homePanelBackground = Color(uiColor: .secondarySystemBackground)
    static let toolbarIcon = primaryText
    static let toolbarLockedIcon = urgent
    static let toolbarAction = accent
    static let toolbarDestructiveAction = urgent
    static let toolbarNeutralAction = primaryText
    static let navigationTint = accent
    static let selectedTab = navigationTint
    static let clockText = secondaryText
    static let dataSourceText = secondaryText

    // MARK: - Sensor

    static let sensorText = secondaryText
    static let sensorProgress = Color.gray
    static let sensorWarning = warning
    static let sensorUrgent = caution
    static let sensorExpired = urgent

    // MARK: - Dexcom connection modes

    static let dexcomPrimaryMode = Color(red: 0.20, green: 0.82, blue: 0.96)
    static let dexcomCoexistenceMode = Color(red: 0.72, green: 0.40, blue: 1.0)

    // MARK: - Statistics

    /// SwiftUI-native statistics colours used by pie charts and TIR value labels.
    static let statisticsLow = Color.red
    static let statisticsInRange = normal
    static let statisticsHigh = warning

    // MARK: - AGP

    /// Shared on-screen AGP palette. Printable reports retain their separate print-optimised colours.
    static let agpTargetFill = statisticsInRange.opacity(0.12)
    static let agpTargetRule = statisticsInRange.opacity(0.28)
    static let agpOuterBand = Color.cyan.opacity(0.18)
    static let agpInnerBand = Color.cyan.opacity(0.36)
    static let agpMedian = Color.cyan.opacity(0.85)
    static let agpXAxisGridLine = Color(white: 0.4).opacity(0.42)
    static let agpYAxisGridLine = Color(white: 0.3).opacity(0.42)
    static let agpObjectiveGridLine = Color(white: 0.7).opacity(0.5)
    static let agpPlotBorder = Color(.separator).opacity(0.45)

}

extension DexcomConnectionMode {
    var color: Color {
        switch self {
        case .primary: return ConstantsAppColors.dexcomPrimaryMode
        case .coexistence: return ConstantsAppColors.dexcomCoexistenceMode
        }
    }
}
