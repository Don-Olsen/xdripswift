//
//  XDripWidget+EntryView.swift
//  xDrip Widget Extension
//
//  Created by Paul Plant on 4/3/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import SwiftUI
import Foundation
import WidgetKit

extension XDripWidget {
    // main complication view body
    struct EntryView : View {
        // get the widget's family so that we can show the correct view
        @Environment(\.widgetFamily) private var widgetFamily
        
        // check if the widget container background has been removed by iOS
        // this allows us to check if the widget is being displayed in StandBy mode
        @Environment(\.showsWidgetContainerBackground) var isNotBeingUsedInStandByMode
        
        var entry: Entry
        
        var body: some View {
            ZStack {
                switch widgetFamily {
                case .systemSmall:
                    systemSmallView
                case .systemMedium:
                    systemMediumView
                case .systemLarge:
                    systemLargeView
                case .accessoryCircular:
                    accessoryCircularView
                case .accessoryRectangular:
                    accessoryRectangularView
                default:
                    Text("No Data Available")
                }

                if showsKeepAliveDisabledMessage,
                   let keepAliveDisabledMessage = entry.widgetState.keepAliveDisabledMessage {
                    Text(keepAliveDisabledMessage)
                        .font(.caption.bold())
                        .foregroundStyle(.colorPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(white: 0.2).opacity(0.95), in: Capsule())
                        .padding(.horizontal, 6)
                }
            }
        }

        private var showsKeepAliveDisabledMessage: Bool {
            guard entry.widgetState.keepAliveDisabledMessage != nil else { return false }

            switch widgetFamily {
            case .systemSmall, .systemMedium, .systemLarge:
                return true
            default:
                return false
            }
        }
    }
}
