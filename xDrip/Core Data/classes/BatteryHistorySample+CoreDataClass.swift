//
//  BatteryHistorySample+CoreDataClass.swift
//  xdrip
//
//  Created by Paul Plant on 1/9/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import CoreData
import Foundation

/// One genuine battery observation linked to the exact saved Bluetooth peripheral that produced it.
public class BatteryHistorySample: NSManagedObject {
    /// Resolve against this store, even when Siri or a restore has another model open.
    convenience init(insertingInto context: NSManagedObjectContext) throws {
        guard let entity = NSEntityDescription.entity(forEntityName: "BatteryHistorySample", in: context) else {
            throw CocoaError(.persistentStoreIncompatibleSchema)
        }
        self.init(entity: entity, insertInto: context)
    }
}
