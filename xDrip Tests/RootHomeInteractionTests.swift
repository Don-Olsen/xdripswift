//
//  RootHomeInteractionTests.swift
//  xdripTests
//
//  Created by Paul Plant on 9/8/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Combine
import CoreData
import SwiftUI
import UserNotifications
import XCTest
@testable import xdrip

final class RootHomeInteractionTests: XCTestCase {
    // The local HTTP adapter and relay produced these synthetic replies.
    // node scripts/assistant/check-meal-contract.mjs --swift verifies the wire contract.
    private func wirePhoto(_ scenario: String) -> Data {
        switch scenario {
        case "fallback": return Data(#"{"foods":[],"isolated":false,"portionVersion":1,"product":{"name":"Barebells Chocolate Milkshake","amount":330,"unit":"ml","carbsPer100":null,"sourceURL":null,"lookupReason":"noSource"}}"#.utf8)
        case "bottle": return Data(#"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","product":{"name":"Barebells Chocolate Milkshake","amount":330,"unit":"ml","carbsPer100":null,"sourceURL":"https://barebells.dk/products/milkshake-chocolate","sourceKind":"manufacturer","sourceMarket":"DK","sourceName":"Barebells Milkshake Chokolade No Added Sugar","sourceColumn":"pr. 330 ml","carbohydrateRow":"Kulhydrat 12 g","basis":{"amount":330,"carbs":12,"unit":"ml"},"panel":"absent","estimatedCarbsPer100":null,"consumedAmount":null}}],"isolated":false}"#.utf8)
        case "noSize": return Data(#"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","product":{"name":"Barebells Chocolate Milkshake","amount":330,"unit":"ml","carbsPer100":null,"sourceURL":"https://barebells.dk/products/milkshake-chocolate","sourceKind":"manufacturer","sourceMarket":"DK","sourceName":"Barebells Milkshake Chokolade No Added Sugar","sourceColumn":"pr. 330 ml","carbohydrateRow":"Kulhydrat 12 g","basis":{"amount":330,"carbs":12,"unit":"ml"},"lookupReason":"sizeMissing","panel":"absent","estimatedCarbsPer100":null,"consumedAmount":null}}],"isolated":false}"#.utf8)
        case "vanilla": return Data(#"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","product":{"name":"Barebells Vanilla Milkshake","amount":330,"unit":"ml","carbsPer100":null,"sourceURL":"https://barebells.dk/produkt/synthetic","sourceKind":"manufacturer","sourceMarket":"DK","sourceName":"Barebells Milkshake Vanilje No Added Sugar","sourceColumn":"pr. 330 ml","carbohydrateRow":"Kulhydrat 12 g","basis":{"amount":330,"carbs":12,"unit":"ml"},"panel":"absent","estimatedCarbsPer100":null,"consumedAmount":null}}],"isolated":false}"#.utf8)
        case "wrongFlavor": return Data(#"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","product":{"name":"Barebells Chocolate Milkshake","amount":330,"unit":"ml","carbsPer100":null,"sourceURL":null,"lookupReason":"variantConflict","panel":"absent","estimatedCarbsPer100":null,"consumedAmount":null}}],"isolated":false}"#.utf8)
        case "mixed": return Data(#"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","food":{"name":"rundstykke","partial":true,"uncertain":false,"visibleGrams":32,"pieces":null,"carbsPer100g":50}},{"id":"10000000-0000-4000-8000-000000000001","product":{"name":"Barebells Chocolate Milkshake","amount":330,"unit":"ml","carbsPer100":null,"sourceURL":"https://barebells.dk/products/milkshake-chocolate","sourceKind":"manufacturer","sourceMarket":"DK","sourceName":"Barebells Milkshake Chokolade No Added Sugar","sourceColumn":"pr. 330 ml","carbohydrateRow":"Kulhydrat 12 g","basis":{"amount":330,"carbs":12,"unit":"ml"},"panel":"absent","estimatedCarbsPer100":null,"consumedAmount":null}}],"isolated":false}"#.utf8)
        case "double": return Data(#"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","product":{"name":"Barebells Chocolate Milkshake","amount":330,"unit":"ml","carbsPer100":null,"sourceURL":"https://barebells.dk/products/milkshake-chocolate","sourceKind":"manufacturer","sourceMarket":"DK","sourceName":"Barebells Milkshake Chokolade No Added Sugar","sourceColumn":"pr. 330 ml","carbohydrateRow":"Kulhydrat 12 g","basis":{"amount":330,"carbs":12,"unit":"ml"},"panel":"absent","estimatedCarbsPer100":null,"consumedAmount":null}},{"id":"10000000-0000-4000-8000-000000000001","product":{"name":"Barebells Chocolate Milkshake","amount":330,"unit":"ml","carbsPer100":null,"sourceURL":"https://barebells.dk/products/milkshake-chocolate","sourceKind":"manufacturer","sourceMarket":"DK","sourceName":"Barebells Milkshake Chokolade No Added Sugar","sourceColumn":"pr. 330 ml","carbohydrateRow":"Kulhydrat 12 g","basis":{"amount":330,"carbs":12,"unit":"ml"},"panel":"absent","estimatedCarbsPer100":null,"consumedAmount":null}}],"isolated":false}"#.utf8)
        case "latte": return Data(#"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","food":{"name":"café latte","partial":false,"uncertain":false,"visibleGrams":150,"pieces":null,"carbsPer100g":4}}],"isolated":false}"#.utf8)
        case "zero": return Data(#"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","product":{"name":"Barebells Chocolate Milkshake","amount":330,"unit":"ml","carbsPer100":null,"sourceURL":"https://barebells.dk/produkt/synthetic","sourceKind":"manufacturer","sourceMarket":"DK","sourceName":"Barebells Milkshake Chokolade No Added Sugar","sourceColumn":"pr. 330 ml","carbohydrateRow":"Kulhydrat 0 g","basis":{"amount":330,"carbs":0,"unit":"ml"},"panel":"absent","estimatedCarbsPer100":null,"consumedAmount":null}}],"isolated":false}"#.utf8)
        case "timeout": return Data(#"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","product":{"name":"Barebells Chocolate Milkshake","amount":330,"unit":"ml","carbsPer100":null,"sourceURL":null,"lookupReason":"technical","lookupToken":"0000000000000000000000000000000000000000000000000000000000000000","panel":"absent","estimatedCarbsPer100":null,"consumedAmount":null}}],"isolated":false}"#.utf8)
        default: preconditionFailure("Unknown scenario")
        }
    }

    func testDanishManufacturerWithTwoBrandWordsRequiresBothAndLocale() {
        func product(_ title: String, _ path: String) -> FoodPackageProduct {
            FoodPackageProduct(name: title, amount: nil, unit: .ml, carbsPer100: 0,
                sourceURL: URL(string: "https://www.fjord-dal.com" + path),
                sourceKind: .manufacturer, sourceName: title, panel: "absent", sourceMarket: "DK",
                sourceColumn: "pr. 100 ml", carbohydrateRow: "Kulhydrat 0 g")
        }
        XCTAssertTrue(product("Fjord Dal Appelsin Sukkerfri", "/dk/da/drikke").valid)
        XCTAssertTrue(product("Fjord-Dal Appelsin Sukkerfri", "/dk/da/drikke").valid)
        XCTAssertFalse(product("Fjord Appelsin Sukkerfri", "/dk/da/drikke").valid)
        XCTAssertFalse(product("Fjord-Dal Appelsin Sukkerfri", "/se/sv/drikke").valid)
    }

    @MainActor func testOnlyUserPortionsCarryAcrossPhotosOfTheSamePackage() throws {
        var product = try productReply("bottle")
        product.serving = .init(kind: .multiple, amount: 110)
        let label = FoodLabelRead().combining(product)
        let first = try XCTUnwrap(FoodFrontChoice(front: label, meals: []))
        let guess = try XCTUnwrap(first.meal(quantity: 110, panelConfirmed: false, checking: []))
        let edit = try XCTUnwrap(first.meal(quantity: 145, panelConfirmed: false, checking: []))
        let entry = MealPhotoEntry(id: UUID(), food: nil, product: product)
        let food = MealPhotoEntry(id: UUID(), food: FoodPlateItem(name: "Broccoli", imagePortion: .init(grams: 100, count: nil)), product: nil)
        let mixed = FoodReview(label: .init(), meals: [edit], entries: [food,entry], depth: nil)
        XCTAssertEqual(mixed.lines.last?.quantity, "145")
        XCTAssertEqual(mixed.lines.last?.portionSource, .previous)
        var noAdvice = product
        noAdvice.serving = .init(kind: .unclear, amount: nil)
        let ask = MealPhotoEntry(id: UUID(), food: nil, product: noAdvice)
        let unclear = FoodReview(label: .init(), meals: [edit], entries: [food,ask], depth: nil)
        XCTAssertNotEqual(unclear.lines.last?.portionSource, .previous)
        let unresolved = try XCTUnwrap(FoodFrontChoice(front: FoodLabelRead().combining(noAdvice), meals: [edit]))
        XCTAssertNil(unresolved.displayedAmount)
        var corrected = edit
        corrected.food?.correctedGrams = 25
        let changed = FoodReview(label: .init(), meals: [corrected], entries: [food,entry], depth: nil)
        XCTAssertNotEqual(changed.lines.last?.portionSource, .previous)
        XCTAssertNil(FoodFrontChoice(front: label, meals: [corrected])?.previousAmount)
        let prior = try XCTUnwrap(FoodFrontChoice(front: label, meals: [edit]))
        XCTAssertEqual(prior.previousAmount, 145)
        XCTAssertEqual(prior.displayedAmount, 145)
        XCTAssertNil(prior.meal(quantity: 145, panelConfirmed: false, checking: [guess]))
        product.serving = .init(kind: .multiple, amount: 130)
        let latest = try XCTUnwrap(FoodFrontChoice(front: FoodLabelRead().combining(product), meals: [guess]))
        XCTAssertNil(latest.previousAmount)
        XCTAssertEqual(latest.displayedAmount, 130)
        XCTAssertTrue(latest.isEstimated(130))
        let carrot = FoodPlateItem(name: "Gulerodsstave", isolatedOnFlatSurface: true)
        var plate = FoodReview(label: .init(), meals: [], items: [carrot])
        plate.lines[0].quantity = "145"
        var dish = try XCTUnwrap(plate.reviewedMeal())
        XCTAssertEqual(FoodReview(label: .init(), meals: [dish], items: [carrot]).lines[0].proposal?.source, .previous)
        dish.food?.parts[0].source = .vision
        dish.name = "Min snack"
        let stale = FoodReview(label: .init(), meals: [dish], items: [carrot])
        XCTAssertNotEqual(stale.lines[0].proposal?.source, .previous)
        XCTAssertFalse(stale.lines[0].comparisonIsPrior)
        XCTAssertEqual(stale.title, dish.name)
    }

    @MainActor func testBarcodeAndSavedFrontDoNotTurnAStoredServingIntoAWholeContainer() throws {
        var product = FoodPackageProduct(name: "Fjord Dressing", amount: 240, unit: .g, carbsPer100: 10,
            sourceURL: URL(string: "https://fjord.dk/mad"), sourceKind: .manufacturer, sourceName: "Fjord Dressing",
            panel: "absent", sourceMarket: "DK", sourceColumn: "pr. 100 g", carbohydrateRow: "Kulhydrat 10 g")
        product.serving = .init(kind: .dispense, amount: 15)
        let label = FoodLabelRead().combining(product)
        let first = try XCTUnwrap(FoodFrontChoice(front: label, meals: []))
        var saved = try XCTUnwrap(first.meal(quantity: 20, panelConfirmed: false, checking: []))
        let code = "4006381333931"
        saved.food?.barcode = code
        let codeOnly = FoodLabelRead(barcode: code)
        let quick = try XCTUnwrap(ConfirmedPackageDraft(label: codeOnly, meals: [saved], imageBlock: nil, followUp: false))
        XCTAssertEqual(quick.servingOrder, [.previous])
        XCTAssertEqual(quick.meal(for: .previous, checking: [saved])?.grams, 2)
        XCTAssertNil(quick.meal(for: .whole, checking: [saved]))
        XCTAssertNil(quick.meal(for: .half, checking: [saved]))
        let nameOnly = FoodLabelRead(savedFrontName: product.name)
        let offer = try XCTUnwrap(FoodFrontChoice(front: nameOnly, meals: [saved]))
        XCTAssertTrue(offer.usesServing)
        XCTAssertEqual(offer.quickAmount, 20)
        XCTAssertEqual(offer.meal(quantity: 18, panelConfirmed: false, checking: [saved])?.grams, 1.8)
        let diary = try XCTUnwrap(MealDiaryDetails(food: saved.food).snapshot(for: 2))
        saved.food = diary.food
        XCTAssertTrue(try XCTUnwrap(FoodFrontChoice(front: nameOnly, meals: [saved])).usesServing)
        let separate = MealPhotoEntry(id: UUID(), food: nil, product: product)
        let duplicate = MealPhotoEntry(id: UUID(), food: nil, product: product)
        let both = FoodReview(label: .init(), meals: [saved], entries: [separate,duplicate], depth: nil)
        XCTAssertEqual(both.lines.map(\.quantity), ["15","15"])
        XCTAssertTrue(both.lines.allSatisfy(\.isMealEstimate))
    }

    @MainActor func testSharedPackagePresentsOneServingAndKeepsEstimateOrigin() throws {
        let json = #"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","product":{"name":"Fjord Tomatsauce","amount":480,"unit":"g","carbsPer100":20,"panel":"readable","serving":{"kind":"dispense","amount":15}}}],"isolated":false}"#
        let read = try MealAssistantRelay.recognition(Data(json.utf8))
        let choice = try XCTUnwrap(FoodFrontChoice(front: FoodLabelRead().combining(read.product), meals: []))
        XCTAssertEqual(choice.size, 480)
        XCTAssertEqual(choice.quickAmount, 15)
        XCTAssertTrue(choice.spokenPortion("Forslag", quantity: 15).contains("AI-skøn"))
        let accepted = try XCTUnwrap(choice.meal(quantity: 15, panelConfirmed: false, checking: []))
        XCTAssertEqual(accepted.grams, 3)
        XCTAssertEqual(accepted.food?.parts.first?.source, .vision)
        XCTAssertEqual(accepted.food?.packageAmount, 480)
        XCTAssertNotEqual(accepted.food?.parts.first?.aiNutrition, true)
        let plate = FoodReview(label: .init(), meals: [], entries: read.entries, depth: nil)
        XCTAssertEqual(plate.lines.first?.quantity, "15")
        // A contradictory observed amount must not bypass the serving check
        // in a mixed meal, including when a previous relay sent it unchanged.
        for (observed, expected) in [(480, ""), (320, ""), (18, "18")] {
            let other = json.replacingOccurrences(of: #""serving":"#, with: "\"consumedAmount\":\(observed),\"serving\":")
            let parsed = try MealAssistantRelay.recognition(Data(other.utf8))
            let review = FoodReview(label: .init(), meals: [], entries: parsed.entries, depth: nil)
            XCTAssertEqual(review.lines.first?.quantity, expected)
            if expected.isEmpty { XCTAssertNil(review.reviewedMeal(forCalculator: true)) }
        }
        for amount in ["null", "480", "999"] {
            let other = json.replacingOccurrences(of: #""amount":15"#, with: #""amount":"# + amount)
            let parsed = try MealAssistantRelay.recognition(Data(other.utf8))
            let front = try XCTUnwrap(FoodFrontChoice(front: FoodLabelRead().combining(parsed.product), meals: []))
            XCTAssertNil(front.quickAmount)
            var review = FoodReview(label: .init(), meals: [], entries: parsed.entries, depth: nil)
            XCTAssertEqual(review.lines.first?.quantity, "")
            XCTAssertNil(review.reviewedMeal(forCalculator: true))
            let id = try XCTUnwrap(review.lines.first?.id)
            let half = MealPhotoChange(id: id, action: "scale", value: 0.5, unit: nil, name: nil)
            XCTAssertFalse(review.applyMealChange(half))
            XCTAssertTrue(review.applyMealChange(.init(id: id, action: "set", value: 18, unit: .g, name: nil)))
            XCTAssertTrue(review.applyMealChange(half))
            XCTAssertEqual(review.lines.first?.quantity, "9")
        }
    }

    @MainActor func testManufacturerPieceProposalAndUnclearPanelRequireCorrectIdentityAndUnit() throws {
        let json = #"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","product":{"name":"Fjord Fuldkorns Kerneboller","amount":450,"unit":"g","carbsPer100":40,"panel":"absent","sourceKind":"manufacturer","sourceURL":"https://fjord.dk/vare/1","sourceName":"Fjord Fuldkorns Kerne boller","sourceMarket":"DK","sourceColumn":"pr. 100 g","carbohydrateRow":"Kulhydrat 40 g","serving":{"kind":"multiple","amount":75,"packageCount":6}}}],"isolated":false}"#
        let read = try MealAssistantRelay.recognition(Data(json.utf8))
        let choice = try XCTUnwrap(FoodFrontChoice(front: FoodLabelRead().combining(read.product), meals: []))
        XCTAssertEqual(choice.quickAmount, 75)
        XCTAssertTrue(choice.spokenPortion("Forslag", quantity: 75).contains("styk"))
        XCTAssertFalse(choice.spokenPortion("Forslag", quantity: 75).contains("AI-skøn"))
        let accepted = try XCTUnwrap(choice.meal(quantity: 75, panelConfirmed: false, checking: []))
        XCTAssertEqual(accepted.grams, 30)
        XCTAssertEqual(accepted.food?.parts.first?.source, .standard)
        XCTAssertEqual(accepted.food?.packageAmount, 450)
        for count in ["0","5","7","100"] {
            let altered = json.replacingOccurrences(of: #""packageCount":6"#, with: #""packageCount":"# + count)
            let parsed = try MealAssistantRelay.recognition(Data(altered.utf8))
            let front = try XCTUnwrap(FoodFrontChoice(front: FoodLabelRead().combining(parsed.product), meals: []))
            XCTAssertNil(front.quickAmount)
        }
        XCTAssertTrue(FoodPackageProduct.compatibleName("Fjord Skyr Skovbær 0,2 % fedt Ikke tilsat sukker",
                                                       "Fjord Skyr skovbær 0.2%"))
        XCTAssertFalse(FoodPackageProduct.compatibleName("Fjord Skyr Skovbær 1,2% fedt", "Fjord Skyr skovbær 0,2%"))
        XCTAssertTrue(FoodPackageProduct.compatibleName("Fjord Smoothie Mango Solbær", "Fjord Smoothie Mango & Solbær"))
        XCTAssertFalse(FoodPackageProduct.compatibleName("Fjord Mango Regular", "Fjord Mango Sugar Free"))
    }

    @MainActor func testPhotoFarOutsideRepeatedWeighingsNeedsAnExplicitPortion() throws {
        let rice = try XCTUnwrap(FoodReference.lookup("Kogte ris"))
        func review(_ weights: [Double], pieces: Int? = 1, scale: Int? = nil) -> FoodReview {
            let samples = weights.map { FoodWeighing(foodID: rice.foodID, count: 1, grams: $0, estimate: 200) }
            let usual = PenFavoriteMeal(name: "Tidligere måltid", grams: 20, kind: .normal, weighings: samples)
            let item = FoodPlateItem(name: rice.name, imagePortion: .init(grams: 210, count: pieces))
            return FoodReview(label: .init(scaleGrams: scale), meals: [usual], items: [item])
        }
        var result = review([80, 84])
        XCTAssertEqual(result.lines[0].history?.typical, 82)
        XCTAssertEqual(result.lines[0].proposal?.fullGrams, 210)
        XCTAssertTrue(result.lines[0].weightConflict)
        XCTAssertEqual(result.lines[0].reviewQuestion, "Hvilken portion passer?")
        XCTAssertNil(result.reviewedMeal(forCalculator: true))
        var asPhotographed = result
        asPhotographed.lines[0].chooseFraction(1)
        XCTAssertEqual(asPhotographed.reviewedMeal(forCalculator: true)?.food?.parts.first?.quantity, 210)
        result.lines[0].useTypicalPortion()
        let accepted = try XCTUnwrap(result.reviewedMeal(forCalculator: true))
        XCTAssertEqual(accepted.food?.parts.first?.quantity, 82)
        XCTAssertEqual(result.lines[0].portionCarbs(82), "Ca. " + PenDoseDisplayFormatter.carbs(accepted.grams) + " g kulhydrat")
        let photo = try XCTUnwrap(asPhotographed.reviewedMeal(forCalculator: true))
        XCTAssertEqual(asPhotographed.lines[0].portionCarbs(210), "Ca. " + PenDoseDisplayFormatter.carbs(photo.grams) + " g kulhydrat")
        XCTAssertTrue(result.lines[0].isEstimatedPortion)
        XCTAssertNil(result.lines[0].weighing)
        XCTAssertFalse(review([80]).lines[0].weightConflict)
        XCTAssertFalse(review([80, 200]).lines[0].weightConflict)
        XCTAssertFalse(review([80, 84], pieces: 2).lines[0].weightConflict)
        XCTAssertFalse(review([80, 84], pieces: nil).lines[0].weightConflict)
        XCTAssertFalse(review([196, 198]).lines[0].weightConflict)
        XCTAssertTrue(review([80, 84], scale: 1001).lines[0].weightConflict)
        var weighed = review([80, 84], scale: 217)
        XCTAssertEqual(weighed.lines[0].reviewQuestion, "Viser vægten kun maden?")
        weighed.lines[0].confirmScaleWeight()
        XCTAssertEqual(weighed.reviewedMeal()?.food?.parts.first?.quantity, 217)
        XCTAssertTrue(weighed.lines[0].confirmedWeight)
    }

    @MainActor func testSelectedDepthEstimateUsesTheSameWeighedHistoryCheckAsVision() throws {
        let solid = try XCTUnwrap(FoodReference.lookup("Gulerod"))
        // A single solid has an eligible density. An isolated bulk serving is trial-only.
        XCTAssertFalse(solid.cookedBulk)
        let volume = 210.0 / (try XCTUnwrap(solid.gramsPerMilliliter))
        func review(_ weights: [Double], vision: Int?, scale: Int? = nil) -> FoodReview {
            let samples = weights.map { FoodWeighing(foodID: solid.foodID, count: 1, grams: $0, estimate: nil) }
            let meal = PenFavoriteMeal(name: "Tidligere måltid", grams: 20, kind: .normal, weighings: samples)
            let item = FoodPlateItem(name: solid.name, isolatedOnFlatSurface: true,
                                     imagePortion: .init(grams: vision, count: 1))
            return FoodReview(label: .init(scaleGrams: scale), meals: [meal], items: [item], volumeML: volume)
        }
        // The depth estimate (210 g) is selected even if the image also supplies a weight.
        // Neither the presence nor the absence of an AI estimate should bypass this check.
        for vision in [210, 135, nil] as [Int?] {
            var result = review([98, 102], vision: vision)
            XCTAssertEqual(result.lines[0].proposal?.source, .depth)
            XCTAssertEqual(result.lines[0].proposal?.fullGrams, 210)
            XCTAssertTrue(result.lines[0].weightConflict)
            XCTAssertNil(result.reviewedMeal(forCalculator: true))
            result.lines[0].useTypicalPortion()
            XCTAssertEqual(result.reviewedMeal(forCalculator: true)?.food?.parts.first?.quantity, 100)
            XCTAssertTrue(result.lines[0].isEstimatedPortion)
            XCTAssertNil(result.lines[0].weighing)
        }
        let usual = review([198, 206], vision: 210)
        XCTAssertFalse(usual.lines[0].weightConflict)
        XCTAssertEqual(usual.reviewedMeal(forCalculator: true)?.food?.parts.first?.quantity, 210)
        XCTAssertFalse(review([98, 102], vision: 210, scale: 215).lines[0].weightConflict)
    }

    @MainActor func testUnidentifiedPackageAsksOneQuestionAndRetainsNoNumbers() throws {
        let product = FoodPackageProduct(name: "Ukendt variant", amount: nil, unit: nil, carbsPer100: nil,
            sourceURL: nil, lookupReason: .unknownVariant, panel: "unknownVariant")
        let entry = MealPhotoEntry(id: UUID(), food: nil, product: product)
        var draft = AutomaticMealPhoto.draft(label: .init(), meals: [], entries: [entry], depth: nil)
        let line = try XCTUnwrap(draft.lines.first)
        XCTAssertTrue(line.needsVariant)
        XCTAssertEqual(line.reviewQuestion, "Hvilken variant er det?")
        XCTAssertNil(draft.reviewedMeal(forCalculator: true))
        XCTAssertTrue(draft.applyMealChange(.init(id: line.id, action: "variant", value: nil,
                                                   unit: nil, name: "Fjord Milkshake Vanilje")))
        XCTAssertNil(draft.reviewedMeal(forCalculator: true))
        XCTAssertNil(draft.lines.first?.productSize)
        XCTAssertNil(draft.lines.first?.declaration)
        XCTAssertTrue(draft.lines.first?.revisedProduct == true)
    }

    @MainActor func testOneSpecificMessageWhenPackAndProductDisagree() throws {
        let item = FoodPackageProduct(name: "Fjord Dressing", amount: 450, unit: .g, carbsPer100: nil,
            sourceURL: nil, lookupReason: .sizeConflict, panel: "absent")
        let label = FoodLabelRead().combining(item)
        let draft = FoodReview(label: label, meals: [])
        XCTAssertTrue(label.productConflict)
        XCTAssertEqual(draft.frontNotice, FoodPackageProduct.LookupReason.sizeConflict.explanation)
        XCTAssertNil(draft.reviewedMeal(forCalculator: true))
        XCTAssertNil(FoodFrontChoice(front: label, meals: []))
    }

    @MainActor func testRetryKeepsServingAndRechecksEstimatesWithoutReusingOldApproval() throws {
        var old = FoodPackageProduct(name: "Fjord Dressing", amount: 240, unit: .g, carbsPer100: nil,
            sourceURL: nil, lookupReason: .technical, lookupToken: String(repeating: "a", count: 64),
            panel: "absent", estimatedCarbsPer100: 25)
        old.serving = .init(kind: .dispense, amount: 15)
        let fresh = FoodPackageProduct(name: old.name, amount: 240, unit: .g, carbsPer100: 10,
            sourceURL: URL(string: "https://fjord.dk/mad"), sourceKind: .manufacturer, sourceName: old.name,
            panel: "absent", sourceMarket: "DK", sourceColumn: "pr. 100 g", carbohydrateRow: "Kulhydrat 10 g")
        let retried = FoodLabelRead().combining(old).afterRetry(fresh)
        let choice = try XCTUnwrap(FoodFrontChoice(front: retried, meals: []))
        XCTAssertEqual(choice.quickAmount, 15)
        XCTAssertNil(choice.meal(quantity: 15, panelConfirmed: false, checking: []))
        XCTAssertEqual(choice.meal(quantity: 15, panelConfirmed: true, checking: [])?.grams, 1.5)
        let entry = MealPhotoEntry(id: UUID(), food: nil, product: old)
        var draft = FoodReview(label: .init(), meals: [], entries: [entry], depth: nil)
        XCTAssertTrue(draft.resolveLookup(id: entry.id, product: fresh, meals: []))
        XCTAssertNil(draft.portion)
        XCTAssertTrue(draft.prefersServing)
        draft.confirmNutrition(try XCTUnwrap(draft.pendingNutrition))
        XCTAssertEqual(draft.portion?.calculatedGrams, 1.5)
        XCTAssertFalse(draft.resolveLookup(id: entry.id, product: fresh, meals: []))
    }

    @MainActor func testVerifiedServingWithoutNetNeedsNewIdentityAndNeverBecomesAPackSize() throws {
        let item = FoodPackageProduct(name: "Fjord Mango", amount: nil, unit: .ml, carbsPer100: 9,
            sourceURL: URL(string: "https://fjord.dk/drik"), lookupReason: .sizeMissing,
            sourceKind: .manufacturer, sourceName: "Fjord Mango", panel: "absent", sourceMarket: "DK",
            sourceColumn: "pr. 100 ml", carbohydrateRow: "Kulhydrat 9 g")
        let label = FoodLabelRead().combining(item)
        let first = try XCTUnwrap(FoodFrontChoice(front: label, meals: []))
        XCTAssertNil(first.quickAmount)
        let meal = try XCTUnwrap(first.meal(quantity: 175, panelConfirmed: false, checking: []))
        XCTAssertNil(meal.food?.packageAmount)
        let reused = try XCTUnwrap(FoodFrontChoice(front: label, meals: [meal]))
        XCTAssertTrue(reused.usesServing)
        XCTAssertEqual(reused.previousAmount, 175)
        XCTAssertEqual(reused.quickAmount, 175)
        XCTAssertNil(reused.size)
        XCTAssertNil(reused.meal(quantity: 175, panelConfirmed: false, checking: []))
        let accepted = try XCTUnwrap(reused.meal(quantity: 175, panelConfirmed: false, checking: [meal]))
        XCTAssertEqual(accepted.grams, 15.75)
        XCTAssertNil(accepted.food?.packageAmount)
        XCTAssertNil(FoodLabelRead(savedFrontName: item.name).savedFrontMatch(in: [meal]))
        var renamed = meal
        renamed.food?.parts[0].name = "Fjord Ananas"
        XCTAssertNil(label.savedFrontMatch(in: [renamed]))
        let changed = FoodPackageProduct(name: item.name, amount: nil, unit: .ml, carbsPer100: 15,
            sourceURL: item.sourceURL, lookupReason: .sizeMissing, sourceKind: .manufacturer,
            sourceName: item.name, panel: "absent", sourceMarket: "DK",
            sourceColumn: "pr. 100 ml", carbohydrateRow: "Kulhydrat 15 g")
        XCTAssertNil(FoodLabelRead().combining(changed).savedFrontMatch(in: [meal]))
        var guessed = meal
        guessed.food?.parts[0].source = .vision
        XCTAssertNil(FoodFrontChoice(front: label, meals: [guessed])?.quickAmount)
        XCTAssertNil(FoodFrontChoice(front: label, meals: [meal, meal])?.quickAmount)
    }

    func testRetailMarketClaimCannotOverrideAnUnrelatedLocale() {
        for domain in ["fjord.com", "fjord.eu", "fjord.dk"] {
            for path in ["/fr/fr/dressing", "/products/dressing", "/dk/da/dressing"] {
                let product = FoodPackageProduct(name: "Fjord Dressing", amount: 240, unit: .g, carbsPer100: 10,
                    sourceURL: URL(string: "https://" + domain + path), sourceKind: .manufacturer, sourceName: "Fjord Dressing",
                    panel: "absent", sourceMarket: "DK", sourceColumn: "pr. 100 g", carbohydrateRow: "Kulhydrat 10 g")
                XCTAssertEqual(product.valid, path.hasPrefix("/dk/da/") ||
                               (domain == "fjord.dk" && path.hasPrefix("/products/")), domain + path)
            }
        }
    }

    @MainActor func testMaterialDisagreementCannotBypassCheckByAddingAnotherItem() throws {
        let json = String(decoding: wirePhoto("bottle"), as: UTF8.self)
            .replacingOccurrences(of: #""panel":"absent""#, with: #""panel":"absent","checkNutrition":true"#)
        let read = try MealAssistantRelay.recognition(Data(json.utf8))
        let choice = try XCTUnwrap(FoodFrontChoice(front: FoodLabelRead().combining(read.product), meals: []))
        XCTAssertTrue(choice.checkPanel)
        XCTAssertNil(choice.meal(quantity: 330, panelConfirmed: false, checking: []))
        XCTAssertEqual(choice.meal(quantity: 330, panelConfirmed: true, checking: [])?.grams, 12)
        var detailed = choice.draft
        detailed.lines[0].quantity = "330"
        let detailCheck = try XCTUnwrap(detailed.pendingNutrition)
        var extra = FoodLine(name: "Anden vare", basis: .init(carbs: 20, amount: 100, unit: .g))
        extra.quantity = "50"
        detailed.addIngredient(extra)
        XCTAssertEqual(detailed.lines.count, 2)
        XCTAssertEqual(detailed.pendingNutrition, detailCheck)
        XCTAssertNil(detailed.reviewedMeal(forCalculator: true))
        detailed.confirmNutrition(detailCheck)
        XCTAssertEqual(detailed.reviewedMeal(forCalculator: true)?.grams, 22)
        var checked = choice.draft
        checked.lines[0].quantity = "330"
        checked.confirmNutrition(detailCheck)
        checked.addIngredient(extra)
        XCTAssertNil(checked.pendingNutrition)
        XCTAssertEqual(checked.reviewedMeal(forCalculator: true)?.grams, 22)
        var mixed = FoodReview(label: .init(), meals: [], entries: read.entries, depth: nil)
        mixed.lines.append(FoodLine(name: "Anden vare", basis: .init(carbs: 20, amount: 100, unit: .g)))
        mixed.lines[1].quantity = "50"
        XCTAssertNil(mixed.portion)
        XCTAssertNil(mixed.reviewedMeal(forCalculator: true))
        let pending = try XCTUnwrap(mixed.pendingNutrition)
        XCTAssertNil(mixed.separateProduct(pending.id, excluding: []))
        mixed.confirmNutrition(pending)
        XCTAssertEqual(mixed.separateProduct(pending.id, excluding: [])?.food?.sourceKind, .manufacturer)
        XCTAssertNil(mixed.pendingNutrition)
        XCTAssertEqual(mixed.reviewedMeal(forCalculator: true)?.grams, 22)
        let next = try MealAssistantRelay.recognition(Data(json.replacingOccurrences(
            of: "10000000-0000-4000-8000-000000000000", with: "20000000-0000-4000-8000-000000000000").utf8))
        var newDraft = FoodReview(label: .init(), meals: [], entries: next.entries, depth: nil)
        newDraft.confirmNutrition(pending)
        XCTAssertNil(newDraft.reviewedMeal(forCalculator: true))
    }

    @MainActor func testAWholeStockItemCannotBecomeAnAutomaticPortion() throws {
        let data = Data(#"{"mealVersion":2,"items":[{"id":"10000000-0000-4000-8000-000000000000","food":{"name":"rugbrød","stock":true,"partial":false,"uncertain":false,"visibleGrams":900,"pieces":1,"carbsPer100g":42}}],"isolated":true}"#.utf8)
        let read = try MealAssistantRelay.recognition(data)
        XCTAssertFalse(try XCTUnwrap(read.items.first).isolatedOnFlatSurface)
        let review = FoodReview(label: .init(), meals: [], entries: read.entries, depth: nil)
        XCTAssertEqual(review.lines.first?.quantity, "")
        XCTAssertNil(review.reviewedMeal(forCalculator: true))
        XCTAssertTrue(FoodPackageProduct.compatibleName("Fjord Muesli Fruit & Nuts", "Fjord Mysli Frugt og Nødder"))
        XCTAssertFalse(FoodPackageProduct.compatibleName("Fjord Muesli Fruit & Nuts", "Fjord Mysli Frugt og Mandler"))
    }

    private func productReply(_ scenario: String) throws -> FoodPackageProduct {
        let reply = try MealAssistantRelay.recognition(wirePhoto(scenario))
        return try XCTUnwrap(reply.product)
    }

    @MainActor func testPhotoAmountAndDictationStayInTheDraftUntilExplicitWeighing() throws {
        let item = FoodPlateItem(name: "Appelsin", imagePortion: .init(grams: 135, count: 1))
        var draft = AutomaticMealPhoto.draft(label: .init(), meals: [], entries: [
            .init(id: UUID(), food: item, product: nil)
        ], depth: nil)
        let baseline = draft
        let photo = try XCTUnwrap(draft.lines.first)
        XCTAssertEqual(photo.photoAmountText, "Ca. 135 g uden skræl")
        XCTAssertTrue(photo.canEditPhotoWeight)
        XCTAssertNil(photo.weighing)
        XCTAssertTrue(draft.correctFood("Den vejer 205 gram."))
        XCTAssertEqual(draft.lines.first?.photoAmountText, "205 g uden skræl")
        XCTAssertEqual(draft.reviewedMeal(forCalculator: true)?.grams, 16.81)
        XCTAssertNil(draft.lines.first?.weighing)
        draft.lines[0].confirmTypedWeight()
        XCTAssertEqual(draft.lines[0].weighing?.grams, 205)
        XCTAssertEqual(draft.lines[0].weighing?.estimate, 135)
        XCTAssertFalse(draft.correctFood("95g"))
        for text in ["205g", "205 g", "den vejer 205g", "Den vejer 205,0 gram"] {
            var copy = baseline
            XCTAssertTrue(copy.correctFood(text), text)
            XCTAssertEqual(copy.reviewedMeal(forCalculator: true)?.grams, 16.81, text)
            XCTAssertNil(copy.lines.first?.weighing)
        }
        for text in ["205ml", "den vejer 205 ml", "den vejer 0 g", "den vejer halvdelen", "200g plus 5g"] {
            var copy = baseline
            XCTAssertFalse(copy.correctFood(text), text)
            XCTAssertEqual(copy.lines, baseline.lines)
        }
    }

    @MainActor func testTwoFoodsCannotShareOneCorrectionOrOneDepthReading() throws {
        let entries = [FoodPlateItem(name: "Gulerod", imagePortion: .init(grams: 90, count: 1)),
                       FoodPlateItem(name: "Appelsin", imagePortion: .init(grams: 135, count: 1))]
            .map { MealPhotoEntry(id: UUID(), food: $0, product: nil) }
        var draft = AutomaticMealPhoto.draft(label: .init(), meals: [], entries: entries,
                                              depth: .init(moundML: 310, wholeFruitML: nil))
        XCTAssertEqual(draft.lines.map(\.quantity), ["90", "135"])
        XCTAssertTrue(draft.lines.allSatisfy { $0.portionSource == .vision && $0.weighing == nil })
        XCTAssertFalse(draft.correctFood("Den vejer 205 gram"))
        XCTAssertFalse(draft.correctFood("205g"))
        XCTAssertTrue(draft.correctFood("205g appelsin"))
        XCTAssertEqual(draft.lines.map(\.quantity), ["90", "205"])
        XCTAssertEqual(draft.reviewedMeal(forCalculator: true)?.grams, 22.39)
        XCTAssertTrue(draft.lines[0].isMealEstimate)
    }

    @MainActor func testWholeCancelledThenHalfReopensBothDraftChoicesWithoutLogging() throws {
        let harness = try HostedHomeCalculatorHarness(attachRootImmediately: false)
        defer { harness.finish() }
        XCTAssertEqual(FoodFrontChoices.portionTitle("Halv", quantity: 50, unit: "g"), "Halv portion · 50 g")
        let front = FoodLabelRead().combining(try productReply("bottle"))
        let choice = try XCTUnwrap(FoodFrontChoice(front: front, meals: []))
        let whole = try XCTUnwrap(choice.meal(quantity: 330, panelConfirmed: false, checking: []))
        let half = try XCTUnwrap(choice.meal(quantity: 165, panelConfirmed: false, checking: []))
        XCTAssertEqual(FoodFrontChoices.portionTitle("Halv", quantity: 165, unit: "ml"), "Halv portion · 165 ml")
        XCTAssertTrue(choice.spokenPortion("Halv", quantity: 165).contains("165 milliliter, 6 gram kulhydrat"))
        for add in [true, false] {
            let model = PenDoseCalculatorViewModel(coreDataManager: harness.core, profileProvider: { .prefilledUnconfirmed },
                                                    offerMealDose: true, foodOnly: true)
            model.carbohydratesText = "14"
            var pending = try XCTUnwrap(model.prepareMealTransfer(whole, original: nil, photo: true)) as MealTransferPrompt.Transfer?
            let prompt = MealTransferPrompt(pending: Binding(get: { pending }, set: { pending = $0 }),
                apply: { _, _ in XCTFail("Dismissal must not apply") })
            XCTAssertEqual(pending?.combined?.grams, 26)
            prompt.isPresented.wrappedValue = false
            XCTAssertNil(pending)
            XCTAssertFalse(prompt.isPresented.wrappedValue)
            XCTAssertEqual(model.carbohydratesText, "14")
            let next = try XCTUnwrap(model.prepareMealTransfer(half, original: nil, photo: true))
            pending = next
            XCTAssertTrue(prompt.isPresented.wrappedValue)
            XCTAssertTrue(model.applyMealTransfer(next, choice: add ? .add : .replace))
            XCTAssertEqual(FoodLine.number(model.carbohydratesText), add ? 20 : 6)
            XCTAssertFalse(model.applyMealTransfer(next, choice: .add))
            XCTAssertFalse(model.didLogFromReview)
        }
        XCTAssertTrue(try harness.core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).isEmpty)
    }

    @MainActor func testEnteredPackageServingMatchesDisplayedCarbsAndTransfer() throws {
        let front = FoodLabelRead().combining(try productReply("bottle"))
        let choice = try XCTUnwrap(FoodFrontChoice(front: front, meals: []))
        for (text, carbs) in [("330", 12.0), ("165", 6.0), ("200", 7.27), ("82,5", 3.0)] {
            let quantity = try XCTUnwrap(choice.customAmount(text))
            XCTAssertEqual(choice.portionGrams(quantity), carbs)
            let accepted = try XCTUnwrap(choice.meal(quantity: quantity, panelConfirmed: false, checking: []))
            XCTAssertEqual(accepted.grams, carbs)
            XCTAssertEqual(accepted.food?.packageAmount, 330)
        }
        for text in ["", "0", "0,001", "331", "-20", "12 g", "nan"] { XCTAssertNil(choice.customAmount(text)) }
    }

    @MainActor func testServingButtonsDoNotInventAPackageFromTableOnly() throws {
        let wire = String(decoding: wirePhoto("noSize"), as: UTF8.self)
            .replacingOccurrences(of: #""amount":330,"unit":"ml","carbsPer100":null"#,
                                  with: #""amount":null,"unit":"ml","carbsPer100":null"#)
        let result = try MealAssistantRelay.recognition(Data(wire.utf8))
        let choice = try XCTUnwrap(FoodFrontChoice(front: FoodLabelRead().combining(result.product), meals: []))
        XCTAssertNil(choice.size)
        XCTAssertFalse(choice.suggestedSize)
        XCTAssertEqual(choice.quickAmount, 330)
        let selected = try XCTUnwrap(choice.meal(quantity: 165, panelConfirmed: false, checking: []))
        XCTAssertEqual(selected.grams, 6)
        XCTAssertNil(selected.food?.packageAmount)
        XCTAssertEqual(choice.meal(quantity: 330, panelConfirmed: false, checking: [])?.grams, 12)
        XCTAssertTrue(choice.spokenPortion("Brug", quantity: 165).contains("165 milliliter, 6 gram kulhydrat"))
    }

    @MainActor func testActualBottleRepliesThroughOCRSelectionTransferAndDiary() async throws {
        let harness = try HostedHomeCalculatorHarness(attachRootImmediately: false)
        defer { harness.finish() }
        let picture = syntheticFront(["Barebells", "Milkshake", "Chocolate", "No added sugar", "330 ml"])
        let read = try await FoodLabelReader.read(picture)
        XCTAssertNil(read.sharingBlock)
        let model = PenDoseCalculatorViewModel(coreDataManager: harness.core, profileProvider: { .prefilledUnconfirmed },
                                                offerMealDose: true, foodOnly: true)
        let front = read.combining(try productReply("bottle"))
        let choice = try XCTUnwrap(FoodFrontChoice(front: front, meals: []))
        XCTAssertEqual(choice.sourceTitle, "Fra producenten")
        XCTAssertEqual(choice.basis, FoodBasis(carbs: 12, amount: 330, unit: .ml))
        XCTAssertFalse(choice.suggestedSize)
        XCTAssertTrue(choice.spokenPortion("Halv", quantity: 165).contains("165 milliliter, 6 gram kulhydrat"))
        XCTAssertNil(choice.meal(quantity: 331, panelConfirmed: false, checking: []))
        let half = try XCTUnwrap(choice.meal(quantity: 165, panelConfirmed: false, checking: []))
        XCTAssertEqual(half.grams, 6)
        let transfer = try XCTUnwrap(model.prepareMealTransfer(half, original: nil, photo: true))
        XCTAssertTrue(model.applyMealTransfer(transfer, choice: .replace))
        XCTAssertEqual(FoodLine.number(model.carbohydratesText), 6)
        XCTAssertTrue(model.insulinToLogText.isEmpty)
        XCTAssertFalse(model.didLogFromReview)
        var again = half
        again.food = MealDiaryDetails(food: half.food).snapshot(for: 6)?.food
        XCTAssertEqual(again.food?.sourceKind, .manufacturer)
        var edit = try XCTUnwrap(FoodReview(editing: again, original: nil))
        XCTAssertEqual(edit.package, 330)
        XCTAssertTrue(edit.correctFood("330 ml"))
        XCTAssertEqual(edit.reviewedMeal()?.grams, 12)
        XCTAssertTrue(edit.correctFood("kun halvdelen"))
        XCTAssertEqual(edit.reviewedMeal()?.grams, 6)
        XCTAssertTrue(edit.correctFood("200 ml"))
        XCTAssertEqual(edit.reviewedMeal()?.grams, 7.27)
        XCTAssertTrue(edit.correctFood("det er vanilje"))
        XCTAssertNil(edit.reviewedMeal())
        XCTAssertNil(edit.lines.first?.mealSourceURL)
        let id = try XCTUnwrap(edit.lines.first?.id)
        XCTAssertFalse(edit.resolveLookup(id: id, product: try productReply("bottle"), meals: []))
        XCTAssertTrue(edit.resolveLookup(id: id, product: try productReply("vanilla"), meals: []))
        XCTAssertEqual(edit.reviewedMeal()?.grams, 12)
        XCTAssertFalse(edit.resolveLookup(id: id, product: try productReply("vanilla"), meals: []))
    }

    func testMealNamesKeepBothFlavoursWhenThePackageUsesASlash() throws {
        let name = FoodPackageProduct.cleanName("Fjord  Yoghurt  æble / hindbær")
        XCTAssertEqual(name, "Fjord Yoghurt æble hindbær")
        XCTAssertTrue(FoodPackageProduct.compatibleName(name, "Fjord Yoghurt hindbær og æble"))
        XCTAssertFalse(FoodPackageProduct.compatibleName(name, "Fjord Yoghurt hindbær og lime"))
        for invalid in ["Fjord 1/2", "Fjord mango//lime", "https://example.dk/juice", "Fjord mg/dl"] {
            XCTAssertFalse(FoodPackageProduct.validName(FoodPackageProduct.cleanName(invalid)))
        }
    }

    @MainActor func testServerFixturesKeepUnresolvedItemsAndSeparatePackages() throws {
        for key in ["fallback", "wrongFlavor", "timeout", "zero"] {
            let read = FoodLabelRead().combining(try productReply(key))
            XCTAssertNil(FoodFrontChoice(front: read, meals: []))
            let draft = FoodReview(label: read, meals: [])
            XCTAssertNil(draft.reviewedMeal())
            XCTAssertEqual(draft.confirmedZeroPackage, key == "zero")
            XCTAssertEqual(read.retryToken != nil, key == "timeout")
        }
        // A producer zero with an outstanding conflict is not confirmed.
        var flagged = try productReply("zero")
        flagged.checkNutrition = true
        var disputed = FoodReview(label: FoodLabelRead().combining(flagged), meals: [])
        let check = try XCTUnwrap(disputed.pendingNutrition)
        XCTAssertFalse(disputed.confirmedZeroPackage)
        disputed.lines[0].quantity = "330"
        XCTAssertFalse(disputed.hasOnlyZeroValues)
        disputed.confirmNutrition(check)
        XCTAssertTrue(disputed.confirmedZeroPackage)
        XCTAssertNil(disputed.reviewedMeal(forCalculator: true))
        let noSize = FoodLabelRead().combining(try productReply("noSize"))
        XCTAssertTrue(try XCTUnwrap(FoodFrontChoice(front: noSize, meals: [])).suggestedSize)
        let reply = try MealAssistantRelay.recognition(wirePhoto("double"))
        let pair = AutomaticMealPhoto.draft(label: .init(), meals: [], entries: reply.entries, depth: nil)
        XCTAssertEqual(Set(pair.lines.map(\.id)).count, 2)
        XCTAssertEqual(pair.reviewedMeal()?.grams, 24)
        let latte = try MealAssistantRelay.recognition(wirePhoto("latte"))
        XCTAssertEqual(latte.items.count, 1)
        let mixed = try MealAssistantRelay.recognition(wirePhoto("mixed"))
        var draft = AutomaticMealPhoto.draft(label: .init(), meals: [], entries: mixed.entries, depth: nil)
        XCTAssertEqual(draft.lines.count, 2)
        let roll = try XCTUnwrap(draft.lines.first)
        XCTAssertTrue(draft.correctFood("200 ml"))
        XCTAssertEqual(draft.lines.first, roll)
        XCTAssertTrue(draft.correctFood("det er vanilje"))
        XCTAssertEqual(draft.lines.first, roll)
        XCTAssertNil(draft.reviewedMeal())
        let last = try XCTUnwrap(draft.lines.last)
        draft.removeIngredient(last.id)
        XCTAssertEqual(draft.lines, [roll])
        // The model explicitly flags the roll as cut off by the frame. Removing
        // a different row must not confirm the visible weight for the user.
        XCTAssertNil(draft.reviewedMeal())
        XCTAssertEqual(roll.proposal?.fullGrams, 32)
        draft.lines[0].chooseFraction(1)
        XCTAssertEqual(draft.reviewedMeal()?.grams, 16.48)
    }

    @MainActor func testEstimatedPackageKeepsEstimateAndProtectsUnknown() throws {
        var item = FoodPackageProduct(name: "Drik Kakao", amount: 300, unit: .ml, carbsPer100: nil, sourceURL: nil,
                                      lookupReason: .noSource, panel: "absent", estimatedCarbsPer100: 6.5)
        let choice = try XCTUnwrap(FoodFrontChoice(front: .init().combining(item), meals: []))
        XCTAssertTrue(choice.isEstimate)
        XCTAssertTrue(choice.spokenPortion("Halv", quantity: 150).contains("Godkend AI-skøn"))
        let meal = try XCTUnwrap(choice.meal(quantity: 150, panelConfirmed: false, checking: []))
        XCTAssertEqual(meal.grams, 9.75)
        let diary = MealDiaryDetails(food: meal.food).snapshot(for: meal.grams)
        XCTAssertTrue(diary?.food?.parts.first?.aiNutrition == true)
        XCTAssertEqual(diary?.food?.packageSource, .estimate)
        item.estimatedCarbsPer100 = nil
        XCTAssertNil(FoodFrontChoice(front: .init().combining(item), meals: []))
    }

    private let exampleMilkshake = "Barebells Milkshake Chocolate"

    private func scan(_ texts: [String]) -> FoodLabelRead {
        let fragments = texts.enumerated().map { pair -> FoodLabelReader.Fragment in
            let y = 0.77 - 0.11 * CGFloat(pair.offset)
            return .init(text: pair.element, box: .init(x: 0.29, y: y, width: 0.42, height: 0.048))
        }
        let front = FoodLabelReader.analyze(fragments: fragments, barcodes: [], savedNames: [])
        let suggested = FoodPackageProduct(name: exampleMilkshake, amount: 330, unit: .ml,
                                          carbsPer100: nil, sourceURL: nil)
        return front.combining(suggested)
    }

    func testMissingMarketingClaimAloneDoesNotProveVariantConflict() {
        let main = ["BAREBELLS", "MILKSHAKE", "CHOCOLATE FLAVOUR"]
        for claim in ["NO ADDED SUGAR", "UDEN TILSAT SUKKER"] {
            let read = scan(main + [claim, "330 ml"])
            XCTAssertNotEqual(read.frontConflict, .variantConflict)
            XCTAssertTrue(read.packMarks.contains(.init(amount: 330, unit: .ml)))
            // A candidate name is never enough to supply a nutrition value.
            XCTAssertNil(read.basis)
            XCTAssertNil(FoodFrontChoice(front: read, meals: []))
        }
    }

    func testRealFlavourConflictIsNotLostInTranslation() {
        for word in ["STRAWBERRY", "JORDBÆR", "VANILLA", "VANILJE"] {
            let read = scan(["BAREBELLS", "MILKSHAKE", word, "330 ml"])
            XCTAssertEqual(read.frontConflict, .variantConflict, word)
            XCTAssertNil(read.basis)
            XCTAssertNil(FoodFrontChoice(front: read, meals: []))
        }
    }

    func testLocalMathUsesExplicitSourceQuantity() throws {
        let direct = FoodBasis(carbs: 12, amount: 330, unit: .ml)
        XCTAssertEqual(try XCTUnwrap(direct.grams(for: 330)), 12, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(direct.grams(for: 165)), 6, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(direct.grams(for: 110)), 4, accuracy: 0.000001)
    }

    func testDiaryCopyPreservesPackageSizeAndSourceButNoBarcodeOrLearning() throws {
        let basis = FoodBasis(carbs: 12, amount: 330, unit: .ml)
        let part = FoodPortion.Part(name: exampleMilkshake, basis: basis, quantity: 165)
        let food = FoodPortion(packageAmount: 330, parts: [part], packageSource: .product)
        let copy = try XCTUnwrap(MealDiaryDetails(food: food).snapshot(for: 6)?.food)
        XCTAssertEqual(copy.packageAmount, 330)
        XCTAssertEqual(copy.packageSource, .product)
        XCTAssertEqual(copy.parts.first?.quantity, 165)
        XCTAssertEqual(copy.calculatedGrams, 6)
        XCTAssertNil(copy.barcode)
        XCTAssertNil(copy.photoCorrections)
    }
    @MainActor func testAddingTwoRoundedPackagesUsesWholeMealSum() throws {
        let harness = try HostedHomeCalculatorHarness(attachRootImmediately: false)
        defer { harness.finish() }
        let model = PenDoseCalculatorViewModel(coreDataManager: harness.core, profileProvider: { .prefilledUnconfirmed },
                                                offerMealDose: true, foodOnly: true)
        func bottle(_ name: String, _ density: Double) throws -> PenFavoriteMeal {
            let food = FoodPortion(packageAmount: 250, parts: [
                .init(name: name, basis: .init(carbs: density, amount: 100, unit: .ml), quantity: 125)
            ], packageSource: .panel)
            return PenFavoriteMeal(name: name, grams: try XCTUnwrap(food.calculatedGrams), kind: .normal, food: food)
        }
        let first = try bottle("Juice Appelsin", 7.3)
        let second = try bottle("Kakao", 11.5)
        let start = try XCTUnwrap(model.prepareMealTransfer(first, original: nil, photo: true))
        XCTAssertTrue(model.applyMealTransfer(start, choice: .replace))
        let addition = try XCTUnwrap(model.prepareMealTransfer(second, original: nil, photo: true))
        XCTAssertEqual(addition.combined?.grams, 23.50)
        XCTAssertTrue(model.applyMealTransfer(addition, choice: .add))
        XCTAssertEqual(FoodLine.number(model.carbohydratesText), 23.50)
        XCTAssertFalse(model.applyMealTransfer(addition, choice: .add))
        XCTAssertTrue(model.undoMealTransfer())
        XCTAssertEqual(FoodLine.number(model.carbohydratesText), first.grams)
        XCTAssertEqual(model.insulinToLogText, "")
        XCTAssertFalse(model.didLogFromReview)
    }



    @MainActor private func mealAnswer() -> FoodReview {
        let bread = FoodPlateItem(name: "Et halvt rundstykke", imagePortion: .init(grams: 32, count: nil), aiCarbsPer100g: 50)
        let drink = FoodPackageProduct(name: "Rynkeby Æblejuice", amount: 200, unit: .ml, carbsPer100: 10,
            sourceURL: URL(string: "https://rynkeby.dk/produkter/juice"), sourceKind: .manufacturer, panel: "absent")
        return AutomaticMealPhoto.draft(label: .init(), meals: [], entries: [
            .init(id: UUID(), food: bread, product: nil), .init(id: UUID(), food: nil, product: drink)
        ], depth: nil)
    }

    @MainActor func testMixedPhotoApprovedTransferOrCancelWithAnExistingBolusDraft() throws {
        let harness = try HostedHomeCalculatorHarness(attachRootImmediately: false)
        defer { harness.finish() }
        var review = mealAnswer()
        XCTAssertTrue(review.correctFood("Jeg drikker kun halvdelen af juicen."))
        let approved = try XCTUnwrap(review.reviewedMeal(forCalculator: true))
        let model = PenDoseCalculatorViewModel(coreDataManager: harness.core, profileProvider: { .prefilledUnconfirmed },
                                                offerMealDose: true, foodOnly: true)
        model.carbohydratesText = "14"
        let cancelled = try XCTUnwrap(model.prepareMealTransfer(approved, original: nil, photo: true))
        XCTAssertEqual(cancelled.combined?.grams, 40)
        XCTAssertEqual(model.carbohydratesText, "14")
        XCTAssertFalse(model.didLogFromReview)
        model.carbohydratesText = "15"
        XCTAssertFalse(model.applyMealTransfer(cancelled, choice: .replace))
        let addition = try XCTUnwrap(model.prepareMealTransfer(approved, original: nil, photo: true))
        XCTAssertTrue(model.applyMealTransfer(addition, choice: .add))
        XCTAssertEqual(FoodLine.number(model.carbohydratesText), 41)
        XCTAssertFalse(model.applyMealTransfer(addition, choice: .add))
        let replacement = try XCTUnwrap(model.prepareMealTransfer(approved, original: nil, photo: true))
        XCTAssertNil(replacement.combined)
        XCTAssertTrue(model.applyMealTransfer(replacement, choice: .replace))
        XCTAssertEqual(FoodLine.number(model.carbohydratesText), 26)
        XCTAssertTrue(model.canUndoMealTransfer)
        XCTAssertEqual(model.insulinToLogText, "")
        XCTAssertFalse(model.didLogFromReview)
    }

    @MainActor func testLateCorrectionCannotReplaceEditedMealOrApplyTwice() throws {
        var draft = mealAnswer()
        let text = "Jeg drikker halvdelen"
        let request = MealEditRequest(text: text, review: draft)
        let target = try XCTUnwrap(request.items.last)
        let change = MealPhotoChange(id: target.id, action: "scale", value: 0.5, unit: nil, name: nil)
        let updated = try XCTUnwrap(request.applying(change, to: draft, text: text, active: request.id))
        XCTAssertEqual(updated.reviewedMeal()?.grams, 26)
        XCTAssertNil(request.applying(change, to: updated, text: text, active: request.id))
        XCTAssertNil(request.applying(change, to: draft, text: text, active: nil))
        XCTAssertNil(request.applying(change, to: draft, text: text, active: UUID()))
        XCTAssertNil(request.applying(change, to: draft, text: "Lad det stå", active: request.id))
        draft.lines[0].quantity = "40"
        XCTAssertNil(request.applying(change, to: draft, text: text, active: request.id))
        XCTAssertEqual(draft.lines.last?.quantity, "200")
        XCTAssertEqual(draft.reviewedMeal()?.grams, 40)
    }

    @MainActor func testMealCorrectionTimeoutKeepsDraftAndDoesNotRetry() async throws {
        let draft = mealAnswer()
        let request = MealEditRequest(text: "Halv juice", review: draft)
        var sends = 0
        do {
            _ = try await request.fetch { text, items in
                sends += 1
                XCTAssertEqual(text, request.text)
                XCTAssertEqual(items.count, 2)
                throw URLError(.timedOut)
            }
            XCTFail("Timeout cannot resolve an edit")
        } catch { XCTAssertEqual((error as? URLError)?.code, .timedOut) }
        XCTAssertEqual(sends, 1)
        XCTAssertTrue(request.current(draft, text: request.text))
        XCTAssertEqual(draft.reviewedMeal()?.grams, 36)
    }

    @MainActor func testSmallLabelKeepsOtherFoodsOnlyWhenAllowedAndNotRetaking() {
        var label = FoodLabelRead(basis: .init(carbs: 10, amount: 100, unit: .ml), evidence: "Kulhydrat",
                                  panelCrop: CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.5))
        XCTAssertFalse(AutomaticMealPhoto.keepMealFrame(label, allowsLabels: false))
        XCTAssertTrue(AutomaticMealPhoto.keepMealFrame(label, allowsLabels: true))
        label.isDeclarationRetake = true
        XCTAssertFalse(AutomaticMealPhoto.keepMealFrame(label, allowsLabels: true))
        label.isDeclarationRetake = false
        label.sharingBlock = "Uklart billede"
        XCTAssertFalse(AutomaticMealPhoto.keepMealFrame(label, allowsLabels: true))
    }

    @MainActor func testMixedPhotoZeroRequiresItsOwnDecisionBeforeReview() throws {
        func draft(_ food: FoodPlateItem) -> FoodReview {
            let other = FoodPlateItem(name: "prøveret", imagePortion: .init(grams: 100, count: nil), aiCarbsPer100g: 10)
            return FoodReview(label: .init(), meals: [], entries: [
                .init(id: UUID(), food: other, product: nil), .init(id: UUID(), food: food, product: nil)
            ], depth: nil)
        }
        let item = FoodPlateItem(name: "prøvetilbehør", imagePortion: .init(grams: 90, count: nil), aiCarbsPer100g: 0)
        var review = draft(item)
        XCTAssertNil(review.lines[1].declaration)
        XCTAssertNil(review.reviewedMeal(forCalculator: true))
        XCTAssertEqual(review.lines[1].aiProposal?.carbs, 0)
        XCTAssertEqual(review.lines[1].mealSourceTitle, "AI-skøn · Afventer bekræftelse")
        var corrected = review
        corrected.lines[1].editName("noget andet")
        corrected.lines[1].acceptAIProposal()
        XCTAssertNil(corrected.reviewedMeal(forCalculator: true))
        review.lines[1].acceptAIProposal()
        let meal = try XCTUnwrap(review.reviewedMeal(forCalculator: true))
        XCTAssertEqual(meal.grams, 10)
        XCTAssertEqual(meal.food?.parts.last?.aiNutrition, true)
        XCTAssertEqual(meal.food?.parts.last?.quantity, 90)
        XCTAssertEqual(meal.food?.parts.last?.basis.carbs, 0)
        for modify: (inout FoodPlateItem) -> Void in [
            { $0.aiCarbsPer100g = nil }, { $0.needsIdentityChoice = true }, { $0.isSharedStock = true },
            { $0.possibleExtra = true }, { $0.alternativeNames = ["alternativ"] },
            { $0.portionDisagreement = true }, { $0.imagePortion = nil }, { $0.isPartialFruit = true }
        ] {
            var uncertain = item
            modify(&uncertain)
            var pending = draft(uncertain)
            XCTAssertNil(pending.lines[1].aiProposal)
            pending.lines[1].acceptAIProposal()
            XCTAssertNil(pending.reviewedMeal(forCalculator: true))
        }
    }

    @MainActor func testOnlyExplicitZeroCanBeDisplayedAndNeverTransferredOnItsOwn() {
        for value in [Double?.none, 0] {
            let drink = FoodPackageProduct(name: "Drik Light", amount: 250, unit: .ml, carbsPer100: nil,
                sourceURL: nil, lookupReason: .noSource, panel: "absent", estimatedCarbsPer100: value)
            let draft = AutomaticMealPhoto.draft(label: .init(), meals: [], entries: [
                .init(id: UUID(), food: nil, product: drink)
            ], depth: nil)
            XCTAssertEqual(draft.hasOnlyZeroValues, value != nil)
            XCTAssertFalse(draft.confirmedZeroPackage)
            XCTAssertNil(draft.reviewedMeal(forCalculator: true))
        }
    }

    @MainActor private func syntheticEANImage() -> Data {
        // EAN-13 fixture 4006381333931, no photo library or camera needed.
        let bars = "10100011010100111010111101111010001001011001101010100001010000101000010111010010000101100110101"
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: .init(width: 1200, height: 1220), format: format)
        return renderer.pngData { context in
            UIColor.white.setFill()
            context.fill(.init(x: 0, y: 0, width: 1200, height: 1220))
            for (index, row) in ["Æblejuice", "Næringsindhold pr. 100 ml", "Kulhydrat  10 g",
                                 "heraf sukkerarter  5,0 g", "Nettoindhold  250 ml"].enumerated() {
                (row as NSString).draw(at: CGPoint(x: 74, y: 80 + index * 133), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 66, weight: .medium), .foregroundColor: UIColor.black])
            }
            UIColor.black.setFill()
            for (index, bar) in bars.enumerated() where bar == "1" {
                context.fill(.init(x: 315 + 6 * index, y: 800, width: 6, height: 288))
            }
        }
    }

    @MainActor func testFrontWithoutCodeToEditableDraft() async throws {
        let harness = try HostedHomeCalculatorHarness(attachRootImmediately: false)
        defer { harness.finish() }
        let measured = ProcessInfo.processInfo
        let image = syntheticFront()
        let names = FoodFrontListing.references.flatMap(\.names)
        var library = [PenFavoriteMeal]()
        for run in 0...1 {
            let model = PenDoseCalculatorViewModel(coreDataManager: harness.core, profileProvider: { .prefilledUnconfirmed },
                                                   offerMealDose: true, foodOnly: true)
            let start = measured.systemUptime
            let read = try await FoodLabelReader.read(image, savedNames: names + library.map(\.name))
            let scanned = measured.systemUptime
            XCTAssertNil(read.barcode)
            XCTAssertNil(read.basis)
            XCTAssertNil(read.sharingBlock)
            let match = try XCTUnwrap(FoodFrontChoice(front: read, meals: library))
            XCTAssertEqual(match.draft.original, library.first)
            XCTAssertNil(match.draft.reviewedMeal())
            XCTAssertNil(match.draft.label.barcode)
            let chosen = try XCTUnwrap(match.meal(quantity: 250, panelConfirmed: false, checking: library))
            XCTAssertNil(chosen.food?.barcode)
            XCTAssertTrue(model.useScannedFood(chosen, original: match.draft.original))
            model.includeInsulin()
            let end = measured.systemUptime
            print("Front no barcode run", run, "OCR ms", (scanned - start) * 1000, "total ms", (end - start) * 1000)
            XCTAssertEqual(chosen.grams, 18.25)
            XCTAssertEqual(chosen.food?.packageAmount, 500)
            XCTAssertEqual(chosen.food?.packageSource, run == 0 ? .product : .saved)
            XCTAssertEqual(model.insulinToLogText, "")
            XCTAssertEqual(FoodLine.number(model.carbohydratesText), 18.25)
            model.carbohydratesText = "14"
            let whole = try XCTUnwrap(match.meal(quantity: 500, panelConfirmed: false, checking: library))
            let transfer = try XCTUnwrap(model.prepareMealTransfer(whole, original: match.draft.original, photo: true))
            XCTAssertEqual(model.carbohydratesText, "14")
            XCTAssertNil(transfer.combined, "Do not duplicate a product in an open draft")
            let manual = PenDoseCalculatorViewModel(coreDataManager: harness.core, profileProvider: { .prefilledUnconfirmed },
                                                    offerMealDose: true, foodOnly: true)
            manual.carbohydratesText = "14"
            let addition = try XCTUnwrap(manual.prepareMealTransfer(whole, original: match.draft.original, photo: true))
            XCTAssertEqual(addition.combined?.grams, 50.5)
            XCTAssertEqual(manual.carbohydratesText, "14")
            library = [chosen]
        }
    }

    @MainActor func testPlainWaterFrontVisionWithoutADeclaration() async throws {
        let generic = FoodPackageProduct(name: "Danskvand", amount: nil, unit: nil, carbsPer100: nil,
                                         sourceURL: nil, lookupReason: .unknownVariant)
        let unidentified = FoodReview(label: FoodLabelRead().combining(generic), meals: [])
        XCTAssertEqual(unidentified.title, "Danskvand")
        XCTAssertEqual(unidentified.waterFront, .unspecified)
        XCTAssertEqual(unidentified.waterFront?.needsConfirmation, true)
        XCTAssertNil(unidentified.reviewedMeal(forCalculator: true))
        let label = try await FoodLabelReader.read(syntheticFront(["EGEKILDE", "MED BRUS"]))
        XCTAssertEqual(label.waterMark, .sparkling)
        let draft = AutomaticMealPhoto.draft(label: label, meals: [], items: [], depth: nil)
        XCTAssertEqual(draft.waterFront, .sparkling)
        XCTAssertNil(draft.reviewedMeal(forCalculator: true))
        let juice = try await FoodLabelReader.read(syntheticFront(["EGEKILDE", "JUICY"]))
        let brand = FoodPackageProduct(name: "Egekilde", amount: nil, unit: .ml, carbsPer100: nil, sourceURL: nil)
        XCTAssertNil(FoodReview(label: juice.combining(brand), meals: []).waterFront)
    }

    @MainActor private func syntheticFront(_ rows: [String] = ["Arla", "Protein", "Food To Go", "Chocolate Caramel"]) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: .init(width: 940, height: 900), format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(.init(x: 0, y: 0, width: 940, height: 900))
            for (i, row) in rows.enumerated() {
                (row as NSString).draw(at: CGPoint(x: 175, y: 195 + i * 120), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 56, weight: .medium), .foregroundColor: UIColor.black])
            }
        }
    }

    @MainActor func testSyntheticKnownPackageImageToEditableDraft() async throws {
        let harness = try HostedHomeCalculatorHarness(attachRootImmediately: false)
        defer { harness.finish() }
        let model = PenDoseCalculatorViewModel(coreDataManager: harness.core, profileProvider: { .prefilledUnconfirmed },
                                               offerMealDose: true, foodOnly: true)
        let data = syntheticEANImage()
        let code = "4006381333931"
        let basis = FoodBasis(carbs: 10, amount: 100, unit: .ml)
        let food = FoodPortion(barcode: code, packageAmount: 250,
            parts: [.init(name: "Æblejuice", basis: basis, quantity: 250)], packageSource: .panel)
        let stored = PenFavoriteMeal(name: "Æblejuice", grams: 25, kind: .normal, food: food)
        let start = ProcessInfo.processInfo.systemUptime
        var read = try await FoodLabelReader.read(data)
        XCTAssertEqual(read.basis, basis)
        XCTAssertEqual(read.packageAmount, 250)
        if let observed = read.barcode {
            XCTAssertEqual(observed, code)
        } else {
            // Vision can return no EAN observations on Simulator. Keep OCR real and
            // explicitly inject the recognized fixture code at the scanner boundary.
            print("Synthetic meal simulator EAN supplied at scanner boundary")
            read.barcode = code
        }
        let afterOCR = ProcessInfo.processInfo.systemUptime
        let fast = try XCTUnwrap(ConfirmedPackageDraft(label: read, meals: [stored], imageBlock: nil, followUp: false))
        let chosen = try XCTUnwrap(fast.meal(for: .half, checking: [stored]))
        XCTAssertTrue(model.useScannedFood(chosen, original: fast.original))
        model.includeInsulin()
        let end = ProcessInfo.processInfo.systemUptime
        print("Synthetic meal EAN image to draft ms", (end - start) * 1000, "after OCR", (end - afterOCR) * 1000)
        XCTAssertEqual(chosen.grams, 12.5)
        XCTAssertEqual(model.insulinToLogText, "")
        XCTAssertEqual(FoodLine.number(model.carbohydratesText), 12.5)
        model.carbohydratesText = "14"
        XCTAssertEqual(model.carbohydratesText, "14")
        XCTAssertEqual(fast.meal(for: .whole, checking: [stored])?.grams, 25)
        XCTAssertNil(fast.meal(for: .whole, checking: []))
        var modified = stored
        modified.name = "Anden variant"
        XCTAssertNil(fast.meal(for: .half, checking: [modified]))
        let transfer = try XCTUnwrap(model.prepareMealTransfer(fast.whole, original: stored, photo: true))
        XCTAssertTrue(model.hasMealDraft)
        XCTAssertNil(transfer.combined, "The same product cannot be added twice")
        XCTAssertEqual(model.carbohydratesText, "14")
        let manualModel = PenDoseCalculatorViewModel(coreDataManager: harness.core, profileProvider: { .prefilledUnconfirmed },
                                                     offerMealDose: true, foodOnly: true)
        manualModel.carbohydratesText = "14"
        let distinct = try XCTUnwrap(manualModel.prepareMealTransfer(fast.whole, original: stored, photo: true))
        XCTAssertEqual(distinct.combined?.grams, 39)
        XCTAssertEqual(manualModel.carbohydratesText, "14")
        let manual = AutomaticMealPhoto.manualDraft(label: read, meals: [], followUp: nil)
        XCTAssertEqual(manual.label.barcode, code)
        XCTAssertEqual(manual.lines.first?.declaration, basis)
        XCTAssertEqual(manual.package, 250)
        XCTAssertNil(manual.reviewedMeal())
    }

    @MainActor func testPackageChoicesRejectAmbiguityVariantsAndStaleOrEstimatedNutrition() throws {
        let code = "4006381333931"
        let label = FoodLabelRead(barcode: code, preventAutomaticSharing: true)
        let basis = FoodBasis(carbs: 10, amount: 100, unit: .ml)
        let food = FoodPortion(barcode: code, packageAmount: 250,
                               parts: [.init(name: "Drik", basis: basis, quantity: 75)], packageSource: .panel)
        let saved = PenFavoriteMeal(name: "Drik", grams: 7.5, kind: .normal, food: food)
        func quick(_ reading: FoodLabelRead, _ entries: [PenFavoriteMeal]) -> ConfirmedPackageDraft? {
            ConfirmedPackageDraft(label: reading, meals: entries, imageBlock: nil, followUp: false)
        }
        XCTAssertEqual(quick(label, [saved])?.whole.grams, 25)
        XCTAssertEqual(quick(label, [saved])?.meal(for: .previous, checking: [saved])?.grams, 7.5)
        var renamed = try XCTUnwrap(quick(label, [saved])?.review)
        renamed.editPackageName("En anden variant")
        XCTAssertNil(renamed.original)
        XCTAssertNil(renamed.label.barcode)
        XCTAssertNil(renamed.lines.first?.declaration)
        XCTAssertNil(renamed.previousPackagePortion)
        XCTAssertNil(renamed.reviewedMeal())
        XCTAssertNil(quick(label, [saved, saved]))
        XCTAssertNil(quick(.init(), [saved]))
        XCTAssertNil(ConfirmedPackageDraft(label: label, meals: [saved], imageBlock: "Private", followUp: false))
        XCTAssertNil(ConfirmedPackageDraft(label: label, meals: [saved], imageBlock: nil, followUp: true))
        for change: (inout FoodLabelRead) -> Void in [
            { $0.sharingBlock = "Private" }, { $0.ambiguous = true }, { $0.packageAmount = 500 },
            { $0.basis = .init(carbs: 10, amount: 100, unit: .g) }, { $0.evidence = "Kulhydrat" },
            { $0.productConflict = true }, { $0.isDeclarationRetake = true },
            { $0.product = .init(name: "Anden drik", amount: 250, unit: .ml, carbsPer100: 10, sourceURL: nil) }
        ] {
            var read = label
            change(&read)
            XCTAssertNil(quick(read, [saved]))
        }
        for change: (inout PenFavoriteMeal) -> Void in [
            { $0.food?.packageAmount = nil }, { $0.food?.correctedGrams = 8 },
            { $0.food?.parts[0].aiNutrition = true }, { $0.grams = 9 },
            { $0.lastScan = food; $0.lastScan?.parts[0].basis.carbs = 12 },
            { $0.lastScan = food; $0.lastScan?.packageAmount = 300 }
        ] {
            var changed = saved
            change(&changed)
            XCTAssertNil(quick(label, [changed]))
        }
        let box = CGRect(x: 0.3, y: 0.4, width: 0.4, height: 0.1)
        for line in ["Nettoindhold 1 L", "250 g", "Drik Zero"] {
            let read = FoodLabelReader.analyze(fragments: [.init(text: line, box: box)],
                                               barcodes: [.init(text: code, box: box)])
            XCTAssertNil(quick(read, [saved]))
            XCTAssertTrue(FoodReview(label: read, meals: [saved]).unresolved)
        }
    }

    @MainActor func testPackagePortionsOnCompactScreenAtLargeText() async throws {
        let code = "4006381333931"
        let basis = FoodBasis(carbs: 10, amount: 100, unit: .ml)
        let food = FoodPortion(barcode: code, packageAmount: 250,
                               parts: [.init(name: "Juice", basis: basis, quantity: 250)], packageSource: .panel)
        let saved = PenFavoriteMeal(name: "Multifrugtjuice", grams: 25, kind: .normal, food: food)
        let fast = try XCTUnwrap(ConfirmedPackageDraft(label: .init(barcode: code), meals: [saved],
                                                      imageBlock: nil, followUp: false))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let previous = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 680)
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKey() }
        for size in [DynamicTypeSize.large, .accessibility2] {
            let content = KnownPackageChoices(match: fast, cancel: {}, edit: {}, choose: { _ in })
                .environment(\.dynamicTypeSize, size)
            let controller = UIHostingController(rootView: content)
            controller.overrideUserInterfaceStyle = .dark
            window.rootViewController = controller
            window.makeKeyAndVisible()
            try await Task.sleep(nanoseconds: 200_000_000)
            controller.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(bounds: controller.view.bounds).image { _ in
                XCTAssertTrue(controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true))
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Synthetic known package \(size)"
            attachment.lifetime = .keepAlways
            add(attachment)
            let label = FoodLabelRead().combining(try productReply("bottle"))
            let choice = try XCTUnwrap(FoodFrontChoice(front: label, meals: []))
            let front = FoodFrontChoices(choice: choice, cancel: {}, reject: {}, scanPanel: {}, edit: {}, choose: { _, _ in })
                .environment(\.dynamicTypeSize, size)
            let screen = UIHostingController(rootView: front)
            screen.overrideUserInterfaceStyle = .dark
            window.rootViewController = screen
            try await Task.sleep(nanoseconds: 200_000_000)
            screen.view.layoutIfNeeded()
            let shot = UIGraphicsImageRenderer(bounds: screen.view.bounds).image { _ in
                XCTAssertTrue(screen.view.drawHierarchy(in: screen.view.bounds, afterScreenUpdates: true))
            }
            let sample = XCTAttachment(image: shot)
            sample.name = "Synthetic front \(size)"
            sample.lifetime = .keepAlways
            add(sample)
            let brand = FoodPackageProduct(name: "Egekilde", amount: nil, unit: nil, carbsPer100: nil, sourceURL: nil)
            let review = FoodReview(label: FoodLabelRead().combining(brand), meals: [])
            let result = FoodZeroResult(review: review, close: {}, edit: {}, scanPanel: {}, newPhoto: {})
                .environment(\.dynamicTypeSize, size)
            let water = UIHostingController(rootView: result)
            water.overrideUserInterfaceStyle = .dark
            window.rootViewController = water
            try await Task.sleep(nanoseconds: 200_000_000)
            water.view.layoutIfNeeded()
            let rendered = UIGraphicsImageRenderer(bounds: water.view.bounds).image { _ in
                XCTAssertTrue(water.view.drawHierarchy(in: water.view.bounds, afterScreenUpdates: true))
            }
            let waterShot = XCTAttachment(image: rendered)
            waterShot.name = "Synthetic water \(size)"
            waterShot.lifetime = .keepAlways
            add(waterShot)

            var answer = mealAnswer()
            XCTAssertTrue(answer.correctFood("Jeg drikker kun halvdelen af juicen."))
            let single = AutomaticMealPhoto.draft(label: .init(), meals: [], entries: [
                .init(id: UUID(), food: FoodPlateItem(name: "Appelsin", imagePortion: .init(grams: 135, count: 1)), product: nil)
            ], depth: nil)
            for (label, draft) in [("mixed", answer), ("single", single)] {
                let meal = FoodReviewView(review: draft, dishes: [],
                    logFoodOnly: { _, _ in XCTFail("Opening a draft cannot log it"); return false },
                    cancel: {}, retake: { _ in XCTFail("A correction does not require another photo") },
                    select: { _, _ in XCTFail("Opening a draft cannot transfer it") })
                    .environment(\.dynamicTypeSize, size)
                let hosted = UIHostingController(rootView: meal)
                hosted.overrideUserInterfaceStyle = .dark
                window.rootViewController = hosted
                try await Task.sleep(nanoseconds: 300_000_000)
                hosted.view.layoutIfNeeded()
                let mealImage = UIGraphicsImageRenderer(bounds: hosted.view.bounds).image { _ in
                    XCTAssertTrue(hosted.view.drawHierarchy(in: hosted.view.bounds, afterScreenUpdates: true))
                }
                let attachment = XCTAttachment(image: mealImage)
                attachment.name = "Synthetic \(label) \(size)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    @MainActor
    func testStoreStartupRetainsUnlockDuringOpenButNeverStartsTwoStacks() {
        var startup = RootApplicationCoordinator.StoreStartup()
        XCTAssertTrue(startup.begin())
        XCTAssertFalse(startup.begin(), "Unlock arrived during the first open")
        XCTAssertFalse(startup.begin(), "Foreground must not start a parallel load")
        XCTAssertTrue(startup.finish(succeeded: false))
        XCTAssertTrue(startup.begin())
        XCTAssertFalse(startup.finish(succeeded: false), "A failed retry must not busy-loop")
        XCTAssertTrue(startup.begin(), "A manual retry or later unlock is still possible")
        XCTAssertFalse(startup.begin())
        XCTAssertFalse(startup.finish(succeeded: true))
        XCTAssertFalse(startup.begin(), "An already open stack cannot be replaced")
    }

    func testUnavailableStoreIsNotReplacedByAnEmptyDatabase() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sentinel = Data("existing file".utf8)
        try sentinel.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertThrowsError(try CoreDataManager(testModelName: ConstantsCoreData.modelName,
                                                persistentStoreURL: url.appendingPathComponent("blocked.sqlite")))
        XCTAssertEqual(try Data(contentsOf: url), sentinel)
    }

    /// The app's sync manager can consume the flag during the setter. Observe the
    /// request itself, including the old value on an immediate reset, and its timestamp.
    @MainActor
    private func assertHomeRequestsSync(file: StaticString = #filePath, line: UInt = #line, _ refresh: () -> Void) {
        let defaults = UserDefaults.standard
        XCTAssertFalse(defaults.nightscoutSyncRequired, file: file, line: line)
        XCTAssertNil(defaults.timeStampLatestNightscoutSyncRequest, file: file, line: line)
        let requested = CurrentValueSubject<Bool, Never>(false)
        let observation = defaults.observe(\.nightscoutSyncRequired, options: [.old, .new]) { _, change in
            if change.newValue == true || change.oldValue == true { requested.send(true) }
        }
        refresh()
        observation.invalidate()
        XCTAssertTrue(requested.value, "The Home refresh must request a treatment sync", file: file, line: line)
        XCTAssertNotNil(defaults.timeStampLatestNightscoutSyncRequest, file: file, line: line)
    }

    @MainActor
    func testHomeBecomingVisibleKeepsControlsCurrentWithoutTwoExtraFullRefreshes() {
        withHomeRefreshDefaults {
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let sensorStart = Date(timeIntervalSince1970: 1_800_000_000)
            let sensor = Sensor(startDate: sensorStart,
                nsManagedObjectContext: core.mainManagedObjectContext)
            let model = RootHomeStateModel()
            let coordinator = RootApplicationCoordinator(homeStateModelForTesting: model,
                activeSensorForTesting: sensor)
            model.refresh(activeSensor: nil, isScreenLocked: false, usesScreenLockNightLayout: false)
            var publications: [RootHomeState] = []
            var publishedStartDates: [Date?] = []
            let observation = model.$state.dropFirst().sink { state in
                publications.append(state)
                publishedStartDates.append(UserDefaults.standard.activeSensorStartDate)
            }
            defer { observation.cancel() }

            UserDefaults.standard.enableSmoothing = true
            assertHomeRequestsSync { coordinator.homeDidBecomeVisible() }

            XCTAssertEqual(publications.count, 4,
                "Keep the chart reset and three existing full updates, without two redundant control updates")
            XCTAssertEqual(publications.map(\.chartResetToNowRevision), [1, 1, 1, 1])
            XCTAssertEqual(publications.map { $0.controls.postProcessingSystemImage },
                ["dial.low", "dial.low.fill", "dial.low.fill", "dial.low.fill"])
            XCTAssertEqual(publications.map { $0.controls.snoozeSystemImage },
                Array(repeating: "speaker.wave.2", count: 4))
            XCTAssertEqual(publishedStartDates, [nil, nil, sensorStart, sensorStart],
                "The existing data-source update still publishes after updating sensor metadata")
            XCTAssertTrue(model.state.controls.postProcessingEnabled)
            XCTAssertFalse(coordinator.hasFollowerConnectionTimerForTesting)

            publications.removeAll()
            UserDefaults.standard.enableSmoothing = false
            UserDefaults.standard.enableAdjustment = true
            coordinator.homeDidBecomeVisible()
            XCTAssertEqual(publications.count, 4, "A later Home entry still refreshes immediately")
            XCTAssertEqual(publications.map(\.chartResetToNowRevision), [2, 2, 2, 2])
            XCTAssertEqual(model.state.controls.postProcessingSystemImage, "dial.medium")
            XCTAssertEqual(model.state.chartRevision, 0)
        }
    }

    @MainActor
    func testImmediateForegroundRefreshPublishesOnceAndMaintainsFollowerState() {
        withHomeRefreshDefaults {
            let model = RootHomeStateModel()
            let coordinator = RootApplicationCoordinator(homeStateModelForTesting: model)
            model.refresh(activeSensor: nil, isScreenLocked: false, usesScreenLockNightLayout: false)
            var publications: [RootHomeState] = []
            let observation = model.$state.dropFirst().sink { publications.append($0) }
            defer { observation.cancel() }
            defer {
                UserDefaults.standard.isMaster = true
                coordinator.refreshHomeOnForegroundForTesting()
            }

            UserDefaults.standard.enableSmoothing = true
            UserDefaults.standard.isMaster = false
            assertHomeRequestsSync { coordinator.refreshHomeOnForegroundForTesting() }

            XCTAssertEqual(publications.count, 2, "One chart reset and one complete Home refresh")
            XCTAssertEqual(publications.map(\.chartResetToNowRevision), [1, 1])
            XCTAssertEqual(publications.map { $0.controls.postProcessingSystemImage },
                ["dial.low", "dial.low.fill"])
            XCTAssertEqual(model.state.controls.snoozeSystemImage, "speaker.wave.2")
            XCTAssertFalse(model.state.controls.sensorButtonEnabled)
            XCTAssertTrue(coordinator.hasFollowerConnectionTimerForTesting)

            publications.removeAll()
            UserDefaults.standard.enableSmoothing = false
            UserDefaults.standard.enableAdjustment = true
            UserDefaults.standard.isMaster = true
            coordinator.refreshHomeOnForegroundForTesting()

            XCTAssertEqual(publications.count, 2, "A later foreground event must not be suppressed")
            XCTAssertEqual(publications.map(\.chartResetToNowRevision), [2, 2])
            XCTAssertEqual(model.state.controls.postProcessingSystemImage, "dial.medium")
            XCTAssertTrue(model.state.controls.sensorButtonEnabled)
            XCTAssertFalse(coordinator.hasFollowerConnectionTimerForTesting)
        }
    }

    @MainActor
    func testCompletedForegroundRefreshPublishesAfterMetadataWithoutRepeatedFullRefreshes() {
        withHomeRefreshDefaults {
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let sensorStart = Date(timeIntervalSince1970: 1_800_000_000)
            let sensor = Sensor(startDate: sensorStart,
                nsManagedObjectContext: core.mainManagedObjectContext)
            let model = RootHomeStateModel()
            let coordinator = RootApplicationCoordinator(homeStateModelForTesting: model,
                activeSensorForTesting: sensor)
            var publications: [RootHomeState] = []
            var publishedStartDates: [Date?] = []
            let observation = model.$state.dropFirst().sink {
                publications.append($0)
                publishedStartDates.append(UserDefaults.standard.activeSensorStartDate)
            }
            defer { observation.cancel() }

            UserDefaults.standard.enableSmoothing = true
            assertHomeRequestsSync { coordinator.completeForegroundHomeRefreshForTesting() }
            XCTAssertEqual(publications.count, 1, "Hidden statistics need only the complete Home update")
            XCTAssertEqual(publishedStartDates, [sensorStart])
            XCTAssertTrue(model.state.controls.postProcessingEnabled)
            XCTAssertFalse(model.state.visibility.showsStatistics)
            XCTAssertEqual(model.state.chartResetToNowRevision, 0)

            publications.removeAll()
            publishedStartDates.removeAll()
            sensor.startDate = sensorStart.addingTimeInterval(60)
            UserDefaults.standard.enableSmoothing = false
            coordinator.completeForegroundHomeRefreshForTesting()
            XCTAssertEqual(publications.count, 1)
            XCTAssertEqual(publishedStartDates, [sensor.startDate])
            XCTAssertFalse(model.state.controls.postProcessingEnabled)
        }
    }

    @MainActor
    func testForegroundStatisticsLoadingDoesNotRepeatCompleteHomeRefresh() {
        withHomeRefreshDefaults {
            UserDefaults.standard.showStatistics = true
            let model = RootHomeStateModel()
            let coordinator = RootApplicationCoordinator(homeStateModelForTesting: model)
            model.refresh(activeSensor: nil, isScreenLocked: false, usesScreenLockNightLayout: false)
            let statistics = StatisticsManager.Statistics(lowStatisticValue: 0, highStatisticValue: 0,
                inRangeStatisticValue: 100, averageStatisticValue: 100, gmiPercentage: 5,
                cVStatisticValue: 0, lowLimitForTIR: 70, highLimitForTIR: 180, numberOfDaysUsed: 1)
            // Existing values show a spinner while their replacement is calculated.
            model.updateStatistics(statistics)
            var publications: [RootHomeState] = []
            let observation = model.$state.dropFirst().sink { publications.append($0) }
            defer { observation.cancel() }

            // The first immediate refresh also initializes the statistics context.
            UserDefaults.standard.enableSmoothing = true
            coordinator.refreshHomeOnForegroundForTesting()
            XCTAssertEqual(publications.count, 3, "Chart reset, statistics loading and one complete Home")
            XCTAssertEqual(publications.filter { $0.controls.postProcessingEnabled }.count, 1)
            XCTAssertTrue(model.state.statistics.showsActivityIndicator)
            XCTAssertTrue(model.state.visibility.showsStatistics)

            // Simulate the immediate request completing before the later refresh.
            model.updateStatistics(statistics)
            publications.removeAll()
            UserDefaults.standard.enableSmoothing = false
            coordinator.completeForegroundHomeRefreshForTesting()
            XCTAssertTrue(publications.first?.statistics.showsActivityIndicator == true)
            XCTAssertEqual(publications.filter { !$0.controls.postProcessingEnabled }.count, 1,
                "Loading/emoji updates must not repeat the complete controls refresh")
            XCTAssertFalse(model.state.controls.postProcessingEnabled)
            XCTAssertTrue(model.state.statistics.showsActivityIndicator)
            XCTAssertTrue(model.state.visibility.showsStatistics)
            XCTAssertEqual(model.state.chartResetToNowRevision, 1)
        }
    }

    @MainActor
    func testStandaloneSnoozeStatusCallbackStillPublishesImmediately() {
        withHomeRefreshDefaults {
            let model = RootHomeStateModel()
            let coordinator = RootApplicationCoordinator(homeStateModelForTesting: model)
            var publications: [RootHomeState] = []
            let observation = model.$state.dropFirst().sink { publications.append($0) }
            defer { observation.cancel() }

            coordinator.observeValue(forKeyPath: UserDefaults.Key.updateSnoozeStatus.rawValue,
                of: UserDefaults.standard, change: [.newKey: true], context: nil)

            XCTAssertEqual(publications.count, 1,
                "An independent snooze callback must keep its own Home publication")
            XCTAssertEqual(model.state.controls.snoozeSystemImage, "speaker.wave.2")
            XCTAssertEqual(model.state.chartResetToNowRevision, 0)
        }
    }

    @MainActor
    func testPostProcessingEventRefreshesHomeOnceAndPreservesEveryChartReset() {
        withHomeRefreshDefaults {
            let model = RootHomeStateModel()
            let coordinator = RootApplicationCoordinator(homeStateModelForTesting: model)
            model.refresh(activeSensor: nil, isScreenLocked: false, usesScreenLockNightLayout: false)
            var publications: [RootHomeState] = []
            let observation = model.$state.dropFirst().sink { publications.append($0) }
            defer { observation.cancel() }

            UserDefaults.standard.enableSmoothing = true
            assertHomeRequestsSync { coordinator.handleBgPostProcessingDidUpdateForTesting() }
            XCTAssertEqual(publications.count, 2,
                "The existing chart reset and one full Home refresh must each publish")
            XCTAssertEqual(publications.map(\.chartResetToNowRevision), [1, 1])
            XCTAssertEqual(publications.map { $0.controls.postProcessingSystemImage },
                ["dial.low", "dial.low.fill"])
            XCTAssertTrue(model.state.controls.postProcessingEnabled)

            publications.removeAll()
            UserDefaults.standard.enableSmoothing = false
            UserDefaults.standard.enableAdjustment = true
            coordinator.handleBgPostProcessingDidUpdateForTesting()
            XCTAssertEqual(publications.count, 2,
                "A separate post-processing event must still refresh immediately")
            XCTAssertEqual(publications.map(\.chartResetToNowRevision), [2, 2])
            XCTAssertEqual(model.state.controls.postProcessingSystemImage, "dial.medium")
            XCTAssertTrue(model.state.controls.postProcessingEnabled)
            XCTAssertEqual(model.state.chartRevision, 0)
        }
    }

    @MainActor
    func testPostProcessingPublishesWidgetsOnceWhenLocalTherapyPublicationIsDue() {
        withHomeRefreshDefaults {
            let now = Date()
            func metric(_ value: Double) -> TherapyMetricState {
                TherapyMetricState(amount: value, source: .local, referenceDate: now,
                    expiresAt: now.addingTimeInterval(17 * 60),
                    visibilityDeadline: now.addingTimeInterval(4 * 3600), reason: nil)
            }
            var snapshot = TherapyMetricsSnapshot(iob: metric(2), cob: metric(20))
            var publications: [(Bool, TherapyMetricsSnapshot)] = []
            let model = RootHomeStateModel()
            let coordinator = RootApplicationCoordinator(homeStateModelForTesting: model,
                therapySnapshotForTesting: { snapshot },
                widgetPublicationForTesting: { publications.append(($0, $1)) })

            coordinator.handleBgPostProcessingDidUpdateForTesting()
            XCTAssertEqual(publications.count, 1,
                "Due therapy and post-processing must share one widget publication")
            XCTAssertEqual(publications.first?.0, false)
            XCTAssertEqual(publications.first?.1, snapshot)
            XCTAssertEqual(model.state.chartResetToNowRevision, 1)

            // The ordinary therapy throttle must not suppress the glucose event's publication.
            publications.removeAll()
            snapshot.iob.amount = 1.75
            snapshot.cob.amount = 18
            coordinator.handleBgPostProcessingDidUpdateForTesting()
            XCTAssertEqual(publications.count, 1)
            XCTAssertEqual(publications.first?.1, snapshot)
            XCTAssertEqual(model.state.chartResetToNowRevision, 2)

            // Availability changes remain immediate, with unknown distinct from known zero.
            publications.removeAll()
            snapshot.iob.amount = nil
            snapshot.iob.reason = .readFailed
            snapshot.cob.amount = 0
            coordinator.handleBgPostProcessingDidUpdateForTesting()
            XCTAssertEqual(publications.count, 1)
            XCTAssertEqual(publications.first?.1, snapshot)
            XCTAssertNil(publications.first?.1.iob.amount)
            XCTAssertEqual(publications.first?.1.cob.amount, 0)
        }
    }

    @MainActor
    func testPostProcessingStillPublishesWidgetsWithoutLocalTherapy() {
        withHomeRefreshDefaults {
            let snapshot = TherapyMetricsSnapshot.external(nil)
            var publications: [TherapyMetricsSnapshot] = []
            let coordinator = RootApplicationCoordinator(homeStateModelForTesting: RootHomeStateModel(),
                therapySnapshotForTesting: { snapshot },
                widgetPublicationForTesting: { _, snapshot in publications.append(snapshot) })
            coordinator.handleBgPostProcessingDidUpdateForTesting()
            coordinator.handleBgPostProcessingDidUpdateForTesting()
            XCTAssertEqual(publications, [snapshot, snapshot],
                "Each separate glucose event must publish even without locally owned IOB/COB")
        }
    }

    @MainActor
    func testReadingAndDueLocalTherapyShareOneWidgetPublicationAndSnapshot() {
        withHomeRefreshDefaults {
            let now = Date()
            let metric = TherapyMetricState(amount: 2, source: .local, referenceDate: now,
                expiresAt: now.addingTimeInterval(1020), visibilityDeadline: now.addingTimeInterval(7200))
            var snapshot = TherapyMetricsSnapshot(iob: metric, cob: metric)
            var resolutions = 0
            var publications: [TherapyMetricsSnapshot] = []
            let coordinator = RootApplicationCoordinator(homeStateModelForTesting: RootHomeStateModel(),
                therapySnapshotForTesting: { resolutions += 1; return snapshot },
                widgetPublicationForTesting: { _, snapshot in publications.append(snapshot) })
            coordinator.refreshAfterReadingForTesting()
            XCTAssertEqual(publications, [snapshot])
            XCTAssertEqual(resolutions, 1)
            snapshot.cob.amount = 12
            coordinator.refreshAfterReadingForTesting()
            XCTAssertEqual(publications.count, 2)
            XCTAssertEqual(publications.last, snapshot)
            XCTAssertEqual(resolutions, 2)
        }
    }

    @MainActor
    func testStandaloneHomeRefreshStillPublishesDueTherapyToWidgets() {
        withHomeRefreshDefaults {
            let now = Date()
            let zero = TherapyMetricState(amount: 0, source: .local, referenceDate: now,
                expiresAt: now.addingTimeInterval(17 * 60),
                visibilityDeadline: now.addingTimeInterval(4 * 3600), reason: nil)
            let snapshot = TherapyMetricsSnapshot(iob: zero, cob: zero)
            var publications: [TherapyMetricsSnapshot] = []
            let coordinator = RootApplicationCoordinator(homeStateModelForTesting: RootHomeStateModel(),
                therapySnapshotForTesting: { snapshot },
                widgetPublicationForTesting: { _, snapshot in publications.append(snapshot) })
            coordinator.refreshHomeOnForegroundForTesting()
            XCTAssertEqual(publications, [snapshot],
                "Only the post-processing event defers its nested widget update")
        }
    }

    @MainActor
    func testStandalonePostProcessingSettingChangeStillRefreshesHomeImmediately() {
        withHomeRefreshDefaults {
            let model = RootHomeStateModel()
            let coordinator = RootApplicationCoordinator(homeStateModelForTesting: model)
            model.refresh(activeSensor: nil, isScreenLocked: false, usesScreenLockNightLayout: false)
            var publications: [RootHomeState] = []
            let observation = model.$state.dropFirst().sink { publications.append($0) }
            defer { observation.cancel() }

            for key in [UserDefaults.Key.enableAdjustment, .enableSmoothing] {
                UserDefaults.standard.set(true, forKey: key.rawValue)
                coordinator.observeValue(forKeyPath: key.rawValue, of: UserDefaults.standard,
                    change: [.newKey: true], context: nil)
            }
            XCTAssertEqual(publications.count, 2, "Each independent setting callback needs its own refresh")
            XCTAssertEqual(publications.map { $0.controls.postProcessingSystemImage },
                ["dial.medium", "dial.medium.fill"])
            XCTAssertTrue(model.state.controls.postProcessingEnabled)
            XCTAssertEqual(model.state.chartResetToNowRevision, 0)
        }
    }

    @MainActor
    func testDataSourceEventPublishesOnceAfterMetadataAndMaintainsFollowerTimer() {
        withHomeRefreshDefaults {
            let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let sensorStart = Date(timeIntervalSince1970: 1_800_000_000)
            let sensor = Sensor(startDate: sensorStart,
                nsManagedObjectContext: core.mainManagedObjectContext)
            let model = RootHomeStateModel()
            let coordinator = RootApplicationCoordinator(homeStateModelForTesting: model,
                activeSensorForTesting: sensor)
            var publications: [RootHomeState] = []
            var publishedStartDates: [Date?] = []
            let observation = model.$state.dropFirst().sink { state in
                publications.append(state)
                publishedStartDates.append(UserDefaults.standard.activeSensorStartDate)
            }
            defer { observation.cancel() }
            // Always release the follower timer's ownership of the synthetic coordinator.
            defer {
                UserDefaults.standard.isMaster = true
                coordinator.updateDataSourceInfoForTesting()
            }

            UserDefaults.standard.isMaster = false
            XCTAssertFalse(coordinator.hasFollowerConnectionTimerForTesting)
            coordinator.updateDataSourceInfoForTesting()
            XCTAssertEqual(publications.count, 1,
                "The nested connection update already publishes the complete Home state")
            XCTAssertEqual(publishedStartDates, [sensorStart], "Metadata must be updated before publication")
            XCTAssertFalse(model.state.controls.sensorButtonEnabled)
            XCTAssertTrue(coordinator.hasFollowerConnectionTimerForTesting)

            publications.removeAll()
            publishedStartDates.removeAll()
            UserDefaults.standard.isMaster = true
            coordinator.updateDataSourceInfoForTesting()
            XCTAssertEqual(publications.count, 1)
            XCTAssertEqual(publishedStartDates, [sensorStart])
            XCTAssertTrue(model.state.controls.sensorButtonEnabled)
            XCTAssertFalse(coordinator.hasFollowerConnectionTimerForTesting)
            XCTAssertEqual(model.state.chartResetToNowRevision, 0)
        }
    }

    @MainActor
    func testNewReadingStatisticsSkipsFullHomeRefreshWhenStatisticsAreHidden() {
        withHomeRefreshDefaults {
            let model = RootHomeStateModel()
            let coordinator = RootApplicationCoordinator(homeStateModelForTesting: model)
            model.refresh(activeSensor: nil, isScreenLocked: false, usesScreenLockNightLayout: false)
            var publications: [RootHomeState] = []
            let observation = model.$state.dropFirst().sink { publications.append($0) }
            defer { observation.cancel() }

            UserDefaults.standard.enableSmoothing = true
            coordinator.updateStatisticsForTesting(refreshHomeState: false)
            coordinator.updateStatisticsForTesting(refreshHomeState: false)

            XCTAssertTrue(publications.isEmpty,
                "Hidden statistics must not repeat the full Home refresh already owned by the new-reading caller")
            XCTAssertFalse(model.state.controls.postProcessingEnabled)

            coordinator.updateDataSourceInfoForTesting()
            XCTAssertEqual(publications.count, 1,
                "The following data-source update must still publish current Home state")
            XCTAssertTrue(model.state.controls.postProcessingEnabled)
            XCTAssertFalse(model.state.visibility.showsStatistics)
        }
    }

    @MainActor
    func testNewReadingStatisticsStillPublishesLoadingWithoutFullHomeRefresh() {
        withHomeRefreshDefaults {
            UserDefaults.standard.showStatistics = true
            let model = RootHomeStateModel()
            let coordinator = RootApplicationCoordinator(homeStateModelForTesting: model)
            model.refresh(activeSensor: nil, isScreenLocked: false, usesScreenLockNightLayout: false)
            model.updateStatistics(StatisticsManager.Statistics(lowStatisticValue: 0, highStatisticValue: 0,
                inRangeStatisticValue: 100, averageStatisticValue: 100, gmiPercentage: 5,
                cVStatisticValue: 0, lowLimitForTIR: 70, highLimitForTIR: 180, numberOfDaysUsed: 1))
            XCTAssertNotEqual(model.state.statistics.average.value, "-")
            var publications: [RootHomeState] = []
            let observation = model.$state.dropFirst().sink { publications.append($0) }
            defer { observation.cancel() }

            UserDefaults.standard.enableSmoothing = true
            coordinator.updateStatisticsForTesting(refreshHomeState: false)

            XCTAssertEqual(publications.count, 1,
                "Statistics loading must publish directly without another complete Home refresh")
            XCTAssertTrue(model.state.statistics.showsActivityIndicator)
            XCTAssertEqual(model.state.statistics.average.value, "-")
            XCTAssertEqual(model.state.statistics.inRange.value, "-")
            XCTAssertTrue(model.state.visibility.showsStatistics)
            XCTAssertFalse(model.state.controls.postProcessingEnabled,
                "The statistics-only publication must not rebuild unrelated Home controls")
        }
    }

    @MainActor
    func testIndependentStatisticsRefreshStillUpdatesVisibilityAndControls() {
        withHomeRefreshDefaults {
            let model = RootHomeStateModel()
            let coordinator = RootApplicationCoordinator(homeStateModelForTesting: model)
            model.refresh(activeSensor: nil, isScreenLocked: false, usesScreenLockNightLayout: false)
            var publications: [RootHomeState] = []
            let observation = model.$state.dropFirst().sink { publications.append($0) }
            defer { observation.cancel() }

            UserDefaults.standard.showStatistics = true
            UserDefaults.standard.enableSmoothing = true
            coordinator.updateStatisticsForTesting()

            XCTAssertEqual(publications.count, 2,
                "An independent statistics refresh keeps both loading and the full Home publication")
            XCTAssertEqual(publications.map { $0.visibility.showsStatistics }, [false, true])
            XCTAssertTrue(model.state.controls.postProcessingEnabled)

            publications.removeAll()
            UserDefaults.standard.showStatistics = false
            UserDefaults.standard.enableSmoothing = false
            coordinator.updateStatisticsForTesting()

            XCTAssertEqual(publications.count, 1,
                "Hiding statistics must refresh Home even when no statistics calculation is started")
            XCTAssertFalse(model.state.visibility.showsStatistics)
            XCTAssertFalse(model.state.controls.postProcessingEnabled)
        }
    }

    @MainActor
    private func withHomeRefreshDefaults(_ body: () -> Void) {
        let defaults = UserDefaults.standard
        let keys = [UserDefaults.Key.nightscoutEnabled, .isMaster, .therapyDataSourceType,
                    .showStatistics, .enableAdjustment, .enableSmoothing,
                    .nightscoutSyncRequired, .timeStampLatestNightscoutSyncRequest,
                    .activeSensorStartDate, .followerBackgroundKeepAliveType]
        let saved = keys.map { ($0.rawValue, defaults.object(forKey: $0.rawValue)) }
        defer {
            let nightscoutKey = UserDefaults.Key.nightscoutEnabled.rawValue
            for (key, value) in saved.filter({ $0.0 != nightscoutKey })
                + saved.filter({ $0.0 == nightscoutKey }) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        defaults.nightscoutEnabled = false
        defaults.isMaster = true
        defaults.therapyDataSourceType = .none
        defaults.showStatistics = false
        defaults.enableAdjustment = false
        defaults.enableSmoothing = false
        defaults.nightscoutSyncRequired = false
        defaults.timeStampLatestNightscoutSyncRequest = nil
        defaults.activeSensorStartDate = nil
        defaults.followerBackgroundKeepAliveType = .disabled
        body()
    }

    @MainActor
    func testForecastBadgeKeepsAccessibleEntryCompactAndRetainsTouchHeight() {
        let info = forecastVisualInformation()
        let regular = UIHostingController(rootView: RootHomeForecastBadge(
            information: info, showInformation: {}).frame(maxWidth: 265)
            .environment(\.dynamicTypeSize, .large))
        let accessible = UIHostingController(rootView: RootHomeForecastBadge(
            information: info, showInformation: {}).frame(maxWidth: 265)
            .environment(\.dynamicTypeSize, .accessibility3))
        let regularSize = regular.sizeThatFits(in: CGSize(width: 265, height: 600))
        let accessibleSize = accessible.sizeThatFits(in: CGSize(width: 265, height: 600))
        XCTAssertGreaterThanOrEqual(regularSize.height, 44)
        XCTAssertLessThanOrEqual(regularSize.width, 265)
        XCTAssertLessThanOrEqual(accessibleSize.width, 265)
        XCTAssertGreaterThan(accessibleSize.height, regularSize.height,
            "The accessible heading must remain readable without shrinking")
        XCTAssertLessThanOrEqual(accessibleSize.height, 120,
            "The accessible entry must leave the graph visible; values remain in its detail sheet")
    }

    func testMainChartLabelsThinOutForLargeTextWithoutChangingTheTimeWindow() {
        let span: TimeInterval = 5 * 3600
        XCTAssertEqual(GlucoseChartView.hourSpacing(base: 1, duration: span, width: 320, labelWidth: 26), 1)
        XCTAssertEqual(GlucoseChartView.hourSpacing(base: 1, duration: span, width: 320, labelWidth: 68), 2)
        XCTAssertEqual(GlucoseChartView.hourSpacing(base: 4, duration: span, width: 850, labelWidth: 26), 4)
    }

    @MainActor
    func testStatisticsSummaryFitsNarrowHomeWithoutChangingPeriodOrExpandingOnRender() {
        var selections: [Int] = []
        var expanded = false
        for size in [DynamicTypeSize.large, .accessibility3] {
            var state = RootHomeStatisticsState()
            state.inRange = RootHomeMetricState(title: "I målområdet", value: "100%")
            let view = RootHomeStatisticsSummary(state: state, statisticsDays: 90,
                statisticsDaysChanged: { selections.append($0) }, expand: { expanded = true })
                .environment(\.dynamicTypeSize, size)
            let measured = UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 296, height: 600))
            XCTAssertLessThanOrEqual(measured.width, 296)
            XCTAssertGreaterThanOrEqual(measured.height, size.isAccessibilitySize ? 88 : 44)
        }
        XCTAssertFalse(expanded)
        XCTAssertTrue(selections.isEmpty)
    }

    /// Synthetic presentation fixtures only; no user measurements or model are loaded.
    @MainActor
    func testRenderCompactForecastAtNormalAndAccessibleTextSizes() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let start = now.addingTimeInterval(-3 * 3600)
        for (width, textSize, isMgDl) in [(320.0, DynamicTypeSize.large, false),
                                        (320.0, .accessibility3, false),
                                        (320.0, .accessibility5, false),
                                        (430.0, .large, true)] {
            var state = GlucoseChartState.empty(startDate: start, endDate: now)
            state.bgReadingDates = (0...180).map { start.addingTimeInterval(Double($0) * 60) }
            state.bgReadingValues = (0...180).map { 118 + 10 * sin(Double($0) / 30) }
            state.treatmentPoints.carbs = [.init(date: now.addingTimeInterval(-3600),
                yValue: 145, treatmentValue: 30, label: "30", notes: nil, idPrefix: "synthetic-carbs")]
            state.treatmentPoints.boluses = [.init(date: now.addingTimeInterval(-3300),
                yValue: 90, treatmentValue: 2.5, label: "2,5", notes: nil, idPrefix: "synthetic-bolus")]
            let points = (0...24).map { index in
                GlucoseChartForecastPoint(date: now.addingTimeInterval(Double(index) * 300),
                    glucoseMgdl: 115 + Double(index) * 0.7)
            }
            let band = points.enumerated().map { index, point in
                GlucoseChartForecastBandPoint(date: point.date,
                    lowerMgdl: point.glucoseMgdl - Double(index) * 2,
                    upperMgdl: point.glucoseMgdl + Double(index) * 2)
            }
            let chart = GlucoseChartView(glucoseChartType: .widgetSystemLarge,
                bgReadingValues: nil, bgReadingDates: nil, isMgDl: isMgDl,
                urgentLowLimitInMgDl: 55, lowLimitInMgDl: 70, highLimitInMgDl: 180,
                urgentHighLimitInMgDl: 230, liveActivityType: nil,
                hoursToShowScalingHours: 3, glucoseCircleDiameterScalingHours: 3,
                showsTreatments: true, overrideChartHeight: 360, overrideChartWidth: width,
                highContrast: nil, chartState: state)
                .mainChartYAxisContext(resetRevision: 0, renderBasalDownwards: true, isLiveViewport: true)
                .forecastPlot(points, bandPoints: band, isML: true, from: now, horizonMinutes: 120)
            let information = forecastVisualInformation(isMgDl: isMgDl)
            let content = VStack(spacing: 4) {
                chart.frame(height: 360)
                RootHomeForecastBadge(information: information, showInformation: {})
            }
            .frame(width: width).background(Color.black)
            .environment(\.colorScheme, .dark).environment(\.dynamicTypeSize, textSize)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
            attachment.name = "Synthetic Home forecast \(Int(width))pt \(textSize) \(isMgDl ? "mgdl" : "mmol")"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        // NavigationStack contains UIKit views that ImageRenderer cannot capture.
        // Mount the real information view in an active simulator scene instead.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let previousWindow = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 680)
        let appeared = expectation(description: "Forecast information appears in simulator")
        let information = RootHomeForecastInformationView(information: forecastVisualInformation())
            .environment(\.colorScheme, .dark)
            .onAppear { appeared.fulfill() }
        let controller = UIHostingController(rootView: information)
        controller.overrideUserInterfaceStyle = .dark
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }
        await fulfillment(of: [appeared], timeout: 2)
        try await Task.sleep(nanoseconds: 150_000_000)
        controller.view.layoutIfNeeded()
        let image = UIGraphicsImageRenderer(bounds: controller.view.bounds).image { _ in
            XCTAssertTrue(controller.view.drawHierarchy(in: controller.view.bounds,
                afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Synthetic forecast information"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testForecastQuestionsOnlyUseAvailableFreshLocalValues() {
        let now = Date()
        var information = forecastVisualInformation()
        XCTAssertNil(information.answer(minutes: 30, now: now))
        information.referenceDate = now
        XCTAssertEqual(information.answer(minutes: 30, now: now), "+30 min · 6,9 mmol/L")
        XCTAssertEqual(information.answer(minutes: 120, now: now), "+120 min · 7,7 mmol/L")
        XCTAssertNil(information.answer(minutes: 90, now: now))
        XCTAssertNil(information.answer(minutes: 60, now: now.addingTimeInterval(-1)))
        XCTAssertNil(information.answer(minutes: 60, now: now.addingTimeInterval(GlucoseForecastEngine.maximumGlucoseAge + 1)))
        let updating = RootHomeForecastInformation(kind: "", unit: "mg/dL", reference: "", source: "",
            values: ["+60 125"], status: "Opdaterer", isML: false, hasPlannedMeal: false, isLongHorizon: false, referenceDate: now)
        XCTAssertNil(updating.answer(minutes: 60, now: now))
    }

    private func forecastVisualInformation(isMgDl: Bool = false) -> RootHomeForecastInformation {
        RootHomeForecastInformation(kind: "ML-estimat", unit: isMgDl ? "mg/dL" : "mmol/L",
            reference: "Fra måling kl. 14.00", source: "Manuelt angivet ISF og kulhydratfaktor",
            values: isMgDl ? ["+30 125", "+60 129", "+120 138"] : ["+30 6,9", "+60 7,2", "+120 7,7"],
            status: nil, isML: true, hasPlannedMeal: false, isLongHorizon: true)
    }

    @MainActor
    func testClockPublishesOnlyWhenItsDisplayedMinuteChanges() throws {
        let model = RootHomeStateModel()
        let minute = try XCTUnwrap(Calendar.current.dateInterval(of: .minute,
            for: Date(timeIntervalSince1970: 1_800_000_000))?.start)
        var publications: [String] = []
        let observation = model.$state.dropFirst().sink { state in
            XCTAssertTrue(Thread.isMainThread)
            publications.append(state.controls.clockText)
        }
        defer { observation.cancel() }

        model.updateClock(now: minute)
        for second in 1..<60 {
            model.updateClock(now: minute.addingTimeInterval(Double(second)))
        }
        XCTAssertEqual(publications, [minute.formatted(date: .omitted, time: .shortened)],
            "Second ticks within the displayed minute must not republish all Home state")

        let nextMinute = minute.addingTimeInterval(60)
        model.updateClock(now: nextMinute)
        model.updateClock(now: nextMinute.addingTimeInterval(1))
        XCTAssertEqual(publications, [minute, nextMinute].map {
            $0.formatted(date: .omitted, time: .shortened)
        })
        XCTAssertEqual(model.state.controls.clockText, publications.last)
    }

    @MainActor func testClockSchedulesOnlyMinuteBoundariesIncludingAfterMidMinuteActivation() throws {
        let minute = try XCTUnwrap(Calendar.current.dateInterval(of: .minute, for: .now)?.start)
        var date = minute.addingTimeInterval(23.75)
        XCTAssertEqual(RootHomeChartRefresh.nextClockTick(after: date), minute.addingTimeInterval(60))
        var updates = [String]()
        while date < minute.addingTimeInterval(1800), updates.count < 31 {
            updates.append(date.formatted(date: .omitted, time: .shortened))
            date = RootHomeChartRefresh.nextClockTick(after: date)
        }
        XCTAssertEqual(updates, (0..<30).map {
            minute.addingTimeInterval(Double($0) * 60).formatted(date: .omitted, time: .shortened)
        })
    }

    @MainActor
    func testBackgroundClockCallsCompareOnMainWithoutDuplicatePublications() async throws {
        let model = RootHomeStateModel()
        let minute = try XCTUnwrap(Calendar.current.dateInterval(of: .minute,
            for: Date(timeIntervalSince1970: 1_800_000_000))?.start)
        var publications: [String] = []
        let observation = model.$state.dropFirst().sink { state in
            XCTAssertTrue(Thread.isMainThread, "The comparison and publication belong on main")
            publications.append(state.controls.clockText)
        }
        defer { observation.cancel() }

        for date in [minute, minute.addingTimeInterval(60)] {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    for second in 0..<5 {
                        model.updateClock(now: date.addingTimeInterval(Double(second)))
                    }
                    // FIFO barrier after all production main-queue updates, without a sleep.
                    DispatchQueue.main.async { continuation.resume() }
                }
            }
        }
        XCTAssertEqual(publications, [minute, minute.addingTimeInterval(60)].map {
            $0.formatted(date: .omitted, time: .shortened)
        }, "Queued background calls for the same displayed text must publish once")
    }

    @MainActor
    func testHostedHiddenMiniChartDoesNotQueueHomeRefreshRequests() async throws {
        let harness = try HostedHomeCalculatorHarness(controlsMiniChart: true)
        defer { harness.finish() }
        let queue = try XCTUnwrap(harness.miniChartQueue)
        XCTAssertTrue(queue.isSuspended)
        await harness.mount(in: self)
        XCTAssertFalse(harness.homeState.state.visibility.showsMiniChart)
        XCTAssertEqual(queue.operationCount, 0, "Hidden Home must skip its initial overview load")

        harness.homeState.invalidateCharts()
        harness.homeState.resetChartsToNow()
        UserDefaults.standard.miniChartHoursToShow = ConstantsGlucoseChart.miniChartHoursToShow2
        NotificationCenter.default.post(name: .nightscoutFollowerGapFillDidMergeHistory, object: nil)
        await harness.renderPendingChanges()
        harness.inputs.scenePhase = .inactive
        await harness.renderPendingChanges()
        harness.inputs.scenePhase = .active
        await harness.renderPendingChanges()
        XCTAssertEqual(queue.operationCount, 0,
            "Data, range, historical merge and foreground callbacks must not load a hidden overview")
    }

    @MainActor
    func testHostedMiniChartReappearanceReloadsEditedAndDeletedHistoricalGlucose() async throws {
        let harness = try HostedHomeCalculatorHarness(controlsMiniChart: true)
        defer { harness.finish() }
        let queue = try XCTUnwrap(harness.miniChartQueue)
        let chart = try XCTUnwrap(harness.miniChart)
        let historicalDate = Date().addingTimeInterval(-.hours(12))
        let deletedDate = historicalDate.addingTimeInterval(-3600)
        let reading = BgReading(timeStamp: historicalDate, sensor: nil, calibration: nil,
            rawData: 110, deviceName: "Home overview test",
            nsManagedObjectContext: harness.core.mainManagedObjectContext)
        reading.calculatedValue = 110
        let deletedReading = BgReading(timeStamp: deletedDate, sensor: nil, calibration: nil,
            rawData: 95, deviceName: "Home overview test",
            nsManagedObjectContext: harness.core.mainManagedObjectContext)
        deletedReading.calculatedValue = 95
        XCTAssertTrue(harness.core.saveChangesSynchronously())
        harness.setMiniChartVisibility(true)
        let loaded = expectation(description: "Visible Home loads its real overview cache")
        let initialObservation = chart.$state.first { state in
            zip(state.bgReadingDates, state.bgReadingValues).contains {
                $0.0 == historicalDate && $0.1 == 110
            }
        }.sink { _ in loaded.fulfill() }
        defer { initialObservation.cancel() }
        queue.isSuspended = false
        await harness.mount(in: self)
        await fulfillment(of: [loaded], timeout: 2)
        await harness.renderPendingChanges()
        XCTAssertTrue(chart.state.bgReadingDates.contains(deletedDate))

        // Both hiding mechanisms must reopen immediately. The point is older than the
        // manager's six-hour refresh tail, so a normal recent-data refresh cannot fix it.
        for (index, hideWithClockMode) in [false, true].enumerated() {
            queue.isSuspended = true
            harness.setMiniChartVisibility(hideWithClockMode, clockMode: hideWithClockMode)
            await harness.renderPendingChanges()
            XCTAssertFalse(harness.homeState.state.visibility.showsMiniChart)
            XCTAssertEqual(queue.operationCount, 0)

            let editedValue = Double(190 + index * 50)
            reading.calculatedValue = editedValue
            if hideWithClockMode {
                harness.core.mainManagedObjectContext.delete(deletedReading)
            }
            XCTAssertTrue(harness.core.saveChangesSynchronously())
            UserDefaults.standard.miniChartHoursToShow = hideWithClockMode
                ? ConstantsGlucoseChart.miniChartHoursToShow1 : ConstantsGlucoseChart.miniChartHoursToShow2
            harness.homeState.invalidateCharts()
            NotificationCenter.default.post(name: .nightscoutFollowerGapFillDidMergeHistory, object: nil)
            await harness.renderPendingChanges()
            XCTAssertEqual(queue.operationCount, 0, "Hidden invalidations must not enqueue cache work")
            let oldIndex = try XCTUnwrap(chart.state.bgReadingDates.firstIndex(of: historicalDate))
            XCTAssertNotEqual(chart.state.bgReadingValues[oldIndex], editedValue)

            let refreshed = expectation(description: "Reappearing overview reloads persistent history")
            let observation = chart.$state.first { state in
                zip(state.bgReadingDates, state.bgReadingValues).contains {
                    $0.0 == historicalDate && $0.1 == editedValue
                } && (!hideWithClockMode || !state.bgReadingDates.contains(deletedDate))
            }.sink { _ in refreshed.fulfill() }
            defer { observation.cancel() }
            harness.setMiniChartVisibility(true)
            await harness.renderPendingChanges()
            XCTAssertTrue(harness.homeState.state.visibility.showsMiniChart)
            XCTAssertGreaterThan(queue.operationCount, 0,
                "The visibility callback must use its new value and load without the 15-second timer")
            queue.isSuspended = false
            await fulfillment(of: [refreshed], timeout: 2)
            let expectedHours = UserDefaults.standard.miniChartHoursToShow
            XCTAssertEqual(chart.state.endDate.timeIntervalSince(chart.state.startDate),
                .hours(expectedHours), accuracy: 0.01)
            if hideWithClockMode { XCTAssertFalse(chart.state.bgReadingDates.contains(deletedDate)) }
            await harness.renderPendingChanges()
        }
    }


    @MainActor
    func testLowSoonCalculatorRouteLeavesDefaultSnoozeDismissAndOtherAlertsUntouched() throws {
        let harness = try HostedHomeCalculatorHarness()
        defer { harness.finish() }
        let lowSoon = AlertKind.lowSoon.notificationIdentifier()
        let action = AlertManager.lowSoonCalculatorActionIdentifier
        for (identifier, actionIdentifier) in [
            (lowSoon, UNNotificationDefaultActionIdentifier),
            (lowSoon, UNNotificationDismissActionIdentifier),
            (lowSoon, "snoozeActionIdentifier"),
            (lowSoon, "unknownAction"),
            (AlertKind.low.notificationIdentifier(), action),
            (AlertKind.high.notificationIdentifier(), action),
            ("plannedMealReminder", action)
        ] {
            XCTAssertFalse(harness.routeNotification(identifier: identifier, actionIdentifier: actionIdentifier))
            XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        }
        XCTAssertEqual(harness.notificationAcknowledgements, 0,
            "Unrelated responses must remain on their existing alert path")
        XCTAssertFalse(harness.core.mainManagedObjectContext.hasChanges)
    }

    @MainActor
    func testLowSoonCalculatorRouteAcknowledgesBeforeOpeningAndDoesNotFallThroughIfRejected() {
        var events: [String] = []
        XCTAssertTrue(RootApplicationCoordinator.routeLowSoonCalculatorAction(
            notificationIdentifier: AlertKind.lowSoon.notificationIdentifier(),
            actionIdentifier: AlertManager.lowSoonCalculatorActionIdentifier,
            acknowledgeAlert: { events.append("stop alarm") },
            openCalculator: { events.append("source rejects calculator"); return false }))
        XCTAssertEqual(events, ["stop alarm", "source rejects calculator"])
    }

    @MainActor
    func testHostedLowSoonActionBeforeRootAttachmentSurvivesColdStart() async throws {
        let harness = try HostedHomeCalculatorHarness(attachRootImmediately: false)
        defer { harness.finish() }
        XCTAssertTrue(harness.routeNotification())
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest,
            "The manager retains the request until root navigation exists")
        harness.quickActions.attachRoot(harness.root)
        let request = try XCTUnwrap(harness.root.penCalculatorQuickActionRequest)
        let appeared = expectation(description: "Cold LowSoon action opens the real calculator")
        harness.onConsumption = { _ in appeared.fulfill() }

        await harness.mount(in: self)
        await fulfillment(of: [appeared], timeout: 2)

        XCTAssertNotNil(harness.host?.presentedViewController)
        XCTAssertEqual(harness.consumedRequests, [request])
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        XCTAssertEqual(harness.notificationAcknowledgements, 1)
        XCTAssertTrue(try harness.core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).isEmpty)
        XCTAssertFalse(harness.core.mainManagedObjectContext.hasChanges)
    }

    @MainActor
    func testHostedLowSoonActionWaitsForForegroundAndOtherModalWithoutDiscardingDraft() async throws {
        let harness = try HostedHomeCalculatorHarness(scenePhase: .inactive, allowsPresentation: false)
        defer { harness.finish() }
        await harness.mount(in: self)
        let modal = UIViewController()
        let draft = UITextField(frame: CGRect(x: 20, y: 20, width: 200, height: 50))
        draft.text = "Unfinished entry"
        modal.view.addSubview(draft)
        let presented = expectation(description: "An unrelated editor is visible")
        harness.host?.present(modal, animated: false) { presented.fulfill() }
        await fulfillment(of: [presented], timeout: 2)

        XCTAssertTrue(harness.routeNotification())
        let request = try XCTUnwrap(harness.root.penCalculatorQuickActionRequest)
        await harness.renderPendingChanges()
        harness.quickActions.reactivatePendingCalculatorQuickAction()
        harness.inputs.scenePhase = .active
        await harness.renderPendingChanges()
        XCTAssertTrue(harness.host?.presentedViewController === modal)
        XCTAssertNil(modal.presentedViewController)
        XCTAssertEqual(draft.text, "Unfinished entry")
        XCTAssertEqual(harness.root.penCalculatorQuickActionRequest, request)

        let dismissed = expectation(description: "The user closes the unrelated modal")
        modal.dismiss(animated: false) { dismissed.fulfill() }
        await fulfillment(of: [dismissed], timeout: 2)
        let appeared = expectation(description: "LowSoon calculator opens after presentation is allowed")
        harness.onConsumption = { _ in appeared.fulfill() }
        harness.inputs.allowsPresentation = true
        await fulfillment(of: [appeared], timeout: 2)
        XCTAssertNotNil(harness.host?.presentedViewController)
        XCTAssertEqual(harness.consumedRequests, [request])
        XCTAssertTrue(try harness.core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).isEmpty)
        XCTAssertFalse(harness.core.mainManagedObjectContext.hasChanges)
    }

    @MainActor
    func testHostedLowSoonActionReusesVisibleCalculatorAndPreservesManualInput() async throws {
        let harness = try HostedHomeCalculatorHarness()
        defer { harness.finish() }
        await harness.mount(in: self)
        let appeared = expectation(description: "Warm LowSoon action shows the existing calculator")
        harness.onConsumption = { _ in appeared.fulfill() }
        XCTAssertTrue(harness.routeNotification())
        let firstRequest = try XCTUnwrap(harness.root.penCalculatorQuickActionRequest)
        XCTAssertTrue(harness.routeNotification())
        XCTAssertEqual(harness.root.penCalculatorQuickActionRequest, firstRequest)
        await fulfillment(of: [appeared], timeout: 2)
        let sheet = try XCTUnwrap(harness.host?.presentedViewController)
        await harness.renderPendingChanges()
        sheet.view.layoutIfNeeded()
        let fields = calculatorTextFields(in: sheet.view)
        let carbohydrates = try XCTUnwrap(fields.first { $0.placeholder == "0" })
        let insulin = try XCTUnwrap(fields.first { $0.placeholder == "0,0" })
        carbohydrates.text = "23,5"
        carbohydrates.sendActions(for: .editingChanged)
        insulin.text = "2,75"
        insulin.sendActions(for: .editingChanged)
        await harness.renderPendingChanges()
        XCTAssertEqual(carbohydrates.text, "23,5")
        XCTAssertEqual(insulin.text, "2,75")

        let reused = expectation(description: "A new LowSoon request reuses the visible sheet")
        harness.onConsumption = { _ in reused.fulfill() }
        let previousRevision = harness.root.penCalculatorQuickActionDeliveryRevision
        XCTAssertTrue(harness.routeNotification())
        let nextRequest = try XCTUnwrap(harness.root.penCalculatorQuickActionRequest)
        XCTAssertNotEqual(nextRequest, firstRequest)
        await fulfillment(of: [reused], timeout: 2)
        await harness.renderPendingChanges()

        XCTAssertGreaterThan(harness.root.penCalculatorQuickActionDeliveryRevision, previousRevision)
        XCTAssertTrue(harness.host?.presentedViewController === sheet)
        XCTAssertNil(sheet.presentedViewController, "The action must not stack another calculator")
        XCTAssertEqual(carbohydrates.text, "23,5")
        XCTAssertEqual(insulin.text, "2,75", "Refreshing must preserve manually entered insulin")
        let mounted = calculatorTextFields(in: sheet.view)
        XCTAssertEqual(mounted.first { $0.placeholder == "0" }?.text, "23,5")
        XCTAssertEqual(mounted.first { $0.placeholder == "0,0" }?.text, "2,75")
        XCTAssertEqual(harness.consumedRequests, [firstRequest, nextRequest])
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        XCTAssertTrue(try harness.core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).isEmpty)
        XCTAssertFalse(harness.core.mainManagedObjectContext.hasChanges)
    }

    @MainActor
    func testLowSoonCalculatorActionCannotBypassLocalTreatmentOwnership() throws {
        let harness = try HostedHomeCalculatorHarness()
        defer { harness.finish() }
        let defaults = UserDefaults.standard
        let boundary = defaults.object(forKey: TreatmentSourceCutover.defaultsKey)
        defaults.removeObject(forKey: TreatmentSourceCutover.defaultsKey)
        XCTAssertTrue(harness.routeNotification())
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        defaults.set(boundary, forKey: TreatmentSourceCutover.defaultsKey)
        defaults.set(true, forKey: TreatmentSourceCutover.restoreRequiresSourceSetupKey)
        XCTAssertTrue(harness.routeNotification())
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        defaults.set(false, forKey: TreatmentSourceCutover.restoreRequiresSourceSetupKey)
        // The effective owner depends on service availability: disabled Nightscout and
        // CareLink outside CareLink follower mode both resolve back to a local owner.
        // Keep the test host's remote endpoint absent while enabling the policy fixture.
        defaults.nightscoutUrl = nil
        for source in [TherapyDataSourceType.nightscout, .careLink] {
            defaults.nightscoutEnabled = source == .nightscout
            defaults.isMaster = source != .careLink
            if source == .careLink { defaults.followerDataSourceType = .careLink }
            defaults.therapyDataSourceType = source
            XCTAssertEqual(defaults.dataFlowPolicy.therapyDataSource, source,
                "The fixture must resolve to the external owner being tested")
            XCTAssertFalse(TherapyMetricsManager.doseSourceIsReady(defaults.dataFlowPolicy,
                cutover: TreatmentSourceCutover.current()))
            XCTAssertTrue(harness.routeNotification())
            XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        }
        XCTAssertEqual(harness.notificationAcknowledgements, 4)
        XCTAssertTrue(try harness.core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).isEmpty)
        XCTAssertFalse(harness.core.mainManagedObjectContext.hasChanges)
    }

    @MainActor
    func testLiveActivityCalculatorLinkOpensOnceAfterColdStartWithoutLogging() async throws {
        let harness = try HostedHomeCalculatorHarness(attachRootImmediately: false)
        defer { harness.finish() }
        let url = try XCTUnwrap(URL(string: "xdripswift://pen-calculator"))
        XCTAssertEqual(XDripWidgetAttributes.penCalculatorURL, url)
        XdripApp.routeIncomingURL(url, quickActions: harness.quickActions) { _ in XCTFail("Unexpected backup") }
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        harness.quickActions.attachRoot(harness.root)
        let request = try XCTUnwrap(harness.root.penCalculatorQuickActionRequest)
        XdripApp.routeIncomingURL(url, quickActions: harness.quickActions) { _ in XCTFail("Unexpected backup") }
        XCTAssertEqual(harness.root.penCalculatorQuickActionRequest, request)
        let appeared = expectation(description: "Live Activity opens one calculator")
        harness.onConsumption = { _ in appeared.fulfill() }

        await harness.mount(in: self)
        await fulfillment(of: [appeared], timeout: 2)

        XCTAssertNotNil(harness.host?.presentedViewController)
        XCTAssertEqual(harness.consumedRequests, [request])
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        XCTAssertTrue(try harness.core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).isEmpty)
        XCTAssertFalse(harness.core.mainManagedObjectContext.hasChanges)
    }

    @MainActor
    func testLiveActivityCalculatorLinkRejectsParametersAndInvalidSourceAndPreservesBackups() throws {
        let harness = try HostedHomeCalculatorHarness()
        defer { harness.finish() }
        var backups: [URL] = []
        for value in ["xdripswift://open", "https://pen-calculator", "xdripswift://user@pen-calculator",
                      "xdripswift://pen-calculator:12", "xdripswift://pen-calculator/",
                      "xdripswift://pen-calculator/log", "xdripswift://pen-calculator?units=2",
                      "xdripswift://pen-calculator#log"] {
            let url = try XCTUnwrap(URL(string: value))
            XdripApp.routeIncomingURL(url, quickActions: harness.quickActions) { backups.append($0) }
            XCTAssertNil(harness.root.penCalculatorQuickActionRequest, value)
        }
        let file = URL(fileURLWithPath: "/tmp/restore.xdripbackup")
        XdripApp.routeIncomingURL(file, quickActions: harness.quickActions) { backups.append($0) }
        UserDefaults.standard.removeObject(forKey: TreatmentSourceCutover.defaultsKey)
        XdripApp.routeIncomingURL(XDripWidgetAttributes.penCalculatorURL, quickActions: harness.quickActions) {
            backups.append($0)
        }
        XCTAssertEqual(backups, [file])
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        XCTAssertFalse(harness.core.mainManagedObjectContext.hasChanges)
    }

    @MainActor
    func testHostedHighSoonDefaultTapBeforeRootAttachmentSurvivesColdStart() async throws {
        let harness = try HostedHomeCalculatorHarness(attachRootImmediately: false)
        defer { harness.finish() }
        XCTAssertTrue(harness.routeHighNotification())
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest,
            "A cold default tap stays queued until root navigation exists")
        harness.quickActions.attachRoot(harness.root)
        let request = try XCTUnwrap(harness.root.penCalculatorQuickActionRequest)
        let appeared = expectation(description: "Cold high advisory default tap opens the real calculator")
        harness.onConsumption = { _ in appeared.fulfill() }

        await harness.mount(in: self)
        await fulfillment(of: [appeared], timeout: 2)

        XCTAssertNotNil(harness.host?.presentedViewController)
        XCTAssertEqual(harness.consumedRequests, [request])
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        XCTAssertEqual(harness.notificationAcknowledgements, 1)
        XCTAssertTrue(try harness.core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).isEmpty)
        XCTAssertFalse(harness.core.mainManagedObjectContext.hasChanges)
    }

    @MainActor
    func testHostedHighSoonExplicitAndRepeatedActionsPreserveVisibleCalculatorFields() async throws {
        let harness = try HostedHomeCalculatorHarness()
        defer { harness.finish() }
        await harness.mount(in: self)
        let appeared = expectation(description: "Warm high advisory action opens the calculator")
        harness.onConsumption = { _ in appeared.fulfill() }
        let action = HighSoonAdvisoryPolicy.openActionIdentifier
        XCTAssertTrue(harness.routeHighNotification(actionIdentifier: action))
        let first = try XCTUnwrap(harness.root.penCalculatorQuickActionRequest)
        XCTAssertTrue(harness.routeHighNotification(actionIdentifier: action))
        XCTAssertEqual(harness.root.penCalculatorQuickActionRequest, first)
        await fulfillment(of: [appeared], timeout: 2)
        let sheet = try XCTUnwrap(harness.host?.presentedViewController)
        await harness.renderPendingChanges()
        sheet.view.layoutIfNeeded()
        let fields = calculatorTextFields(in: sheet.view)
        let carbohydrates = try XCTUnwrap(fields.first { $0.placeholder == "0" })
        let insulin = try XCTUnwrap(fields.first { $0.placeholder == "0,0" })
        XCTAssertFalse(fields.contains(where: \.isFirstResponder),
            "Opening for a correction must not automatically focus carbohydrates")
        XCTAssertLessThan(insulin.convert(insulin.bounds, to: sheet.view).minY,
                          carbohydrates.convert(carbohydrates.bounds, to: sheet.view).minY)
        carbohydrates.text = "19,5"
        carbohydrates.sendActions(for: .editingChanged)
        insulin.text = "1,75"
        insulin.sendActions(for: .editingChanged)
        await harness.renderPendingChanges()

        let reused = expectation(description: "High advisory default tap reuses the visible calculator")
        harness.onConsumption = { _ in reused.fulfill() }
        let previousRevision = harness.root.penCalculatorQuickActionDeliveryRevision
        XCTAssertTrue(harness.routeHighNotification())
        let next = try XCTUnwrap(harness.root.penCalculatorQuickActionRequest)
        XCTAssertNotEqual(next, first)
        await fulfillment(of: [reused], timeout: 2)
        await harness.renderPendingChanges()

        XCTAssertGreaterThan(harness.root.penCalculatorQuickActionDeliveryRevision, previousRevision)
        XCTAssertTrue(harness.host?.presentedViewController === sheet)
        XCTAssertNil(sheet.presentedViewController, "Advisory taps must not stack calculators")
        XCTAssertEqual(carbohydrates.text, "19,5")
        XCTAssertEqual(insulin.text, "1,75", "A new calculation cannot replace manually entered insulin")
        let mounted = calculatorTextFields(in: sheet.view)
        XCTAssertEqual(mounted.first { $0.placeholder == "0" }?.text, "19,5")
        XCTAssertEqual(mounted.first { $0.placeholder == "0,0" }?.text, "1,75")
        XCTAssertEqual(harness.consumedRequests, [first, next])
        XCTAssertEqual(harness.notificationAcknowledgements, 3)
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        XCTAssertTrue(try harness.core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).isEmpty)
        XCTAssertFalse(harness.core.mainManagedObjectContext.hasChanges)
    }

    @MainActor
    func testHostedHighSoonTapWaitsForForegroundAndModalWithoutDiscardingDraft() async throws {
        let harness = try HostedHomeCalculatorHarness(scenePhase: .inactive, allowsPresentation: false)
        defer { harness.finish() }
        await harness.mount(in: self)
        let modal = UIViewController()
        let draft = UITextField(frame: CGRect(x: 20, y: 20, width: 200, height: 50))
        draft.text = "Pending manual entry"
        modal.view.addSubview(draft)
        let presented = expectation(description: "Another editor is visible before the high advisory tap")
        harness.host?.present(modal, animated: false) { presented.fulfill() }
        await fulfillment(of: [presented], timeout: 2)

        XCTAssertTrue(harness.routeHighNotification())
        let request = try XCTUnwrap(harness.root.penCalculatorQuickActionRequest)
        await harness.renderPendingChanges()
        harness.quickActions.reactivatePendingCalculatorQuickAction()
        harness.inputs.scenePhase = .active
        await harness.renderPendingChanges()
        XCTAssertTrue(harness.host?.presentedViewController === modal)
        XCTAssertNil(modal.presentedViewController)
        XCTAssertEqual(draft.text, "Pending manual entry")
        XCTAssertEqual(harness.root.penCalculatorQuickActionRequest, request)

        let dismissed = expectation(description: "The other editor finishes closing")
        modal.dismiss(animated: false) { dismissed.fulfill() }
        await fulfillment(of: [dismissed], timeout: 2)
        let appeared = expectation(description: "High advisory opens the calculator when presentation becomes available")
        harness.onConsumption = { _ in appeared.fulfill() }
        harness.inputs.allowsPresentation = true
        await fulfillment(of: [appeared], timeout: 2)
        XCTAssertNotNil(harness.host?.presentedViewController)
        XCTAssertEqual(harness.consumedRequests, [request])
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        XCTAssertTrue(try harness.core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).isEmpty)
        XCTAssertFalse(harness.core.mainManagedObjectContext.hasChanges)
    }

    @MainActor
    func testHighSoonRouterRejectsUnrelatedResponsesAndAcknowledgesBeforeOpening() throws {
        let harness = try HostedHomeCalculatorHarness()
        defer { harness.finish() }
        let high = HighSoonAdvisoryPolicy.notificationIdentifier
        let action = HighSoonAdvisoryPolicy.openActionIdentifier
        for (identifier, actionIdentifier) in [
            (high, UNNotificationDismissActionIdentifier),
            (high, "snoozeActionIdentifier"),
            (high, AlertManager.lowSoonCalculatorActionIdentifier),
            (high, "unknownAction"),
            (high + ".other", action),
            (AlertKind.high.notificationIdentifier(), UNNotificationDefaultActionIdentifier),
            (AlertKind.lowSoon.notificationIdentifier(), UNNotificationDefaultActionIdentifier),
            ("plannedMealReminder", action)
        ] {
            XCTAssertFalse(harness.routeHighNotification(identifier: identifier, actionIdentifier: actionIdentifier))
            XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        }
        XCTAssertEqual(harness.notificationAcknowledgements, 0)
        var events: [String] = []
        XCTAssertTrue(RootApplicationCoordinator.routeHighSoonCalculatorAction(
            notificationIdentifier: high, actionIdentifier: action, ownsNotification: true,
            acknowledgeAdvisory: { events.append("clear advisory") },
            openCalculator: { events.append("source rejects calculator"); return false }))
        XCTAssertEqual(events, ["clear advisory", "source rejects calculator"])
        XCTAssertFalse(harness.core.mainManagedObjectContext.hasChanges)
    }

    @MainActor
    func testHighSoonDefaultAndExplicitActionsCannotBypassLocalTreatmentOwnership() throws {
        let harness = try HostedHomeCalculatorHarness()
        defer { harness.finish() }
        let defaults = UserDefaults.standard
        let boundary = defaults.object(forKey: TreatmentSourceCutover.defaultsKey)
        defaults.removeObject(forKey: TreatmentSourceCutover.defaultsKey)
        XCTAssertTrue(harness.routeHighNotification())
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        defaults.set(boundary, forKey: TreatmentSourceCutover.defaultsKey)
        defaults.set(true, forKey: TreatmentSourceCutover.restoreRequiresSourceSetupKey)
        XCTAssertTrue(harness.routeHighNotification(actionIdentifier: HighSoonAdvisoryPolicy.openActionIdentifier))
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        defaults.set(false, forKey: TreatmentSourceCutover.restoreRequiresSourceSetupKey)
        defaults.nightscoutUrl = nil
        for source in [TherapyDataSourceType.nightscout, .careLink] {
            defaults.nightscoutEnabled = source == .nightscout
            defaults.isMaster = source != .careLink
            if source == .careLink { defaults.followerDataSourceType = .careLink }
            defaults.therapyDataSourceType = source
            XCTAssertEqual(defaults.dataFlowPolicy.therapyDataSource, source)
            XCTAssertFalse(TherapyMetricsManager.doseSourceIsReady(defaults.dataFlowPolicy,
                cutover: TreatmentSourceCutover.current()))
            for action in [UNNotificationDefaultActionIdentifier, HighSoonAdvisoryPolicy.openActionIdentifier] {
                XCTAssertTrue(harness.routeHighNotification(actionIdentifier: action))
                XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
            }
        }
        XCTAssertEqual(harness.notificationAcknowledgements, 6)
        XCTAssertTrue(try harness.core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).isEmpty)
        XCTAssertFalse(harness.core.mainManagedObjectContext.hasChanges)
    }

    @MainActor
    private func calculatorTextFields(in view: UIView) -> [UITextField] {
        (view as? UITextField).map { [$0] } ?? view.subviews.flatMap { calculatorTextFields(in: $0) }
    }

    @MainActor
    func testHostedIconRequestBeforeHomeMountPresentsTheRealCalculator() async throws {
        let harness = try HostedHomeCalculatorHarness()
        defer { harness.finish() }
        let appeared = expectation(description: "Cold pending request shows the real calculator")
        harness.onConsumption = { _ in appeared.fulfill() }
        let request = try harness.requestFromIcon()
        XCTAssertNil(harness.host)
        XCTAssertEqual(harness.root.penCalculatorQuickActionRequest, request)

        await harness.mount(in: self)
        await fulfillment(of: [appeared], timeout: 2)
        let sheet = try XCTUnwrap(harness.host?.presentedViewController)
        await harness.renderPendingChanges()
        sheet.view.layoutIfNeeded()
        let fields = calculatorTextFields(in: sheet.view)
        let carbohydrates = try XCTUnwrap(fields.first { $0.placeholder == "0" })
        let insulin = try XCTUnwrap(fields.first { $0.placeholder == "0,0" })
        XCTAssertFalse(fields.contains(where: \.isFirstResponder))
        XCTAssertLessThan(insulin.convert(insulin.bounds, to: sheet.view).minY,
                          carbohydrates.convert(carbohydrates.bounds, to: sheet.view).minY)
        XCTAssertTrue((carbohydrates.text ?? "").isEmpty)
        XCTAssertTrue((insulin.text ?? "").isEmpty)
        XCTAssertNil(sheet.presentedViewController)
        XCTAssertTrue(try harness.core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).isEmpty)
        XCTAssertEqual(harness.consumedRequests, [request])
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
    }

    @MainActor
    func testHostedCalculatorDismissalDoesNotReopenOrCreateTreatment() async throws {
        let harness = try HostedHomeCalculatorHarness()
        defer { harness.finish() }
        await harness.mount(in: self)
        let appeared = expectation(description: "Calculator appears before dismissal")
        harness.onConsumption = { _ in appeared.fulfill() }
        let request = try harness.requestFromIcon()
        await fulfillment(of: [appeared], timeout: 2)
        let sheet = try XCTUnwrap(harness.host?.presentedViewController)
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)

        let dismissed = expectation(description: "Actual calculator presentation finishes dismissing")
        sheet.dismiss(animated: false) { dismissed.fulfill() }
        await fulfillment(of: [dismissed], timeout: 2)
        await harness.renderPendingChanges()
        XCTAssertNil(harness.host?.presentedViewController)
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        XCTAssertEqual(harness.consumedRequests, [request])
        XCTAssertTrue(try harness.core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).isEmpty)
        XCTAssertFalse(harness.core.mainManagedObjectContext.hasChanges)

        // A later icon tap must open a new sheet. This also proves dismissal reset
        // Home's presentation binding instead of leaving an invisible requested sheet.
        let reopened = expectation(description: "A separate later icon tap opens a new calculator")
        harness.onConsumption = { _ in reopened.fulfill() }
        let nextRequest = try harness.requestFromIcon()
        XCTAssertNotEqual(nextRequest, request)
        await fulfillment(of: [reopened], timeout: 2)
        XCTAssertNotNil(harness.host?.presentedViewController)
        XCTAssertFalse(harness.host?.presentedViewController === sheet)
        await harness.renderPendingChanges()
        let reopenedSheet = try XCTUnwrap(harness.host?.presentedViewController)
        let reopenedFields = calculatorTextFields(in: reopenedSheet.view)
        XCTAssertFalse(reopenedFields.isEmpty)
        XCTAssertFalse(reopenedFields.contains(where: \.isFirstResponder),
            "Reopening must also leave the keyboard closed")
        XCTAssertEqual(harness.consumedRequests, [request, nextRequest])
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
        XCTAssertTrue(try harness.core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).isEmpty)
        XCTAssertFalse(harness.core.mainManagedObjectContext.hasChanges)
    }

    @MainActor
    func testHostedIconRequestPresentsRealCalculatorAfterHomeIsMounted() async throws {
        let harness = try HostedHomeCalculatorHarness()
        defer { harness.finish() }
        await harness.mount(in: self)
        XCTAssertNil(harness.host?.presentedViewController)

        let appeared = expectation(description: "Home's real calculator sheet appeared")
        harness.onConsumption = { _ in appeared.fulfill() }
        let request = try harness.requestFromIcon()
        XCTAssertEqual(harness.root.penCalculatorQuickActionRequest, request)

        // This must be the mounted Home's SwiftUI change handler, without a second tap,
        // a therapy notification, or the 15-second chart refresh rescuing the request.
        await fulfillment(of: [appeared], timeout: 2)
        XCTAssertNotNil(harness.host?.presentedViewController)
        XCTAssertEqual(harness.consumedRequests, [request])
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
    }

    @MainActor
    func testHostedIconRequestPresentsWhenSceneBecomesActive() async throws {
        let harness = try HostedHomeCalculatorHarness(scenePhase: .inactive)
        defer { harness.finish() }
        await harness.mount(in: self)
        let request = try harness.requestFromIcon()
        await harness.renderPendingChanges()
        XCTAssertNil(harness.host?.presentedViewController)
        XCTAssertEqual(harness.root.penCalculatorQuickActionRequest, request)

        let appeared = expectation(description: "Pending calculator appeared after scene activation")
        harness.onConsumption = { _ in appeared.fulfill() }
        // The scene delegate may publish the delivery before SwiftUI's environment has
        // changed. Readiness must use the later active snapshot, not the old closure.
        harness.quickActions.reactivatePendingCalculatorQuickAction()
        await harness.renderPendingChanges()
        XCTAssertNil(harness.host?.presentedViewController)
        harness.inputs.scenePhase = .active

        await fulfillment(of: [appeared], timeout: 2)
        XCTAssertNotNil(harness.host?.presentedViewController)
        XCTAssertEqual(harness.consumedRequests, [request])
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
    }

    @MainActor
    func testHostedIconRequestPresentsWhenHomePresentationBecomesAllowed() async throws {
        let harness = try HostedHomeCalculatorHarness(allowsPresentation: false)
        defer { harness.finish() }
        await harness.mount(in: self)
        let request = try harness.requestFromIcon()
        await harness.renderPendingChanges()
        XCTAssertNil(harness.host?.presentedViewController)
        XCTAssertEqual(harness.root.penCalculatorQuickActionRequest, request)

        let appeared = expectation(description: "Pending calculator appeared after presentation gate opened")
        harness.onConsumption = { _ in appeared.fulfill() }
        harness.inputs.allowsPresentation = true

        await fulfillment(of: [appeared], timeout: 2)
        XCTAssertNotNil(harness.host?.presentedViewController)
        XCTAssertEqual(harness.consumedRequests, [request])
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
    }

    @MainActor
    func testHostedRepeatedIconRequestsReuseTheActualVisibleCalculator() async throws {
        let harness = try HostedHomeCalculatorHarness()
        defer { harness.finish() }
        await harness.mount(in: self)
        let appeared = expectation(description: "Repeated icon taps show one calculator")
        harness.onConsumption = { _ in appeared.fulfill() }
        let firstRequest = try harness.requestFromIcon()
        XCTAssertEqual(try harness.requestFromIcon(), firstRequest)
        XCTAssertEqual(try harness.requestFromIcon(), firstRequest)
        await fulfillment(of: [appeared], timeout: 2)
        let sheet = try XCTUnwrap(harness.host?.presentedViewController)
        XCTAssertEqual(harness.consumedRequests, [firstRequest])
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)

        let reused = expectation(description: "New icon request consumes against the already visible sheet")
        harness.onConsumption = { _ in reused.fulfill() }
        let nextRequest = try harness.requestFromIcon()
        XCTAssertNotEqual(nextRequest, firstRequest)
        await fulfillment(of: [reused], timeout: 2)
        XCTAssertTrue(harness.host?.presentedViewController === sheet)
        XCTAssertNil(sheet.presentedViewController, "The icon must not stack a second sheet")
        XCTAssertEqual(harness.consumedRequests, [firstRequest, nextRequest])
        XCTAssertNil(harness.root.penCalculatorQuickActionRequest)
    }

    @MainActor func testIconCalculatorActionIsFirstAndSpeakingActionStillSwitches() {
        XCTAssertEqual(QuickActionsManager.availableActions(calculatorVisible: true,
            speakReadings: false), [.penCalculator, .silentAlarms, .speakReadings])
        XCTAssertEqual(QuickActionsManager.availableActions(calculatorVisible: true,
            speakReadings: true), [.penCalculator, .silentAlarms, .stopSpeakingReadings])
        XCTAssertEqual(QuickActionsManager.availableActions(calculatorVisible: false,
            speakReadings: false), [.silentAlarms, .speakReadings])
        XCTAssertNotNil(QuickActionType.penCalculator.shortcutItem.icon)
    }

    @MainActor func testSilentIconShowsPauseScopeAndEndWithoutRenaming() {
        let action = QuickActionType.silentAlarms
        XCTAssertEqual(QuickActionType(rawValue: "silentAlarms"), action)
        for active in [false, true] {
            let item = action.shortcutItem(silenceIsActive: active)
            XCTAssertEqual(item.localizedTitle, "Pause for valgte alarmer")
            XCTAssertEqual(item.localizedSubtitle, active ? "Afslut fælles pause" : AlarmPauseScope.group)
            XCTAssertEqual(item.type, active ? "endSilentAlarms" : "silentAlarms")
            XCTAssertNotNil(item.icon)
        }
        XCTAssertEqual(action.iconSystemName(silenceIsActive: false), "bell.slash.fill")
        XCTAssertEqual(action.iconSystemName(silenceIsActive: true), "bell.fill")
    }

    @MainActor func testSilentIconWorksBeforeHomeExistsAndSurvivesManagerRestart() throws {
        let suite = "SilentIconTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let previousShortcuts = UIApplication.shared.shortcutItems
        defer {
            defaults.removePersistentDomain(forName: suite)
            UIApplication.shared.shortcutItems = previousShortcuts
        }
        let manager = QuickActionsManager(silenceDefaults: defaults)
        XCTAssertFalse(SelectiveAlarmSilence.isActive(defaults: defaults))
        XCTAssertTrue(manager.handleQuickAction(.silentAlarms))
        let until = try XCTUnwrap(SelectiveAlarmSilence.until(defaults: defaults))
        XCTAssertGreaterThan(until, Date())
        let reopenedDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let reopened = QuickActionsManager(silenceDefaults: reopenedDefaults)
        XCTAssertEqual(SelectiveAlarmSilence.until(defaults: reopenedDefaults), until)
        XCTAssertTrue(SelectiveAlarmSilence.isActive(defaults: reopenedDefaults))
        XCTAssertTrue(reopened.handleQuickAction(.silentAlarms))
        XCTAssertEqual(SelectiveAlarmSilence.until(defaults: reopenedDefaults), until, "Duplicate Start must not end or extend")
        let visibleEnd = try XCTUnwrap(QuickActionType(rawValue:
            QuickActionType.silentAlarms.shortcutItem(silenceIsActive: true).type))
        XCTAssertTrue(reopened.handleQuickAction(visibleEnd))
        XCTAssertFalse(SelectiveAlarmSilence.isActive(defaults: reopenedDefaults))
        let expired = Date().addingTimeInterval(-60)
        SelectiveAlarmSilence.start(until: expired, at: expired.addingTimeInterval(-600), defaults: reopenedDefaults)
        XCTAssertTrue(reopened.handleQuickAction(visibleEnd))
        XCTAssertFalse(SelectiveAlarmSilence.isActive(defaults: reopenedDefaults), "Stale End must never start a pause")
        XCTAssertEqual(UIApplication.shared.shortcutItems?.map(\.type),
            QuickActionsManager.availableActions(calculatorVisible: false,
                speakReadings: UserDefaults.standard.speakReadings).map(\.rawValue))
    }

    @MainActor func testSilentIconDoesNotConsumeOrCreateCalculatorNavigation() throws {
        let suite = "SilentIconNavigationTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let previousShortcuts = UIApplication.shared.shortcutItems
        defer {
            defaults.removePersistentDomain(forName: suite)
            UIApplication.shared.shortcutItems = previousShortcuts
        }
        let root = RootTabStateModel()
        let manager = QuickActionsManager(silenceDefaults: defaults)
        manager.attachRoot(root)
        XCTAssertNil(root.dependencies)
        XCTAssertTrue(manager.handleQuickAction(.silentAlarms))
        XCTAssertNil(root.penCalculatorQuickActionRequest)
        XCTAssertNil(root.dependencies, "Pause for valgte alarmer must not instantiate treatment services")
        root.requestPenCalculatorQuickAction()
        let pending = try XCTUnwrap(root.penCalculatorQuickActionRequest)
        XCTAssertTrue(manager.handleQuickAction(.silentAlarms))
        XCTAssertEqual(root.penCalculatorQuickActionRequest, pending)
        XCTAssertNil(root.dependencies)
    }

    @MainActor func testIconCalculatorRequestSurvivesStartupAndCoalescesRepeatedTaps() {
        let root = RootTabStateModel()
        XCTAssertNil(root.dependencies)
        root.requestPenCalculatorQuickAction()
        let first = root.penCalculatorQuickActionRequest
        XCTAssertNotNil(first)
        root.requestPenCalculatorQuickAction()
        XCTAssertEqual(root.penCalculatorQuickActionRequest, first)
        root.consumePenCalculatorQuickAction(UUID())
        XCTAssertEqual(root.penCalculatorQuickActionRequest, first)
        root.consumePenCalculatorQuickAction(first!)
        XCTAssertNil(root.penCalculatorQuickActionRequest)
    }

    @MainActor func testRepeatedIconTapPublishesDeliveryEvenWithSamePendingRequest() throws {
        let root = RootTabStateModel()
        var observedRevisions: [Int] = []
        let observation = root.$penCalculatorQuickActionDeliveryRevision
            .sink { observedRevisions.append($0) }
        defer { observation.cancel() }

        root.requestPenCalculatorQuickAction()
        let first = try XCTUnwrap(root.penCalculatorQuickActionRequest)
        root.requestPenCalculatorQuickAction()
        root.requestPenCalculatorQuickAction()

        XCTAssertEqual(root.penCalculatorQuickActionRequest, first,
            "Repeated icon taps must not stack distinct calculator sheets")
        XCTAssertEqual(observedRevisions, [0, 1, 2, 3],
            "A second tap must wake navigation even while the pending UUID is unchanged")

        root.consumePenCalculatorQuickAction(UUID())
        XCTAssertEqual(root.penCalculatorQuickActionRequest, first)
        root.consumePenCalculatorQuickAction(first)
        XCTAssertNil(root.penCalculatorQuickActionRequest)
        root.reactivatePenCalculatorQuickAction()
        XCTAssertEqual(observedRevisions, [0, 1, 2, 3],
            "There is nothing to reactivate after the visible sheet consumes the request")
    }

    @MainActor func testSceneReactivationRetriesPendingIconRequestWithoutReplacingIt() throws {
        let root = RootTabStateModel()
        let manager = QuickActionsManager()
        manager.attachRoot(root)
        root.requestPenCalculatorQuickAction()
        let request = try XCTUnwrap(root.penCalculatorQuickActionRequest)
        let firstRevision = root.penCalculatorQuickActionDeliveryRevision

        manager.reactivatePendingCalculatorQuickAction()

        XCTAssertEqual(root.penCalculatorQuickActionRequest, request)
        XCTAssertGreaterThan(root.penCalculatorQuickActionDeliveryRevision, firstRevision,
            "Scene activation must retry a request whose sheet has not appeared")
    }

    @MainActor func testIconActionHandlerRoutesRepeatedTapsToOneExistingCalculatorSheet() throws {
        let defaults = UserDefaults.standard
        let keys = [UserDefaults.Key.isMaster.rawValue,
                    UserDefaults.Key.therapyDataSourceType.rawValue,
                    UserDefaults.Key.nightscoutEnabled.rawValue,
                    TreatmentSourceCutover.defaultsKey,
                    TreatmentSourceCutover.restoreRequiresSourceSetupKey]
        let original = keys.map { ($0, defaults.object(forKey: $0)) }
        defer {
            for (key, value) in original {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            QuickActionsManager.shared.updateAvailableQuickActions()
        }
        defaults.isMaster = true
        defaults.therapyDataSourceType = .none
        defaults.nightscoutEnabled = false
        defaults.set(false, forKey: TreatmentSourceCutover.restoreRequiresSourceSetupKey)
        let boundary = TreatmentSourceCutover(cutoff: Date(),
            insulinSourceBundleID: "insulin.source", carbohydrateSourceBundleID: "carb.source")
        defaults.set(try JSONEncoder().encode(boundary), forKey: TreatmentSourceCutover.defaultsKey)

        let root = RootTabStateModel()
        let manager = QuickActionsManager()
        manager.attachRoot(root)
        XCTAssertNil(root.dependencies)
        XCTAssertTrue(manager.handleQuickAction(.penCalculator))
        let request = try XCTUnwrap(root.penCalculatorQuickActionRequest)
        XCTAssertTrue(manager.handleQuickAction(.penCalculator))
        XCTAssertEqual(root.penCalculatorQuickActionRequest, request)

        var presentations = 0
        RootHomeCalculatorQuickActionPresentation.open(request: root.penCalculatorQuickActionRequest,
            isReady: RootHomeCalculatorQuickActionPresentation.isReady(
                policy: defaults.dataFlowPolicy, cutover: TreatmentSourceCutover.current(),
                sceneIsActive: true, allowsPresentation: true,
                showsExpandedChart: false, usesNightLayout: false),
            isAlreadyPresented: false, isVisible: false, present: { presentations += 1 },
            consume: { root.consumePenCalculatorQuickAction($0) })
        XCTAssertEqual(presentations, 1)
        XCTAssertEqual(root.penCalculatorQuickActionRequest, request)
        RootHomeCalculatorQuickActionPresentation.open(request: root.penCalculatorQuickActionRequest,
            isReady: true, isAlreadyPresented: true, isVisible: true,
            present: { presentations += 1 },
            consume: { root.consumePenCalculatorQuickAction($0) })
        XCTAssertEqual(presentations, 1)
        XCTAssertNil(root.penCalculatorQuickActionRequest)
        XCTAssertNil(root.dependencies, "Opening the shortcut must not start treatment services")
    }

    @MainActor func testIconCalculatorWarmStartPresentsSynchronouslyThenConsumesWhenVisible() throws {
        let root = RootTabStateModel()
        root.requestPenCalculatorQuickAction()
        let request = try XCTUnwrap(root.penCalculatorQuickActionRequest)
        var presentations = 0

        RootHomeCalculatorQuickActionPresentation.open(
            request: root.penCalculatorQuickActionRequest, isReady: true,
            isAlreadyPresented: false, isVisible: false,
            present: { presentations += 1 },
            consume: { root.consumePenCalculatorQuickAction($0) })

        // Request the sheet immediately, but retain the action until SwiftUI shows it.
        XCTAssertEqual(presentations, 1)
        XCTAssertEqual(root.penCalculatorQuickActionRequest, request)

        RootHomeCalculatorQuickActionPresentation.open(
            request: root.penCalculatorQuickActionRequest, isReady: true,
            isAlreadyPresented: true, isVisible: true,
            present: { presentations += 1 },
            consume: { root.consumePenCalculatorQuickAction($0) })
        XCTAssertEqual(presentations, 1)
        XCTAssertNil(root.penCalculatorQuickActionRequest)
    }

    @MainActor func testIconCalculatorColdStartKeepsRequestUntilHomeBecomesReady() throws {
        let root = RootTabStateModel()
        root.requestPenCalculatorQuickAction()
        let request = try XCTUnwrap(root.penCalculatorQuickActionRequest)
        var presentations = 0

        RootHomeCalculatorQuickActionPresentation.open(
            request: root.penCalculatorQuickActionRequest, isReady: false,
            isAlreadyPresented: false, isVisible: false,
            present: { presentations += 1 },
            consume: { root.consumePenCalculatorQuickAction($0) })
        XCTAssertEqual(root.penCalculatorQuickActionRequest, request)
        XCTAssertEqual(presentations, 0)

        RootHomeCalculatorQuickActionPresentation.open(
            request: root.penCalculatorQuickActionRequest, isReady: true,
            isAlreadyPresented: false, isVisible: false,
            present: { presentations += 1 },
            consume: { root.consumePenCalculatorQuickAction($0) })
        XCTAssertEqual(presentations, 1)
        XCTAssertEqual(root.penCalculatorQuickActionRequest, request)

        RootHomeCalculatorQuickActionPresentation.open(
            request: root.penCalculatorQuickActionRequest, isReady: true,
            isAlreadyPresented: true, isVisible: true,
            present: { presentations += 1 },
            consume: { root.consumePenCalculatorQuickAction($0) })
        XCTAssertEqual(presentations, 1)
        XCTAssertNil(root.penCalculatorQuickActionRequest)
    }

    @MainActor func testIconCalculatorRepeatedTapsPresentOneSheet() throws {
        let root = RootTabStateModel()
        root.requestPenCalculatorQuickAction()
        let request = try XCTUnwrap(root.penCalculatorQuickActionRequest)
        root.requestPenCalculatorQuickAction()
        XCTAssertEqual(root.penCalculatorQuickActionRequest, request)
        var presentations = 0

        RootHomeCalculatorQuickActionPresentation.open(
            request: root.penCalculatorQuickActionRequest, isReady: true,
            isAlreadyPresented: false, isVisible: false,
            present: { presentations += 1 },
            consume: { root.consumePenCalculatorQuickAction($0) })
        root.requestPenCalculatorQuickAction()
        XCTAssertEqual(root.penCalculatorQuickActionRequest, request)
        RootHomeCalculatorQuickActionPresentation.open(
            request: root.penCalculatorQuickActionRequest, isReady: true,
            isAlreadyPresented: true, isVisible: false,
            present: { presentations += 1 },
            consume: { root.consumePenCalculatorQuickAction($0) })
        XCTAssertEqual(presentations, 1)
        XCTAssertEqual(root.penCalculatorQuickActionRequest, request)

        RootHomeCalculatorQuickActionPresentation.open(
            request: root.penCalculatorQuickActionRequest, isReady: true,
            isAlreadyPresented: true, isVisible: true,
            present: { presentations += 1 },
            consume: { root.consumePenCalculatorQuickAction($0) })
        XCTAssertEqual(presentations, 1)
        XCTAssertNil(root.penCalculatorQuickActionRequest)
    }

    @MainActor func testIconCalculatorRequestedSheetRemainsPendingUntilVisible() {
        let request = UUID()
        var presentations = 0
        var consumed: [UUID] = []

        RootHomeCalculatorQuickActionPresentation.open(
            request: request, isReady: true, isAlreadyPresented: true, isVisible: false,
            present: { presentations += 1 }, consume: { consumed.append($0) })
        XCTAssertEqual(presentations, 0)
        XCTAssertTrue(consumed.isEmpty)

        RootHomeCalculatorQuickActionPresentation.open(
            request: request, isReady: true, isAlreadyPresented: true, isVisible: true,
            present: { presentations += 1 }, consume: { consumed.append($0) })
        XCTAssertEqual(presentations, 0)
        XCTAssertEqual(consumed, [request])
    }

    @MainActor func testIconCalculatorAlreadyOpenConsumesRequestWithoutPresentingAgain() {
        let request = UUID()
        var presentations = 0
        var consumed: [UUID] = []

        RootHomeCalculatorQuickActionPresentation.open(
            request: request, isReady: false, isAlreadyPresented: true, isVisible: true,
            present: { presentations += 1 }, consume: { consumed.append($0) })

        XCTAssertEqual(presentations, 0)
        XCTAssertEqual(consumed, [request])
    }

    @MainActor func testIconCalculatorDuringSheetDismissalWaitsForActualDismissal() {
        let request = UUID()
        var presentations = 0
        var consumed: [UUID] = []

        RootHomeCalculatorQuickActionPresentation.open(
            request: request, isReady: true, isAlreadyPresented: false, isVisible: true,
            present: { presentations += 1 }, consume: { consumed.append($0) })
        XCTAssertEqual(presentations, 0)
        XCTAssertTrue(consumed.isEmpty)

        RootHomeCalculatorQuickActionPresentation.open(
            request: request, isReady: true, isAlreadyPresented: false, isVisible: false,
            present: { presentations += 1 }, consume: { consumed.append($0) })
        XCTAssertEqual(presentations, 1)
        XCTAssertTrue(consumed.isEmpty)
    }

    @MainActor func testIconCalculatorWithoutRequestDoesNotPresent() {
        var presentations = 0
        var consumptions = 0

        RootHomeCalculatorQuickActionPresentation.open(
            request: nil, isReady: true, isAlreadyPresented: false, isVisible: false,
            present: { presentations += 1 }, consume: { _ in consumptions += 1 })

        XCTAssertEqual(presentations, 0)
        XCTAssertEqual(consumptions, 0)
    }

    @MainActor func testIconActionDefaultsNotificationDoesNotWaitForMainThread() {
        _ = QuickActionsManager.shared
        let posted = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification,
                object: UserDefaults.standard)
            posted.signal()
        }
        // Main may synchronously wait on a worker for forecast evidence. A main-queue
        // NotificationCenter observer would make that worker wait back on main.
        XCTAssertEqual(posted.wait(timeout: .now() + 1), .success)
    }

    func testForecastPreferenceDefaultsTo60AndSupportsOffAnd120() throws {
        let suite = "ForecastPresentationTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(defaults.glucoseForecastHorizonMinutes, 60)
        defaults.glucoseForecastHorizonMinutes = 0
        XCTAssertEqual(try XCTUnwrap(UserDefaults(suiteName: suite)).glucoseForecastHorizonMinutes, 0)
        defaults.glucoseForecastHorizonMinutes = 120
        XCTAssertEqual(try XCTUnwrap(UserDefaults(suiteName: suite)).glucoseForecastHorizonMinutes, 120)
        defaults.glucoseForecastHorizonMinutes = 75
        XCTAssertEqual(defaults.glucoseForecastHorizonMinutes, 60)
    }

    func testForecastManualSensitivityConvertsUnitsAndNeverTreatsZeroAsMissing() throws {
        let suite = "ForecastSettingsTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(defaults.glucoseForecastManualSensitivityMgdlPerUnit)
        XCTAssertNil(GlucoseForecastSettingsInput.positiveNumber(""))
        XCTAssertNil(GlucoseForecastSettingsInput.positiveNumber("0"))
        XCTAssertNotNil(GlucoseForecastSettingsInput.validationMessage("0"))
        XCTAssertEqual(GlucoseForecastSettingsInput.sensitivityMgdl("50", isMgDl: true), 50)
        let converted = try XCTUnwrap(GlucoseForecastSettingsInput.sensitivityMgdl("2,8", isMgDl: false))
        XCTAssertEqual(converted, 2.8.mmolToMgdl(), accuracy: 0.001)
        defaults.glucoseForecastManualSensitivityMgdlPerUnit = converted
        XCTAssertEqual(try XCTUnwrap(defaults.glucoseForecastManualSensitivityMgdlPerUnit), converted)
        defaults.glucoseForecastManualSensitivityMgdlPerUnit = 0
        XCTAssertNil(defaults.glucoseForecastManualSensitivityMgdlPerUnit)
        defaults.glucoseForecastManualCarbRatioGramsPerUnit = 10
        XCTAssertEqual(defaults.glucoseForecastManualCarbRatioGramsPerUnit, 10)
        defaults.glucoseForecastManualCarbRatioGramsPerUnit = nil
        XCTAssertNil(defaults.glucoseForecastManualCarbRatioGramsPerUnit)
    }

    func testForecastFutureDomainIsPresentationOnlyAndHiddenInHistoricalWindow() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let measured = GlucoseChartState.empty(startDate: now.addingTimeInterval(-3 * 3600), endDate: now)
        let sixtyMinutePoints = stride(from: 0, through: 60, by: 5).map {
            GlucoseChartForecastPoint(date: now.addingTimeInterval(Double($0) * 60), glucoseMgdl: 110)
        }
        let live = GlucoseChartForecastPresentation.visiblePoints(
            sixtyMinutePoints, referenceDate: now,
            visibleStartDate: measured.startDate, visibleEndDate: measured.endDate,
            isMainChart: true
        )
        XCTAssertEqual(live.count, 13)
        XCTAssertEqual(GlucoseChartForecastPresentation.endDate(visibleEndDate: now, horizonMinutes: 60,
                                                               isMainChart: true), now.addingTimeInterval(60 * 60))
        XCTAssertEqual(GlucoseChartForecastPresentation.endDate(visibleEndDate: now, horizonMinutes: 0,
                                                               isMainChart: true), now)
        XCTAssertTrue(GlucoseChartForecastPresentation.visiblePoints(
            sixtyMinutePoints, referenceDate: now,
            visibleStartDate: now.addingTimeInterval(-4 * 3600),
            visibleEndDate: now.addingTimeInterval(-2 * 3600), isMainChart: true
        ).isEmpty)
        XCTAssertTrue(GlucoseChartForecastPresentation.visiblePoints(
            sixtyMinutePoints, referenceDate: now,
            visibleStartDate: measured.startDate, visibleEndDate: measured.endDate,
            isMainChart: false
        ).isEmpty)
        XCTAssertTrue(measured.bgReadingValues.isEmpty)
        XCTAssertTrue(measured.bgReadingDates.isEmpty)
    }

    func testMLPresentationSelectsCentralLineAndPreservesEngineFallback() throws {
        let reference = Date(timeIntervalSince1970: 1_800_000_000)
        let future = reference.addingTimeInterval(30 * 60)
        let enginePoints = [GlucoseForecastPoint(date: reference, glucoseMgdl: 110),
                            GlucoseForecastPoint(date: future, glucoseMgdl: 120)]
        let mlPoints = [GlucoseForecastPoint(date: reference, glucoseMgdl: 110),
                        GlucoseForecastPoint(date: future, glucoseMgdl: 135)]
        let rawBand = [GlucoseForecastMLBandPoint(date: future, lowerMgdl: -15, upperMgdl: 710)]
        let ml = GlucoseForecastMLForecast(points: mlPoints, band: rawBand, modelID: "test-model")
        let result = GlucoseForecastResult(points: enginePoints, referenceDate: reference,
                                           reason: nil, mlForecast: ml)
        XCTAssertTrue(GlucoseForecastMLPresentation.isML(result))
        XCTAssertEqual(GlucoseForecastMLPresentation.points(in: result), mlPoints)
        XCTAssertEqual(GlucoseForecastMLPresentation.band(in: result), rawBand)
        XCTAssertEqual(GlucoseForecastMLPresentation.value(atMinutes: 30, in: result), 135)
        XCTAssertEqual(result.points, enginePoints)
        XCTAssertEqual(result.value(atMinutes: 30), 120)
        XCTAssertEqual(try XCTUnwrap(result.mlForecast).band, rawBand)

        let fallback = GlucoseForecastResult(points: enginePoints, referenceDate: reference,
                                             reason: nil)
        XCTAssertFalse(GlucoseForecastMLPresentation.isML(fallback))
        XCTAssertEqual(GlucoseForecastMLPresentation.points(in: fallback), enginePoints)
        XCTAssertTrue(GlucoseForecastMLPresentation.band(in: fallback).isEmpty)
        XCTAssertEqual(GlucoseForecastMLPresentation.value(atMinutes: 30, in: fallback), 120)

        let unavailable = GlucoseForecastResult(points: enginePoints, referenceDate: reference,
                                                reason: .dataUnavailable, mlForecast: ml)
        XCTAssertFalse(GlucoseForecastMLPresentation.isML(unavailable))
        XCTAssertTrue(GlucoseForecastMLPresentation.points(in: unavailable).isEmpty)
        XCTAssertTrue(GlucoseForecastMLPresentation.band(in: unavailable).isEmpty)
    }

    func testMLBandIsVisibleOnlyInLiveMainChartAndClippedWithoutChangingRawBounds() {
        let reference = Date(timeIntervalSince1970: 1_800_000_000)
        let point = GlucoseChartForecastBandPoint(date: reference.addingTimeInterval(30 * 60),
                                                   lowerMgdl: -15, upperMgdl: 710)
        let invalid = GlucoseChartForecastBandPoint(date: reference.addingTimeInterval(60 * 60),
                                                     lowerMgdl: 200, upperMgdl: 100)
        let start = reference.addingTimeInterval(-3 * 3600)
        let visible = GlucoseChartForecastPresentation.visibleBandPoints([point, invalid],
            referenceDate: reference, visibleStartDate: start, visibleEndDate: reference,
            isMainChart: true)
        XCTAssertEqual(visible, [point])
        XCTAssertEqual(GlucoseChartForecastPresentation.clippedBand(point, to: -20...700), 20...600)
        XCTAssertEqual(GlucoseChartForecastPresentation.clippedBand(point, to: 70...240), 70...240)
        XCTAssertEqual(point.lowerMgdl, -15)
        XCTAssertEqual(point.upperMgdl, 710)
        XCTAssertNil(GlucoseChartForecastPresentation.clippedBand(invalid, to: 70...240))
        XCTAssertTrue(GlucoseChartForecastPresentation.visibleBandPoints([point],
            referenceDate: reference, visibleStartDate: start, visibleEndDate: reference,
            isMainChart: false).isEmpty)
        XCTAssertTrue(GlucoseChartForecastPresentation.visibleBandPoints([point],
            referenceDate: reference, visibleStartDate: reference.addingTimeInterval(-4 * 3600),
            visibleEndDate: reference.addingTimeInterval(-2 * 3600), isMainChart: true).isEmpty)
    }

    func testForecastTimeDomainRemainsStableAcrossLoadingAndUnavailableResults() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let reference = now.addingTimeInterval(-30)
        let start = now.addingTimeInterval(-3 * 3600)
        for horizon in [60, 120] {
            var context = forecastContext()
            context.horizonMinutes = horizon
            let valid = GlucoseForecastResult(
                points: stride(from: 0, through: horizon, by: 5).map {
                    GlucoseForecastPoint(date: reference.addingTimeInterval(Double($0) * 60), glucoseMgdl: 110)
                },
                referenceDate: reference, reason: nil, parameterSource: .manual,
                referenceSensorID: "sensor-a"
            )
            let unavailable = GlucoseForecastResult(points: [], referenceDate: reference, reason: .dataUnavailable)
            let results: [GlucoseForecastResult?] = [nil, valid, unavailable, valid]
            var chart = GlucoseChartState.empty(startDate: start, endDate: now)
            chart.newestBgReadingDate = reference
            chart.newestBgReadingSensorID = "sensor-a"
            chart.newestBgReadingIsValidForDownstream = true
            let expectedDomain = start ... now.addingTimeInterval(Double(horizon) * 60)
            var pointCounts: [Int] = []
            for result in results {
                let completed = result.map { RootHomeCompletedForecast(result: $0, context: context) }
                let displayable = RootHomeForecastFreshness.displayableResult(completed, context: context,
                    chartState: chart, at: now)
                let points = displayable?.reason == nil ? displayable?.points.map {
                    GlucoseChartForecastPoint(date: $0.date, glucoseMgdl: $0.glucoseMgdl)
                } ?? [] : []
                let visible = GlucoseChartForecastPresentation.visiblePoints(points,
                    referenceDate: displayable?.reason == nil ? displayable?.referenceDate : nil,
                    visibleStartDate: start, visibleEndDate: now, isMainChart: true)
                pointCounts.append(visible.count)
                let domain = start ... GlucoseChartForecastPresentation.endDate(visibleEndDate: now,
                    horizonMinutes: context.horizonMinutes, isMainChart: true)
                XCTAssertEqual(domain, expectedDomain)
            }
            // Geometry remains steady while safety gates still remove the unavailable estimate.
            XCTAssertEqual(pointCounts, [0, horizon / 5 + 1, 0, horizon / 5 + 1])
            XCTAssertTrue(chart.bgReadingValues.isEmpty)
            XCTAssertTrue(chart.bgReadingDates.isEmpty)
        }
    }

    func testForecastTimeDomainDoesNotReserveSpaceWhenOffHistoricalOrNotMainChart() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let historicalEnd = now.addingTimeInterval(-2 * 3600)
        // Home passes zero for both the disabled preference and a historical chart window.
        XCTAssertEqual(GlucoseChartForecastPresentation.endDate(visibleEndDate: now,
            horizonMinutes: 0, isMainChart: true), now)
        XCTAssertEqual(GlucoseChartForecastPresentation.endDate(visibleEndDate: historicalEnd,
            horizonMinutes: 0, isMainChart: true), historicalEnd)
        for horizon in [60, 120] {
            XCTAssertEqual(GlucoseChartForecastPresentation.endDate(visibleEndDate: now,
                horizonMinutes: horizon, isMainChart: false), now)
        }
    }

    private func refreshForecastFixture(at now: Date) -> (RootHomeForecastContext, GlucoseForecastResult,
                                                         GlucoseChartState) {
        var context = forecastContext()
        context.presentationInputSignature = "unchanged-inputs"
        let referenceDate = now.addingTimeInterval(-30)
        let valid = GlucoseForecastResult(points: [
            GlucoseForecastPoint(date: referenceDate, glucoseMgdl: 165),
            GlucoseForecastPoint(date: referenceDate.addingTimeInterval(3600), glucoseMgdl: 168)
        ], referenceDate: referenceDate, reason: nil, parameterSource: .manual, referenceSensorID: "sensor-a")
        var chart = GlucoseChartState.empty(startDate: now.addingTimeInterval(-10800), endDate: now)
        chart.bgReadingDates = [referenceDate]
        chart.bgReadingValues = [165]
        chart.newestBgReadingDate = referenceDate
        chart.newestBgReadingSensorID = "sensor-a"
        chart.newestBgReadingIsValidForDownstream = true
        return (context, valid, chart)
    }

    func testRoutineForecastRetainsExactDatedPointsOnlyInsideThirtySecondWindow() {
        let now = Date()
        let (context, valid, chart) = refreshForecastFixture(at: now)
        var presentation = RootHomeForecastPresentationState()
        presentation.accept(.init(result: valid), context: context, requestedAt: now)
        XCTAssertNil(presentation.displayableResult(context: context, chartState: chart,
            currentInputsAvailable: false, at: now))
        let routine = HealthTherapyRoutineRefreshState(generation: 1, startedAt: now,
            allEnabledKindsCommitted: false)
        var changed = context
        changed.therapyRevision += 1
        XCTAssertEqual(presentation.displayableResult(context: context, chartState: chart,
            currentInputsAvailable: false, routineRefresh: routine,
            at: now.addingTimeInterval(29))?.points,
            valid.points)
        XCTAssertEqual(presentation.displayableResult(context: changed, chartState: chart,
            currentInputsAvailable: false, routineRefresh: routine,
            at: now.addingTimeInterval(29))?.points, valid.points)
        XCTAssertNil(presentation.displayableResult(context: changed, chartState: chart,
            currentInputsAvailable: false, at: now.addingTimeInterval(30)))
    }

    func testRoutineForecastNeverRetainsColdStartFailuresOrChangedSettings() {
        let now = Date()
        let (context, valid, chart) = refreshForecastFixture(at: now)
        let routine = HealthTherapyRoutineRefreshState(generation: 1, startedAt: now,
            allEnabledKindsCommitted: false)
        var empty = RootHomeForecastPresentationState()
        XCTAssertNil(empty.displayableResult(context: context, chartState: chart,
            currentInputsAvailable: false, routineRefresh: routine, at: now))
        var presentation = RootHomeForecastPresentationState()
        presentation.accept(.init(result: valid), context: context, requestedAt: now)
        var changed = context
        changed.presentationInputSignature = "different-source-or-settings"
        XCTAssertNil(presentation.displayableResult(context: changed, chartState: chart,
            currentInputsAvailable: false, routineRefresh: routine, at: now))
        XCTAssertNil(presentation.displayableResult(context: context, chartState: chart,
            currentInputsAvailable: false, routineRefresh: routine,
            nonHealthTreatmentUnchanged: false, at: now))
        for reason in [GlucoseForecastUnavailableReason.dataUnavailable, .awaitingNextReading,
                       .missingGlucose, .staleGlucose, .ambiguousTreatmentSources, .invalidSettings] {
            var presentation = RootHomeForecastPresentationState()
            presentation.accept(.init(result: .init(points: [], referenceDate: nil, reason: reason)),
                                context: context, requestedAt: now.addingTimeInterval(0.1))
            XCTAssertEqual(presentation.displayableResult(context: context, chartState: chart,
                currentInputsAvailable: false, routineRefresh: routine,
                at: now.addingTimeInterval(0.2))?.reason, reason)
        }
    }

    func testRoutineForecastHidesWhenChartTailOrReferenceChangesDuringHeldRead() {
        let now = Date()
        let (context, valid, chart) = refreshForecastFixture(at: now)
        let routine = HealthTherapyRoutineRefreshState(generation: 1, startedAt: now,
            allEnabledKindsCommitted: false)
        var presentation = RootHomeForecastPresentationState()
        presentation.accept(.init(result: valid), context: context, requestedAt: now)
        var changed = context
        changed.therapyRevision += 1
        for invalidChart in [0, 1, 2, 3, 4] {
            var changedChart = chart
            if invalidChart == 0 { changedChart.newestBgReadingSensorID = "sensor-b" }
            if invalidChart == 1 { changedChart.newestBgReadingDate = chart.newestBgReadingDate?.addingTimeInterval(60) }
            if invalidChart == 2 { changedChart.newestBgReadingIsValidForDownstream = false }
            if invalidChart == 3 { changedChart.bgReadingValues = [166] }
            if invalidChart == 4 { changedChart.newestBgReadingDate = chart.newestBgReadingDate?.addingTimeInterval(-60) }
            XCTAssertNil(presentation.displayableResult(context: changed, chartState: changedChart,
                currentInputsAvailable: false, routineRefresh: routine, at: now))
        }
    }

    func testJointCommitHidesOldForecastUntilDelayedReplacementIsReady() {
        let now = Date()
        let (context, valid, chart) = refreshForecastFixture(at: now)
        var presentation = RootHomeForecastPresentationState()
        presentation.accept(.init(result: valid), context: context, requestedAt: now)
        var changed = context
        changed.therapyRevision += 1
        let completedRead = HealthTherapyRoutineRefreshState(generation: 1, startedAt: now,
            allEnabledKindsCommitted: true)
        XCTAssertNil(presentation.displayableResult(context: changed, chartState: chart,
            currentInputsAvailable: true, routineRefresh: completedRead, at: now))
        let replacement = GlucoseForecastResult(points: valid.points, referenceDate: valid.referenceDate,
            reason: nil, parameterSource: .manual, referenceSensorID: "sensor-a")
        presentation.accept(.init(result: replacement), context: changed, requestedAt: now)
        XCTAssertEqual(presentation.displayableResult(context: changed, chartState: chart,
            currentInputsAvailable: true, routineRefresh: completedRead, at: now)?.points,
            replacement.points)
    }

    func testChangedTherapyCurvesWaitForMatchingForecastPublication() {
        XCTAssertTrue(RootHomeTherapyChartPublication.shouldStage(
            completedRefresh: true, hasPriorSeries: true,
            priorTreatmentRevision: 4, currentTreatmentRevision: 5,
            forecastReadyRevision: 10, currentForecastRevision: 11),
            "a delayed forecast keeps the prior complete curves visible")
        XCTAssertFalse(RootHomeTherapyChartPublication.shouldStage(
            completedRefresh: true, hasPriorSeries: true,
            priorTreatmentRevision: 4, currentTreatmentRevision: 5,
            forecastReadyRevision: 11, currentForecastRevision: 11),
            "only the result for this treatment revision publishes the new curves")
        XCTAssertFalse(RootHomeTherapyChartPublication.shouldStage(
            completedRefresh: true, hasPriorSeries: true,
            priorTreatmentRevision: 4, currentTreatmentRevision: 4,
            forecastReadyRevision: 10, currentForecastRevision: 11),
            "an unchanged reread does not rebuild or stage the chart")
    }

    func testPendingCommitHoldsOnlyUntilCommitFailureOrTimeout() {
        let now = Date()
        let (context, valid, chart) = refreshForecastFixture(at: now)
        var presentation = RootHomeForecastPresentationState()
        presentation.accept(.init(result: valid), context: context, requestedAt: now)
        var changed = context
        changed.therapyRevision += 1
        let pending = HomeTreatmentCommitDisplayState(generation: 3, startedAt: now)
        XCTAssertEqual(presentation.displayableResult(context: changed, chartState: chart,
            currentInputsAvailable: false, pendingCommit: pending, at: now)?.points, valid.points)
        XCTAssertNil(presentation.displayableResult(context: changed, chartState: chart,
            currentInputsAvailable: false, at: now.addingTimeInterval(30)))
    }

    func testForecastPresentationExpiresWithoutAnotherSensorReading() {
        let reference = Date(timeIntervalSince1970: 1_800_000_000)
        let result = GlucoseForecastResult(
            points: [GlucoseForecastPoint(date: reference.addingTimeInterval(60 * 60), glucoseMgdl: 120)],
            referenceDate: reference, reason: nil, parameterSource: .manual
        )
        XCTAssertTrue(RootHomeForecastFreshness.isCurrent(referenceDate: reference,
                                                           at: reference.addingTimeInterval(5 * 60)))
        XCTAssertTrue(RootHomeForecastFreshness.isCurrent(referenceDate: reference,
                                                           at: reference.addingTimeInterval(GlucoseForecastEngine.maximumGlucoseAge)))
        XCTAssertFalse(RootHomeForecastFreshness.isCurrent(referenceDate: reference,
                                                            at: reference.addingTimeInterval(GlucoseForecastEngine.maximumGlucoseAge + 1)))
        XCTAssertFalse(RootHomeForecastFreshness.isCurrent(referenceDate: reference,
                                                            at: reference.addingTimeInterval(-1)))
        XCTAssertEqual(RootHomeForecastFreshness.presentationResult(result,
                        at: reference.addingTimeInterval(GlucoseForecastEngine.maximumGlucoseAge + 1)).reason,
                       .staleGlucose)
        XCTAssertTrue(RootHomeForecastFreshness.presentationResult(result,
                      at: reference.addingTimeInterval(GlucoseForecastEngine.maximumGlucoseAge + 1)).points.isEmpty)
        XCTAssertEqual(RootHomeForecastFreshness.presentationResult(result,
                        at: reference.addingTimeInterval(5 * 60)).points.count, 1)
    }

    func testForecastRemainsVisibleDuringCompatibleChartRefreshButNotAfterUnsafeReading() {
        let reference = Date(timeIntervalSince1970: 1_800_000_000)
        let context = forecastContext()
        let result = GlucoseForecastResult(
            points: [GlucoseForecastPoint(date: reference.addingTimeInterval(60), glucoseMgdl: 120)],
            referenceDate: reference, reason: nil, parameterSource: .manual,
            referenceSensorID: "sensor-a"
        )
        let completed = RootHomeCompletedForecast(result: result, context: context)
        var chart = GlucoseChartState.empty(startDate: reference.addingTimeInterval(-3600), endDate: reference)
        chart.newestBgReadingDate = reference.addingTimeInterval(60)
        chart.newestBgReadingSensorID = "sensor-a"
        chart.newestBgReadingIsValidForDownstream = true

        XCTAssertEqual(RootHomeForecastFreshness.displayableResult(completed, context: context,
                       chartState: chart, at: reference.addingTimeInterval(65))?.points.count, 1)
        chart.newestBgReadingDate = reference.addingTimeInterval(75)
        XCTAssertEqual(RootHomeForecastFreshness.displayableResult(completed, context: context,
                       chartState: chart, at: reference.addingTimeInterval(75))?.points.count, 1)
        chart.newestBgReadingDate = reference.addingTimeInterval(76)
        XCTAssertNil(RootHomeForecastFreshness.displayableResult(completed, context: context,
                     chartState: chart, at: reference.addingTimeInterval(76)))
        chart.newestBgReadingDate = reference.addingTimeInterval(-60)
        XCTAssertNil(RootHomeForecastFreshness.displayableResult(completed, context: context,
                     chartState: chart, at: reference.addingTimeInterval(1)))

        chart.newestBgReadingDate = reference
        chart.newestBgReadingSensorID = "sensor-b"
        XCTAssertNil(RootHomeForecastFreshness.displayableResult(completed, context: context,
                     chartState: chart, at: reference.addingTimeInterval(30)))
        chart.newestBgReadingSensorID = "sensor-a"
        chart.newestBgReadingIsValidForDownstream = false
        XCTAssertNil(RootHomeForecastFreshness.displayableResult(completed, context: context,
                     chartState: chart, at: reference.addingTimeInterval(30)))

        chart.newestBgReadingIsValidForDownstream = true
        chart.newestBgReadingSensorID = nil
        chart.newestBgReadingDate = reference.addingTimeInterval(1)
        XCTAssertEqual(RootHomeForecastFreshness.displayableResult(completed, context: context,
                       chartState: chart, at: reference.addingTimeInterval(30))?.points.count, 1)
        chart.newestBgReadingDate = reference.addingTimeInterval(2)
        XCTAssertNil(RootHomeForecastFreshness.displayableResult(completed, context: context,
                     chartState: chart, at: reference.addingTimeInterval(30)))

        chart.newestBgReadingDate = reference
        chart.newestBgReadingSensorID = "sensor-a"
        let expired = RootHomeForecastFreshness.displayableResult(completed, context: context,
                      chartState: chart, at: reference.addingTimeInterval(GlucoseForecastEngine.maximumGlucoseAge + 1))
        XCTAssertEqual(expired?.reason, .staleGlucose)
        XCTAssertTrue(expired?.points.isEmpty == true)
    }

    func testForecastContextChangeHidesCompletedEstimateWhileReplacementLoads() {
        let reference = Date(timeIntervalSince1970: 1_800_000_000)
        let context = forecastContext()
        let result = GlucoseForecastResult(
            points: [GlucoseForecastPoint(date: reference.addingTimeInterval(60), glucoseMgdl: 120)],
            referenceDate: reference, reason: nil, parameterSource: .manual,
            referenceSensorID: "sensor-a"
        )
        let completed = RootHomeCompletedForecast(result: result, context: context)
        var chart = GlucoseChartState.empty(startDate: reference.addingTimeInterval(-3600), endDate: reference)
        chart.newestBgReadingDate = reference
        chart.newestBgReadingSensorID = "sensor-a"
        chart.newestBgReadingIsValidForDownstream = true
        let now = reference.addingTimeInterval(30)

        XCTAssertNotNil(RootHomeForecastFreshness.displayableResult(completed, context: context,
                        chartState: chart, at: now))
        var changed = context
        changed.therapyRevision += 1
        XCTAssertNil(RootHomeForecastFreshness.displayableResult(completed, context: changed,
                     chartState: chart, at: now))
        changed = context
        changed.manualSensitivityMgdlPerUnit += 1
        XCTAssertNil(RootHomeForecastFreshness.displayableResult(completed, context: changed,
                     chartState: chart, at: now))
        changed = context
        changed.localTherapySourceSignature = "different-source"
        XCTAssertNil(RootHomeForecastFreshness.displayableResult(completed, context: changed,
                     chartState: chart, at: now))
        changed = context
        changed.horizonMinutes = 120
        XCTAssertNil(RootHomeForecastFreshness.displayableResult(completed, context: changed,
                     chartState: chart, at: now))
    }

    func testPlannedMealWhatIfDisappearsAtTreatmentStateChange() {
        let reference = Date(timeIntervalSince1970: 1_800_000_000)
        let context = forecastContext()
        let result = GlucoseForecastResult(
            points: [GlucoseForecastPoint(date: reference, glucoseMgdl: 120)],
            referenceDate: reference, reason: nil, parameterSource: .manual
        )
        let conditional = [GlucoseForecastPoint(date: reference.addingTimeInterval(30 * 60), glucoseMgdl: 145)]
        let completed = RootHomeCompletedForecast(result: result, context: context,
                                                  conditionalPlannedPoints: conditional)
        XCTAssertTrue(RootHomePlannedMealPresentation.mayDisplay(
            completed: completed, currentContext: context,
            currentResult: result, hasPendingTreatmentCommit: false))
        XCTAssertFalse(RootHomePlannedMealPresentation.mayDisplay(
            completed: completed, currentContext: context,
            currentResult: result, hasPendingTreatmentCommit: true),
            "Confirmation/edit/cancellation must hide the old hypothetical curve during commit")
        var changed = context
        changed.therapyRevision += 1
        XCTAssertFalse(RootHomePlannedMealPresentation.mayDisplay(
            completed: completed, currentContext: changed,
            currentResult: result, hasPendingTreatmentCommit: false),
            "The old planned UUID/state is no longer valid after a treatment revision")
        let newerReading = GlucoseForecastResult(
            points: [GlucoseForecastPoint(date: reference.addingTimeInterval(60), glucoseMgdl: 121)],
            referenceDate: reference.addingTimeInterval(60), reason: nil, parameterSource: .manual
        )
        XCTAssertFalse(RootHomePlannedMealPresentation.mayDisplay(
            completed: completed, currentContext: context,
            currentResult: newerReading, hasPendingTreatmentCommit: false))
    }

    @MainActor func testSuppressedNewSensorInvalidatesVisibleForecastProvenance() async {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let now = Date()
        let sensorA = Sensor(startDate: now.addingTimeInterval(-3600),
                             nsManagedObjectContext: core.mainManagedObjectContext)
        let sensorB = Sensor(startDate: now.addingTimeInterval(-1800),
                             nsManagedObjectContext: core.mainManagedObjectContext)
        func add(_ secondsAgo: TimeInterval, sensor: Sensor, suppressed: Bool) {
            let reading = BgReading(timeStamp: now.addingTimeInterval(-secondsAgo), sensor: sensor,
                                    calibration: nil, rawData: 110, deviceName: "Libre 2 Plus",
                                    nsManagedObjectContext: core.mainManagedObjectContext)
            reading.calculatedValue = 110
            reading.isSuppressedByFiveMinuteCadence = suppressed
        }
        add(120, sensor: sensorA, suppressed: false)
        add(60, sensor: sensorA, suppressed: true)
        XCTAssertTrue(core.saveChangesSynchronously())
        let sync = NightscoutSyncManager(coreDataManager: core, messageHandler: nil)
        let chart = GlucoseChartStateManager(coreDataManager: core, nightscoutSyncManager: sync)
        func reload() async -> GlucoseChartState {
            await withCheckedContinuation { continuation in
                chart.updateState(endDate: now.addingTimeInterval(1),
                                  startDate: now.addingTimeInterval(-3600), forceReset: true,
                                  showTreatments: false) { continuation.resume(returning: $0) }
            }
        }
        let sameSensor = await reload()
        XCTAssertEqual(sameSensor.newestBgReadingDate, now.addingTimeInterval(-120))
        XCTAssertTrue(sameSensor.newestBgReadingIsValidForDownstream)

        add(30, sensor: sensorB, suppressed: true)
        XCTAssertTrue(core.saveChangesSynchronously())
        let changedSensor = await reload()
        XCTAssertEqual(changedSensor.newestBgReadingDate, now.addingTimeInterval(-120))
        XCTAssertFalse(changedSensor.newestBgReadingIsValidForDownstream)
    }

    private func forecastContext() -> RootHomeForecastContext {
        RootHomeForecastContext(
            therapyRevision: 1,
            horizonMinutes: 60,
            manualSensitivityMgdlPerUnit: 50,
            manualCarbRatioGramsPerUnit: 10,
            insulinPeak: 75,
            carbDuration: 240,
            therapySource: 0,
            healthTherapySelectionSignature: "local",
            localTherapySourceSignature: "local-therapy",
            adjustmentEnabled: false,
            smoothingEnabled: false
        )
    }

    func testLiveChartDoesNotBecomeHistoricalWhileAppIsSuspended() {
        let openedAt = Date()
        let coordinator = GlucoseChartScrollCoordinator(
            endDate: openedAt, visibleTimeInterval: .hours(3)
        )
        let resumedAt = openedAt.addingTimeInterval(5 * 60)

        XCTAssertTrue(coordinator.isShowingCurrentTimeRange(at: resumedAt))
        XCTAssertTrue(coordinator.refreshCurrentTimeRangeIfNeeded(at: resumedAt))
        XCTAssertEqual(coordinator.endDate, resumedAt)
    }

    func testHistoricalChartWindowRemainsHistoricalUntilReset() {
        let now = Date()
        let selectedDate = now.addingTimeInterval(-5 * 60)
        let coordinator = GlucoseChartScrollCoordinator(
            endDate: selectedDate, visibleTimeInterval: .hours(3)
        )

        XCTAssertFalse(coordinator.isShowingCurrentTimeRange(at: now))
        XCTAssertFalse(coordinator.refreshCurrentTimeRangeIfNeeded(at: now))
        XCTAssertEqual(coordinator.endDate, selectedDate)
        coordinator.resetToNow()
        XCTAssertTrue(coordinator.isShowingCurrentTimeRange)
    }

    func testPenProposalShowsUsedCOBAndKeepsSourceSeparateFromDetails() {
        let estimated = PenCOBEvidence(curveGrams: 12, estimatedGrams: 5.25,
            usedGrams: 5.25, fallbackReason: nil)
        XCTAssertEqual(PenDoseCOBPresentation.proposalText(estimated),
            "COB brugt \(PenDoseDisplayFormatter.carbs(5.25)) g")
        XCTAssertEqual(PenDoseCOBPresentation.sourceText(estimated), "CGM-estimat bruges til COB.")

        let fallback = PenCOBEvidence(curveGrams: 12, estimatedGrams: nil,
            usedGrams: 12, fallbackReason: .historyGap)
        XCTAssertEqual(PenDoseCOBPresentation.proposalText(fallback),
            "COB brugt \(PenDoseDisplayFormatter.carbs(12)) g")
        XCTAssertEqual(PenDoseCOBPresentation.sourceText(fallback), "Måltidskurven bruges til COB.")
        XCTAssertEqual(PenDoseCOBPresentation.fallbackText(.historyGap), "hul i glukosehistorikken",
            "The detailed fallback reason remains available in the frozen information sheet")
    }

    func testPenCOBSourceFollowsUsedCurveWhenEstimateDoesNotReduceIt() {
        for estimate in [12.0, 20.0] {
            let evidence = PenCOBEvidence(curveGrams: 12, estimatedGrams: estimate,
                usedGrams: 12, fallbackReason: nil)
            XCTAssertEqual(PenDoseCOBPresentation.sourceText(evidence), "Måltidskurven bruges til COB.")
            XCTAssertEqual(PenDoseCOBPresentation.proposalText(evidence),
                "COB brugt \(PenDoseDisplayFormatter.carbs(12)) g")
        }
    }

    func testPenCOBPresentationDistinguishesUnknownFromKnownZero() {
        XCTAssertEqual(PenDoseCOBPresentation.proposalText(nil), "COB brugt — g")
        let zero = PenCOBEvidence(curveGrams: 12, estimatedGrams: 0,
            usedGrams: 0, fallbackReason: nil)
        XCTAssertEqual(PenDoseCOBPresentation.proposalText(zero),
            "COB brugt \(PenDoseDisplayFormatter.carbs(0)) g")
        XCTAssertEqual(PenDoseCOBPresentation.sourceText(zero), "CGM-estimat bruges til COB.")
        let oscillating = PenCOBEvidence(curveGrams: 12, estimatedGrams: nil,
            usedGrams: 12, fallbackReason: .oscillatingSignal)
        XCTAssertEqual(PenDoseCOBPresentation.sourceText(oscillating), "Måltidskurven bruges til COB.")
        XCTAssertTrue(PenDoseCOBPresentation.fallbackText(.oscillatingSignal).contains("estimat"))
        XCTAssertFalse(PenDoseCOBPresentation.proposalText(oscillating).contains("udsving"))
    }

    func testFirstLaunchDoesNotReportZeroTimeInRangeBeforeTheFirstReading() {
        var sections = RootHomeVisibilityState(showsLoop: true, showsMiniChart: true,
                                              showsStatistics: true, showsDataSource: true)
        sections.presentSensorSetup()
        XCTAssertFalse(sections.showsStatistics)
        XCTAssertFalse(sections.showsMiniChart)
        XCTAssertFalse(sections.showsDataSource)
        XCTAssertTrue(sections.showsLoop)
    }

    @MainActor func testSensorSelectionBackgroundContrastsWithNavigationTextInBothAppearances() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let background = UIColor(ConstantsUI.listBackGroundColor).resolvedColor(with: traits)
            let label = UIColor.label.resolvedColor(with: traits)
            var backgroundBrightness: CGFloat = 0
            var labelBrightness: CGFloat = 0
            XCTAssertTrue(background.getHue(nil, saturation: nil, brightness: &backgroundBrightness, alpha: nil))
            XCTAssertTrue(label.getHue(nil, saturation: nil, brightness: &labelBrightness, alpha: nil))
            XCTAssertGreaterThan(abs(backgroundBrightness - labelBrightness), 0.7)
        }
    }

    func testSensorSetupOnlyAppearsForEmptyUnconfiguredLocalSource() {
        for mask in 0..<16 {
            XCTAssertEqual(RootHomeState.canOfferSensorSetup(local: mask & 1 != 0, hasReadings: mask & 2 != 0,
                hasSensor: mask & 4 != 0, configured: mask & 8 != 0), mask == 1)
        }
    }

    func testHistoricalWindowInThreeYearsOfFiveMinuteReadings() {
        let start = Date(timeIntervalSince1970: 1_600_000_000)
        let dates = (0..<(365 * 3 * 288)).map { start.addingTimeInterval(Double($0) * 300) }
        let values = Array(repeating: 108.0, count: dates.count)
        let end = dates[200_000].addingTimeInterval(21)
        let last = RootHomeGlucoseState.latestVisible(dates: dates, values: values,
            start: end.addingTimeInterval(-3600), end: end)
        XCTAssertEqual(last?.date, dates[200_000])
    }

    func testEmptyHistoricalWindowCannotShowCurrentGlucose() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let end = start.addingTimeInterval(3600)
        let dates = [start.addingTimeInterval(-1), end.addingTimeInterval(1), end, start]
        XCTAssertNil(RootHomeGlucoseState.latestVisible(dates: dates, values: [148, 129, .nan, 0], start: start, end: end))
        XCTAssertNil(RootHomeGlucoseState.latestVisible(dates: dates, values: [147, 130], start: start, end: end))
        XCTAssertEqual(RootHomeGlucoseState.latestVisible(dates: dates, values: [148, 129, 110, 125], start: start, end: end)?.valueInMgDl, 110)
        XCTAssertNil(RootHomeGlucoseState.emptyPeriod.currentReading)
        XCTAssertEqual(RootHomeGlucoseState.emptyPeriod.statusMessage, "Ingen målinger i perioden")
        XCTAssertTrue(RootHomeGlucoseState.isStale(end, now: start))
    }

    func testHomeCalculatorShortcutRequiresConsistentLocalOwnerAndLocalMetricSources() throws {
        let suite = "HomeCalculatorShortcut-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let local = DataFlowPolicy(isMaster: true, followerDataSource: .careLink,
            therapyDataSourceSelection: .none, nightscoutEnabled: true,
            masterUploadsGlucoseToNightscout: false,
            followerUploadsGlucoseToNightscout: false, nightscoutFollowType: .none)
        let remote = DataFlowPolicy(isMaster: true, followerDataSource: .careLink,
            therapyDataSourceSelection: .nightscout, nightscoutEnabled: true,
            masterUploadsGlucoseToNightscout: false,
            followerUploadsGlucoseToNightscout: false, nightscoutFollowType: .none)
        let boundary = TreatmentSourceCutover(cutoff: Date(),
            insulinSourceBundleID: "insulin.source", carbohydrateSourceBundleID: "carb.source")
        func visible(_ policy: DataFlowPolicy, _ iob: TherapyMetricSource? = nil,
                     _ cob: TherapyMetricSource? = nil, historical: Bool = false,
                     localInputsComplete: Bool = true,
                     cutover: TreatmentSourceCutover? = boundary) -> Bool {
            RootHomeCalculatorShortcutPolicy.isVisible(policy: policy, cutover: cutover,
                iobSource: iob, cobSource: cob, isHistorical: historical,
                localInputsComplete: localInputsComplete, defaults: defaults)
        }
        XCTAssertTrue(visible(local), "No CGM or metric value must not hide local calculator")
        XCTAssertTrue(visible(local, .local, .local))
        XCTAssertFalse(visible(local, .nightscout, .local), "Unavailable external IOB still blocks")
        XCTAssertFalse(visible(local, .local, .careLink), "Unavailable external COB still blocks")
        XCTAssertFalse(visible(remote, .local, .local))
        XCTAssertFalse(visible(local, .local, .local, historical: true))
        XCTAssertFalse(visible(local, localInputsComplete: false))
        XCTAssertFalse(visible(local, cutover: nil))
        defaults.set(true, forKey: TreatmentSourceCutover.restoreRequiresSourceSetupKey)
        XCTAssertFalse(visible(local))
        defaults.removeObject(forKey: TreatmentSourceCutover.restoreRequiresSourceSetupKey)
        defaults.set(Data("corrupted".utf8), forKey: TreatmentSourceCutover.defaultsKey)
        XCTAssertFalse(visible(local))
    }

    @MainActor
    func testIconCalculatorOpensWithoutWaitingForHomeMetricVisibility() throws {
        let suite = "IconCalculatorReadiness-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let local = DataFlowPolicy(isMaster: true, followerDataSource: .careLink,
            therapyDataSourceSelection: .none, nightscoutEnabled: true,
            masterUploadsGlucoseToNightscout: false,
            followerUploadsGlucoseToNightscout: false, nightscoutFollowType: .none)
        let boundary = TreatmentSourceCutover(cutoff: Date(),
            insulinSourceBundleID: "insulin.source", carbohydrateSourceBundleID: "carb.source")

        // A foreground refresh can temporarily hide Home's button while its metric inputs
        // are incomplete. The calculator's own dose snapshot still rejects incomplete data.
        XCTAssertFalse(RootHomeCalculatorShortcutPolicy.isVisible(policy: local,
            cutover: boundary, iobSource: nil, cobSource: nil,
            isHistorical: false, localInputsComplete: false, defaults: defaults))
        let ready = RootHomeCalculatorQuickActionPresentation.isReady(policy: local,
            cutover: boundary, sceneIsActive: true, allowsPresentation: true,
            showsExpandedChart: false, usesNightLayout: false, defaults: defaults)
        XCTAssertTrue(ready)

        let root = RootTabStateModel()
        root.requestPenCalculatorQuickAction()
        root.requestPenCalculatorQuickAction()
        var presentations = 0
        RootHomeCalculatorQuickActionPresentation.open(request: root.penCalculatorQuickActionRequest,
            isReady: ready, isAlreadyPresented: false, isVisible: false,
            present: { presentations += 1 }, consume: { root.consumePenCalculatorQuickAction($0) })
        XCTAssertEqual(presentations, 1)
        XCTAssertNotNil(root.penCalculatorQuickActionRequest)
        RootHomeCalculatorQuickActionPresentation.open(request: root.penCalculatorQuickActionRequest,
            isReady: ready, isAlreadyPresented: true, isVisible: true,
            present: { presentations += 1 }, consume: { root.consumePenCalculatorQuickAction($0) })
        XCTAssertNil(root.penCalculatorQuickActionRequest)

        // A repeated icon tap must leave the existing sheet and its inputs alone.
        root.requestPenCalculatorQuickAction()
        RootHomeCalculatorQuickActionPresentation.open(request: root.penCalculatorQuickActionRequest,
            isReady: ready, isAlreadyPresented: true, isVisible: true,
            present: { presentations += 1 }, consume: { root.consumePenCalculatorQuickAction($0) })
        XCTAssertEqual(presentations, 1)
        XCTAssertNil(root.penCalculatorQuickActionRequest)
    }

    @MainActor
    func testIconCalculatorWaitsOnlyForSourceAndPresentationReadiness() throws {
        let suite = "IconCalculatorGates-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let local = DataFlowPolicy(isMaster: true, followerDataSource: .careLink,
            therapyDataSourceSelection: .none, nightscoutEnabled: true,
            masterUploadsGlucoseToNightscout: false,
            followerUploadsGlucoseToNightscout: false, nightscoutFollowType: .none)
        let remote = DataFlowPolicy(isMaster: true, followerDataSource: .careLink,
            therapyDataSourceSelection: .nightscout, nightscoutEnabled: true,
            masterUploadsGlucoseToNightscout: false,
            followerUploadsGlucoseToNightscout: false, nightscoutFollowType: .none)
        let boundary = TreatmentSourceCutover(cutoff: Date(),
            insulinSourceBundleID: "insulin.source", carbohydrateSourceBundleID: "carb.source")
        func ready(_ policy: DataFlowPolicy = local, cutover: TreatmentSourceCutover? = boundary,
                   active: Bool = true, allows: Bool = true, expanded: Bool = false,
                   night: Bool = false) -> Bool {
            RootHomeCalculatorQuickActionPresentation.isReady(policy: policy, cutover: cutover,
                sceneIsActive: active, allowsPresentation: allows,
                showsExpandedChart: expanded, usesNightLayout: night, defaults: defaults)
        }
        XCTAssertFalse(ready(remote))
        XCTAssertFalse(ready(cutover: nil))
        XCTAssertFalse(ready(active: false))
        XCTAssertFalse(ready(allows: false))
        XCTAssertFalse(ready(expanded: true))
        XCTAssertFalse(ready(night: true))

        // A cold-start request remains pending until the scene is active and can present.
        let root = RootTabStateModel()
        root.requestPenCalculatorQuickAction()
        let request = try XCTUnwrap(root.penCalculatorQuickActionRequest)
        var presentations = 0
        RootHomeCalculatorQuickActionPresentation.open(request: request,
            isReady: ready(active: false), isAlreadyPresented: false, isVisible: false,
            present: { presentations += 1 }, consume: { root.consumePenCalculatorQuickAction($0) })
        XCTAssertEqual(root.penCalculatorQuickActionRequest, request)
        RootHomeCalculatorQuickActionPresentation.open(request: root.penCalculatorQuickActionRequest,
            isReady: ready(), isAlreadyPresented: false, isVisible: false,
            present: { presentations += 1 }, consume: { root.consumePenCalculatorQuickAction($0) })
        XCTAssertEqual(presentations, 1)
        XCTAssertEqual(root.penCalculatorQuickActionRequest, request)
        RootHomeCalculatorQuickActionPresentation.open(request: root.penCalculatorQuickActionRequest,
            isReady: ready(), isAlreadyPresented: true, isVisible: true,
            present: { presentations += 1 }, consume: { root.consumePenCalculatorQuickAction($0) })
        XCTAssertEqual(presentations, 1)
        XCTAssertNil(root.penCalculatorQuickActionRequest)
    }

    func testPenCartridgeEntryRequiresARealAmountAndHandlesDanishDecimals() {
        for invalid in ["", " ", "NaN", "-1", "inf", "301", "12,3.4", "2 E", "1e2"] {
            XCTAssertNil(PenCartridgeDisplay.units(invalid, minimum: 0), invalid)
        }
        XCTAssertEqual(PenCartridgeDisplay.units("0", minimum: 0), 0)
        XCTAssertEqual(PenCartridgeDisplay.units(" 12,5 ", minimum: 0), 12.5)
        XCTAssertEqual(PenCartridgeDisplay.units("300", minimum: 0), 300)
        XCTAssertNil(PenCartridgeDisplay.units("0", minimum: 1))
        XCTAssertEqual(PenCartridgeDisplay.units("1", minimum: 1), 1)
    }

    func testPenCartridgeDistinguishesZeroUnknownAndNegativeInventory() {
        XCTAssertEqual(PenCartridgeDisplay.balance(0), "ca. 0 E tilbage")
        XCTAssertEqual(PenCartridgeDisplay.balance(21.5), "ca. 21,5 E tilbage")
        XCTAssertEqual(PenCartridgeDisplay.balance(-1), "Tjek restmængden")
        XCTAssertEqual(PenCartridgeDisplay.balance(nil), "Restmængde ukendt")
    }

    @MainActor
    func testPenCartridgeHomeRowAdaptsToWidthAndAccessibilitySizes() throws {
        let cases: [(name: String, remaining: Double?, low: Bool, history: Bool,
                     width: CGFloat, size: DynamicTypeSize)] = [
            ("normal", 274.5, false, false, 320, .large),
            ("low", 12, true, false, 320, .large),
            ("unknown", nil, false, false, 320, .large),
            ("historical", 274.5, false, true, 768, .large),
            ("check-count-large-text", -1, true, false, 320, .accessibility3),
        ]
        for example in cases {
            let content = PenCartridgeHomeRow(remaining: example.remaining, isLow: example.low,
                isHistorical: example.history, baselineID: nil, openDetails: {}, replace: { _ in true })
                .frame(width: example.width)
                .environment(\.dynamicTypeSize, example.size)
                .environment(\.colorScheme, .dark)
            let host = UIHostingController(rootView: content)
            let size = host.sizeThatFits(in: CGSize(width: example.width, height: 600))
            XCTAssertEqual(size.width, example.width, accuracy: 1)
            if example.size.isAccessibilitySize {
                XCTAssertGreaterThanOrEqual(size.height, 88, "Allow separate lines for both controls")
            } else {
                XCTAssertEqual(size.height, 44, accuracy: 1, "Keep the \(example.name) Home row compact")
            }
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
            attachment.name = "Synthetic Home cartridge \(example.name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor func testDiscreetAndOverlappingPausesFitCompactWidth() throws {
        let start = Date()
        let pauses: [RootHomeAlarmPause] = [
            .init(scope: .all, until: start.addingTimeInterval(600)),
            .init(scope: .selective, until: start.addingTimeInterval(1200))
        ]
        for size in [DynamicTypeSize.large, .accessibility2] {
            let content = VStack(alignment: .leading, spacing: 16) {
                DiscreetAlertStatusView(controls: true)
                RootHomeAlarmPauseStatusView(pauses: pauses, openSnooze: {})
            }
            .padding(16).frame(width: 320)
            .background(Color.black)
            .environment(\.dynamicTypeSize, size)
            .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage)
            XCTAssertEqual(image.size.width, 320, accuracy: 1)
            let attachment = XCTAttachment(image: image)
            attachment.name = "Synthetic discreet \(size)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testHomeAlarmPauseShowsOnlyActualPausedKindsAndRevealsTheirLaterExpiry() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let low = RootHomeAlarmPause(scope: .individual(.low), until: start.addingTimeInterval(1200))
        let high = RootHomeAlarmPause(scope: .individual(.high), until: start.addingTimeInterval(300))
        let all = RootHomeAlarmPause(scope: .all, until: start.addingTimeInterval(60))
        let group = RootHomeAlarmPause(scope: .selective, until: start.addingTimeInterval(600))
        let pauses = [all, low, high, group]
        XCTAssertEqual(RootHomeAlarmPause.visible(pauses, at: start), [all])
        XCTAssertEqual(RootHomeAlarmPause.summary(pauses, at: start), [all, low, group])
        XCTAssertEqual(RootHomeAlarmPause.summary(pauses, at: all.until), [low, group])
        XCTAssertEqual(RootHomeAlarmPause.summary(pauses, at: group.until), [low])
        XCTAssertEqual(RootHomeAlarmPause.visible(pauses, at: all.until), [low, group])
        XCTAssertEqual(RootHomeAlarmPause.visible(pauses, at: group.until), [low])
        XCTAssertEqual(RootHomeAlarmPause.visible(pauses, at: low.until), [])
        let longerHigh = RootHomeAlarmPause(scope: .individual(.high), until: low.until)
        XCTAssertEqual(RootHomeAlarmPause.visible([longerHigh, group], at: start), [longerHigh, group])
    }

    @MainActor
    func testHomeFoodPhotoAndCalculatorKeepDistinctTouchTargetsAtLargeTextSizes() {
        let actions = RootHomeEntryActions(openCalculator: {}, openFoodCamera: {}, openMeals: {}, openInsulin: {})
        for textSize in [DynamicTypeSize.large, .accessibility3] {
            let host = UIHostingController(rootView: actions.frame(width: 320)
                .environment(\.dynamicTypeSize, textSize))
            let size = host.sizeThatFits(in: CGSize(width: 320, height: 800))
            XCTAssertEqual(size.width, 320, accuracy: 1)
            if textSize.isAccessibilitySize {
                XCTAssertGreaterThanOrEqual(size.height, 132)
            } else {
                XCTAssertEqual(size.height, 44, accuracy: 1)
            }
        }
    }

    @MainActor
    func testHomeEstimateKeepsThreeActionsAndHasItsOwnTouchTarget() throws {
        for scheme in [ColorScheme.light, .dark] {
            for size in [DynamicTypeSize.large, .accessibility3] {
                func row(_ grams: Int?) -> some View {
                    RootHomeEntryButtons(openCalculator: { XCTFail("Unrequested calculator") },
                        openFoodCamera: { XCTFail("Unrequested camera") },
                        openMeals: { XCTFail("Unrequested meals") }, openInsulin: {},
                        estimateGrams: grams)
                        .padding(8)
                        .frame(width: 320)
                        .background(ConstantsAppColors.background)
                        .environment(\.dynamicTypeSize, size)
                        .environment(\.colorScheme, scheme)
                }
                let normal = ImageRenderer(content: row(nil))
                let estimate = ImageRenderer(content: row(10))
                let image = try XCTUnwrap(estimate.uiImage)
                let baseline = try XCTUnwrap(normal.uiImage)
                XCTAssertEqual(image.size.width, 320, accuracy: 1)
                XCTAssertGreaterThanOrEqual(image.size.height - baseline.size.height, 44)
                XCTAssertGreaterThanOrEqual(baseline.size.height, size.isAccessibilitySize ? 148 : 60)
                let attachment = XCTAttachment(image: image)
                attachment.name = "Home actions and separate synthetic estimate \(scheme) \(size)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    @MainActor
    func testPhoneLocalSummaryKeepsMetricTargetsSeparateAndStacksForLargeText() {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        var state = RootHomeLoopState()
        state.showsAIDStatus = false
        let metric = TherapyMetricState(amount: 2, source: .local, referenceDate: .now)
        state.therapyMetrics = TherapyMetricsSnapshot(iob: metric, cob: metric)
        state.iob = RootHomeMetricState(title: "IOB", value: "2 E")
        state.cob = RootHomeMetricState(title: "COB", value: "2 g")
        func height(_ type: DynamicTypeSize) -> CGFloat {
            let host = UIHostingController(rootView: RootHomeLoopView(state: state, actions: RootHomeActions())
                .environment(\.dynamicTypeSize, type).frame(width: 320))
            let size = host.sizeThatFits(in: CGSize(width: 320, height: 800))
            XCTAssertEqual(size.width, 320, accuracy: 1)
            return size.height
        }
        XCTAssertGreaterThanOrEqual(height(.large), 44)
        XCTAssertGreaterThanOrEqual(height(.accessibility3), 88)
    }

    @MainActor
    func testTabletCalculatorAndCameraHaveIndependentActionsWithoutLongPress() {
        var events = [String]()
        let row = RootHomeLoopView(state: RootHomeLoopState(),
            actions: RootHomeActions(toolbarLongPressActivated: { events.append("haptic") }),
            showsCalculatorShortcut: true, onBolusCalculator: { events.append("calculator") },
            onFoodCamera: { events.append("camera") })

        row.onBolusCalculator()
        XCTAssertEqual(events, ["calculator"])
        row.onFoodCamera?()
        XCTAssertEqual(events, ["calculator", "camera"])
        let host = UIHostingController(rootView: row)
        XCTAssertEqual(host.sizeThatFits(in: CGSize(width: 320, height: 240)).height, 44, accuracy: 0.5)
    }

    @MainActor
    func testHomeCalculatorShortcutReservesFullTouchHeightAtAllTextSizes() {
        var state = RootHomeLoopState()
        state.showsIOB = true
        state.showsCOB = true
        let host = UIHostingController(rootView: RootHomeLoopView(state: state,
            actions: RootHomeActions(), showsCalculatorShortcut: true))
        XCTAssertEqual(host.sizeThatFits(in: CGSize(width: 320, height: 240)).height,
            44, accuracy: 0.5)
        let accessibleHost = UIHostingController(rootView: RootHomeLoopView(
            state: state, actions: RootHomeActions(), showsCalculatorShortcut: true)
            .environment(\.dynamicTypeSize, .accessibility3))
        XCTAssertGreaterThanOrEqual(accessibleHost.sizeThatFits(in:
            CGSize(width: 320, height: 240)).height, 44)
    }

    @MainActor
    func testTherapyStripKeepsCompactHeightWhenHomeHasExtraVerticalSpace() {
        let host = UIHostingController(rootView: RootHomeLoopView(
            state: RootHomeLoopState(), actions: RootHomeActions()
        ))

        let size = host.sizeThatFits(in: CGSize(width: 320, height: 240))

        XCTAssertEqual(size.height, 34, accuracy: 0.5)
    }

    @MainActor
    func testLastCalculatedTherapyCaptionDoesNotResizeChartStrip() {
        var state = RootHomeLoopState()
        let calculatedAt = Date(timeIntervalSince1970: 1_800_000_000)
        state.iob = RootHomeMetricState(title: "IOB", value: "1.2 U",
            lastCalculatedAt: calculatedAt)
        state.cob = RootHomeMetricState(title: "COB", value: "12 g",
            lastCalculatedAt: calculatedAt)
        let host = UIHostingController(rootView: RootHomeLoopView(state: state,
            actions: RootHomeActions()))

        XCTAssertEqual(host.sizeThatFits(in: CGSize(width: 320, height: 240)).height,
            34, accuracy: 0.5)
    }

    func testIPadLayoutClassRespondsToWindowWidth() {
        XCTAssertEqual(IPadLayoutClass.resolve(isPad: false, width: 1_366, usesAccessibilityText: false), .compact)
        XCTAssertEqual(IPadLayoutClass.resolve(isPad: true, width: 500, usesAccessibilityText: false), .compact)
        XCTAssertEqual(IPadLayoutClass.resolve(isPad: true, width: 744, usesAccessibilityText: false), .regular)
        XCTAssertEqual(IPadLayoutClass.resolve(isPad: true, width: 1_024, usesAccessibilityText: false), .wide)
    }

    func testIPadLayoutClassUsesCompactCompositionForAccessibilityText() {
        XCTAssertEqual(IPadLayoutClass.resolve(isPad: true, width: 1_366, usesAccessibilityText: true), .compact)
    }

    func testIPadOrientationPolicyAllowsAllTabsToRotate() {
        XCTAssertEqual(
            RootOrientationPolicy.supportedOrientations(isPad: true, isHome: false, allowsHomeRotation: false),
            .all
        )
        XCTAssertEqual(
            RootOrientationPolicy.supportedOrientations(isPad: false, isHome: false, allowsHomeRotation: true),
            .portrait
        )
    }

    func testChartRangesStepShorterWithoutWrapping() {
        XCTAssertNil(RootHomeChartRange.threeHours.nextShorterRange)
        XCTAssertEqual(RootHomeChartRange.fiveHours.nextShorterRange, .threeHours)
        XCTAssertEqual(RootHomeChartRange.eightHours.nextShorterRange, .fiveHours)
        XCTAssertEqual(RootHomeChartRange.twelveHours.nextShorterRange, .eightHours)
        XCTAssertEqual(RootHomeChartRange.twentyFourHours.nextShorterRange, .twelveHours)
    }

    func testChartRangesStepLongerWithoutWrapping() {
        XCTAssertEqual(RootHomeChartRange.threeHours.nextLongerRange, .fiveHours)
        XCTAssertEqual(RootHomeChartRange.fiveHours.nextLongerRange, .eightHours)
        XCTAssertEqual(RootHomeChartRange.eightHours.nextLongerRange, .twelveHours)
        XCTAssertEqual(RootHomeChartRange.twelveHours.nextLongerRange, .twentyFourHours)
        XCTAssertNil(RootHomeChartRange.twentyFourHours.nextLongerRange)
    }

    func testStatisticsPeriodOptionsUseFullLocalizedLabels() {
        XCTAssertEqual(RootHomeStatisticsPeriod.options, [0, 1, 7, 30, 90])
        XCTAssertEqual(RootHomeStatisticsPeriod.title(for: 0), Texts_Common.today)
        XCTAssertEqual(RootHomeStatisticsPeriod.title(for: 1), "1 \(Texts_Common.day)")
        XCTAssertEqual(RootHomeStatisticsPeriod.title(for: 7), "7 \(Texts_Common.days)")
        XCTAssertEqual(RootHomeStatisticsPeriod.title(for: 30), "30 \(Texts_Common.days)")
        XCTAssertEqual(RootHomeStatisticsPeriod.title(for: 90), "90 \(Texts_Common.days)")
    }

    func testCareLinkSensorIndicatorUsesHomeLifetimeThresholds() {
        let expired = ConstantsHomeView.careLinkSensorIndicator(remainingMinutes: 0)
        let urgent = ConstantsHomeView.careLinkSensorIndicator(
            remainingMinutes: Int(ConstantsHomeView.sensorProgressViewUrgentInMinutes)
        )
        let warning = ConstantsHomeView.careLinkSensorIndicator(
            remainingMinutes: Int(ConstantsHomeView.sensorProgressViewWarningInMinutes)
        )
        let normal = ConstantsHomeView.careLinkSensorIndicator(
            remainingMinutes: Int(ConstantsHomeView.sensorProgressViewWarningInMinutes) + 1
        )

        XCTAssertEqual(expired.systemImage, "sensor.tag.radiowaves.forward.fill")
        XCTAssertEqual(urgent.systemImage, expired.systemImage)
        XCTAssertEqual(warning.systemImage, expired.systemImage)
        XCTAssertEqual(normal.systemImage, expired.systemImage)
        XCTAssertEqual(expired.color, ConstantsAppColors.sensorExpired)
        XCTAssertEqual(urgent.color, ConstantsAppColors.sensorUrgent)
        XCTAssertEqual(warning.color, ConstantsAppColors.sensorWarning)
        XCTAssertEqual(normal.color, .green)
    }

    func testBatteryIndicatorMatchesLoopStatusBuckets() {
        XCTAssertNil(ConstantsHomeView.batteryIndicator(percent: nil))
        XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 10)?.color, ConstantsAppColors.urgent)
        XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 11)?.color, ConstantsAppColors.warning)
        XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 26)?.color, ConstantsAppColors.secondaryText)
        XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 66)?.color, ConstantsAppColors.secondaryText)
        XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 91)?.color, ConstantsAppColors.secondaryText)

        if #available(iOS 17.0, *) {
            XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 10)?.systemImage, "battery.0percent")
            XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 11)?.systemImage, "battery.25percent")
            XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 26)?.systemImage, "battery.50percent")
            XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 66)?.systemImage, "battery.75percent")
            XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 91)?.systemImage, "battery.100percent")
        }
    }

    @MainActor
    func testHistoricalCacheCompletionDoesNotChaseNowEvenWithEmptyHistory() async throws {
        let driver = HistoricalCacheDriver()
        let cache = driver.makeCache()
        cache.prepare(around: driver.now.addingTimeInterval(-300), visibleTimeInterval: .hours(3))

        // Exercise the original failure path: the buffered end is capped at "now", and time
        // advances while the real Core Data fetch is outstanding. No new request is made.
        driver.now.addTimeInterval(1)
        try driver.runNextLoad()
        await drainHistoricalCacheCompletions()

        XCTAssertEqual(cache.revision, 1)
        XCTAssertEqual(driver.clockReads, 1)
        XCTAssertEqual(driver.pendingLoads.count, 0, "Completion must not enqueue a newer tail")
        driver.now.addTimeInterval(.hours(24))
        await drainHistoricalCacheCompletions()
        XCTAssertEqual(cache.revision, 1)
        XCTAssertEqual(driver.pendingLoads.count, 0)
    }

    @MainActor
    func testHistoricalCacheCoalescesRequestsAndFinishesBothEdgesWithoutMovingNow() async throws {
        let driver = HistoricalCacheDriver()
        let cache = driver.makeCache()
        let center = driver.now.addingTimeInterval(-300)
        cache.prepare(around: center, visibleTimeInterval: .hours(3))
        // Only the latest pending request matters; it expands both ends of the first load.
        driver.now.addTimeInterval(10)
        cache.prepare(around: center, visibleTimeInterval: .hours(5))
        driver.now.addTimeInterval(10)
        cache.prepare(around: center, visibleTimeInterval: .hours(6))
        XCTAssertEqual(driver.pendingLoads.count, 1)

        for expectedRevision in 1 ... 3 {
            driver.now.addTimeInterval(60)
            try driver.runNextLoad()
            await drainHistoricalCacheCompletions()
            XCTAssertEqual(cache.revision, expectedRevision)
            XCTAssertEqual(driver.pendingLoads.count, expectedRevision < 3 ? 1 : 0)
        }
        XCTAssertEqual(driver.clockReads, 3, "Only external requests may read the clock")
    }

    @MainActor
    func testHistoricalCacheLaterExplicitRequestCanLoadNewStatusAndSiteChange() async throws {
        let driver = HistoricalCacheDriver()
        let initialNow = driver.now
        let center = initialNow.addingTimeInterval(-300)
        let oldSite = center.addingTimeInterval(-.hours(24))
        try driver.storeSiteChange(at: oldSite)
        try await driver.storeStatus(at: center, reservoir: 80)
        let cache = driver.makeCache()
        cache.prepare(around: center, visibleTimeInterval: .hours(3))
        try driver.runNextLoad()
        await drainHistoricalCacheCompletions()
        XCTAssertEqual(cache.selection(at: center).deviceStatus?.pumpReservoir, 80)
        XCTAssertEqual(cache.selection(at: center).siteChangeDate, oldSite)

        driver.now.addTimeInterval(60)
        let newSite = initialNow.addingTimeInterval(30)
        try driver.storeSiteChange(at: newSite)
        try await driver.storeStatus(at: driver.now, reservoir: 79)
        XCTAssertEqual(driver.pendingLoads.count, 0, "Database changes alone do not start a loop")
        cache.prepare(around: center, visibleTimeInterval: .hours(3))
        driver.now.addTimeInterval(10)
        try driver.runNextLoad()
        await drainHistoricalCacheCompletions()

        let selection = cache.selection(at: initialNow.addingTimeInterval(60))
        XCTAssertEqual(selection.deviceStatus?.pumpReservoir, 79)
        XCTAssertEqual(selection.siteChangeDate, newSite)
        XCTAssertEqual(cache.selection(at: center).deviceStatus?.pumpReservoir, 80)
        XCTAssertEqual(cache.revision, 2)
        XCTAssertEqual(driver.pendingLoads.count, 0)
    }

    @MainActor
    func testHistoricalCacheNavigationBackAndForwardPreservesStoredSelections() async throws {
        let driver = HistoricalCacheDriver()
        let earlier = driver.now.addingTimeInterval(-.hours(8))
        let later = driver.now.addingTimeInterval(-.hours(1))
        try await driver.storeStatus(at: earlier, reservoir: 90)
        try await driver.storeStatus(at: later, reservoir: 80)
        let cache = driver.makeCache()

        for (index, point) in [(later, 80.0), (earlier, 90.0), (later, 80.0)].enumerated() {
            cache.prepare(around: point.0, visibleTimeInterval: .hours(3))
            try driver.runNextLoad()
            await drainHistoricalCacheCompletions()
            XCTAssertEqual(cache.selection(at: point.0).deviceStatus?.pumpReservoir, point.1)
            XCTAssertEqual(cache.revision, index + 1)
            XCTAssertEqual(driver.pendingLoads.count, 0)
        }
    }

    @MainActor
    func testHistoricalCacheCoveredHistoricalRangeDoesNotReloadAsClockAdvances() async throws {
        let driver = HistoricalCacheDriver()
        let cache = driver.makeCache()
        let center = driver.now.addingTimeInterval(-.hours(8))
        cache.prepare(around: center, visibleTimeInterval: .hours(3))
        try driver.runNextLoad()
        await drainHistoricalCacheCompletions()

        driver.now.addTimeInterval(.hours(1))
        cache.prepare(around: center, visibleTimeInterval: .hours(3))
        // A smaller, nested request is covered too, including a negative chart interval.
        cache.prepare(around: center, visibleTimeInterval: -.hours(1))
        XCTAssertEqual(cache.revision, 1)
        XCTAssertEqual(driver.pendingLoads.count, 0)
    }

    @MainActor
    func testHistoricalCacheResetRejectsQueuedCompletionWithoutDisturbingNewLoad() async throws {
        let driver = HistoricalCacheDriver()
        let cache = driver.makeCache()
        let oldCenter = driver.now.addingTimeInterval(-.hours(8))
        let newCenter = driver.now.addingTimeInterval(-300)
        try await driver.storeStatus(at: newCenter, reservoir: 70)
        cache.prepare(around: oldCenter, visibleTimeInterval: .hours(3))
        try driver.runNextLoad() // Real fetch finished; its main-queue completion has not run.
        cache.reset()
        cache.prepare(around: newCenter, visibleTimeInterval: .hours(3))
        await drainHistoricalCacheCompletions()

        XCTAssertEqual(cache.revision, 1, "The old completion must not publish")
        XCTAssertEqual(driver.pendingLoads.count, 1)
        cache.prepare(around: newCenter, visibleTimeInterval: .hours(3))
        XCTAssertEqual(driver.pendingLoads.count, 1, "The new load must still be marked in-flight")
        driver.now.addTimeInterval(60)
        try driver.runNextLoad()
        await drainHistoricalCacheCompletions()
        XCTAssertEqual(cache.revision, 2)
        XCTAssertEqual(driver.pendingLoads.count, 0)
        XCTAssertEqual(cache.selection(at: newCenter).deviceStatus?.pumpReservoir, 70)
    }

    @MainActor
    func testHistoricalCacheBackfillResetReloadsSameRangeFromPersistentHistory() async throws {
        let driver = HistoricalCacheDriver()
        let center = driver.now.addingTimeInterval(-.hours(8))
        let cache = driver.makeCache()
        cache.prepare(around: center, visibleTimeInterval: .hours(3))
        try driver.runNextLoad()
        await drainHistoricalCacheCompletions()
        XCTAssertNil(cache.selection(at: center).deviceStatus)

        // Use the same reset/prepare sequence as RootHomeView's historical-data notifications.
        let site = center.addingTimeInterval(-60)
        try driver.storeSiteChange(at: site)
        try await driver.storeStatus(at: center, reservoir: 60)
        cache.reset()
        cache.prepare(around: center, visibleTimeInterval: .hours(3))
        try driver.runNextLoad()
        await drainHistoricalCacheCompletions()
        XCTAssertEqual(cache.selection(at: center).deviceStatus?.pumpReservoir, 60)
        XCTAssertEqual(cache.selection(at: center).siteChangeDate, site)
        XCTAssertEqual(cache.revision, 3)
        XCTAssertEqual(driver.pendingLoads.count, 0)
    }

    @MainActor
    func testHistoricalCacheCleanupInvalidatesOutstandingLoadWithoutStartingAnother() async throws {
        let driver = HistoricalCacheDriver()
        let cache = driver.makeCache()
        cache.prepare(around: driver.now.addingTimeInterval(-300), visibleTimeInterval: .hours(3))
        // The test scheduler deliberately delivers even cancelled work to exercise generation
        // rejection, as with a real OperationQueue job already running when cleanup occurs.
        cache.cleanUpMemory()
        try driver.runNextLoad()
        await drainHistoricalCacheCompletions()
        XCTAssertEqual(cache.revision, 1)
        XCTAssertEqual(driver.pendingLoads.count, 0)
    }

    @MainActor
    private func drainHistoricalCacheCompletions() async {
        // FIFO barrier after the production DispatchQueue.main.async completion, not a sleep.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

/// Drives the actual Home view and its real PenDoseCalculatorScreen sheet through SwiftUI.
/// Only source data, scene environment, and the enclosing navigation gate are controlled.
@MainActor
private final class HostedHomeCalculatorHarness {
    let root = RootTabStateModel()
    let quickActions = QuickActionsManager()
    let inputs: HostedHomeCalculatorInputs
    let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
    let homeState = RootHomeStateModel()
    let sensorHealth: SensorHealthIssueManager
    let nightscout: NightscoutSyncManager
    let miniChartQueue: OperationQueue?
    let miniChart: GlucoseChartStateManager?
    private(set) var consumedRequests: [UUID] = []
    private(set) var notificationAcknowledgements = 0
    var onConsumption: ((UUID) -> Void)?
    private(set) var host: UIViewController?
    private var window: UIWindow?
    private weak var previousKeyWindow: UIWindow?
    private let savedDefaults: [(String, Any?)]
    private let sensorDefaults: UserDefaults
    private let sensorSuite = "HostedHomeCalculator.\(UUID().uuidString)"

    init(scenePhase: ScenePhase = .active, allowsPresentation: Bool = true,
         controlsMiniChart: Bool = false, attachRootImmediately: Bool = true) throws {
        inputs = HostedHomeCalculatorInputs(scenePhase: scenePhase,
                                            allowsPresentation: allowsPresentation)
        let defaults = UserDefaults.standard
        let keys = [UserDefaults.Key.isMaster.rawValue,
                    UserDefaults.Key.followerDataSourceType.rawValue,
                    UserDefaults.Key.therapyDataSourceType.rawValue,
                    UserDefaults.Key.nightscoutEnabled.rawValue,
                    UserDefaults.Key.nightscoutUrl.rawValue,
                    UserDefaults.Key.glucoseForecastHorizonMinutes.rawValue,
                    UserDefaults.Key.showMiniChart.rawValue,
                    UserDefaults.Key.miniChartHoursToShow.rawValue,
                    TreatmentSourceCutover.defaultsKey,
                    TreatmentSourceCutover.restoreRequiresSourceSetupKey]
        savedDefaults = keys.map { ($0, defaults.object(forKey: $0)) }
        sensorDefaults = UserDefaults(suiteName: sensorSuite)!
        sensorHealth = SensorHealthIssueManager(userDefaults: sensorDefaults)
        nightscout = NightscoutSyncManager(coreDataManager: core, messageHandler: nil,
                                           observesSettings: false)
        if controlsMiniChart {
            let queue = OperationQueue()
            queue.isSuspended = true
            miniChartQueue = queue
            miniChart = GlucoseChartStateManager(coreDataManager: core,
                nightscoutSyncManager: nightscout, loadMode: .miniChart, operationQueue: queue)
        } else {
            miniChartQueue = nil
            miniChart = nil
        }
        // The real test-host app also observes standard defaults. Disable its remote
        // source before changing ownership, then restore that switch last at teardown.
        defaults.nightscoutEnabled = false
        defaults.isMaster = true
        defaults.therapyDataSourceType = .none
        defaults.set(0, forKey: UserDefaults.Key.glucoseForecastHorizonMinutes.rawValue)
        defaults.set(false, forKey: TreatmentSourceCutover.restoreRequiresSourceSetupKey)
        let boundary = TreatmentSourceCutover(cutoff: Date(),
            insulinSourceBundleID: "hosted.test.insulin", carbohydrateSourceBundleID: "hosted.test.carbs")
        defaults.set(try JSONEncoder().encode(boundary), forKey: TreatmentSourceCutover.defaultsKey)
        if attachRootImmediately { quickActions.attachRoot(root) }
        if controlsMiniChart {
            defaults.miniChartHoursToShow = ConstantsGlucoseChart.miniChartHoursToShow1
            setMiniChartVisibility(false)
        }
    }

    func setMiniChartVisibility(_ visible: Bool, clockMode: Bool = false) {
        UserDefaults.standard.showMiniChart = visible
        homeState.refresh(activeSensor: nil, isScreenLocked: clockMode,
            usesScreenLockNightLayout: clockMode)
    }

    func mount(in test: XCTestCase) async {
        let appeared = XCTestExpectation(description: "Actual Home is mounted in its host window")
        let content = HostedHomeCalculatorContent(harness: self, onAppear: { appeared.fulfill() })
        let controller = UIHostingController(rootView: content)
        host = controller
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) {
            previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
            window = UIWindow(windowScene: scene)
        } else {
            XCTFail("Hosted presentation regression requires the XCTest app's active UIWindowScene")
            return
        }
        window?.rootViewController = controller
        window?.makeKeyAndVisible()
        await test.fulfillment(of: [appeared], timeout: 2)
        await renderPendingChanges()
        XCTAssertEqual(UIApplication.shared.applicationState, .active)
    }

    func renderPendingChanges() async {
        // Yield across a display pass; do not call a presentation helper or post a
        // notification. In particular, drain Home's initial onAppear task before a tap.
        try? await Task.sleep(nanoseconds: 150_000_000)
    }

    func routeNotification(identifier: String = AlertKind.lowSoon.notificationIdentifier(),
                           actionIdentifier: String = AlertManager.lowSoonCalculatorActionIdentifier) -> Bool {
        RootApplicationCoordinator.routeLowSoonCalculatorAction(
            notificationIdentifier: identifier, actionIdentifier: actionIdentifier,
            acknowledgeAlert: { self.notificationAcknowledgements += 1 },
            openCalculator: { self.quickActions.handleQuickAction(.penCalculator) })
    }

    func routeHighNotification(identifier: String = HighSoonAdvisoryPolicy.notificationIdentifier,
                               actionIdentifier: String = UNNotificationDefaultActionIdentifier) -> Bool {
        RootApplicationCoordinator.routeHighSoonCalculatorAction(
            notificationIdentifier: identifier, actionIdentifier: actionIdentifier, ownsNotification: true,
            acknowledgeAdvisory: { self.notificationAcknowledgements += 1 },
            openCalculator: { self.quickActions.handleQuickAction(.penCalculator) })
    }

    func requestFromIcon() throws -> UUID {
        XCTAssertTrue(quickActions.handleQuickAction(.penCalculator))
        return try XCTUnwrap(root.penCalculatorQuickActionRequest)
    }

    func consume(_ request: UUID) {
        consumedRequests.append(request)
        root.consumePenCalculatorQuickAction(request)
        onConsumption?(request)
    }

    func finish() {
        miniChartQueue?.isSuspended = false
        onConsumption = nil
        if let request = root.penCalculatorQuickActionRequest {
            root.consumePenCalculatorQuickAction(request)
        }
        host?.dismiss(animated: false)
        window?.isHidden = true
        window?.rootViewController = nil
        host = nil
        window = nil
        previousKeyWindow?.makeKey()
        let nightscoutKey = UserDefaults.Key.nightscoutEnabled.rawValue
        let restoreOrder = savedDefaults.filter { $0.0 != nightscoutKey }
            + savedDefaults.filter { $0.0 == nightscoutKey }
        for (key, value) in restoreOrder {
            if let value { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        sensorDefaults.removePersistentDomain(forName: sensorSuite)
        QuickActionsManager.shared.updateAvailableQuickActions()
    }
}

@MainActor
private final class HostedHomeCalculatorInputs: ObservableObject {
    @Published var scenePhase: ScenePhase
    @Published var allowsPresentation: Bool

    init(scenePhase: ScenePhase, allowsPresentation: Bool) {
        self.scenePhase = scenePhase
        self.allowsPresentation = allowsPresentation
    }
}

@MainActor
private struct HostedHomeCalculatorContent: View {
    let harness: HostedHomeCalculatorHarness
    @ObservedObject private var root: RootTabStateModel
    @ObservedObject private var inputs: HostedHomeCalculatorInputs
    let onAppear: () -> Void

    init(harness: HostedHomeCalculatorHarness, onAppear: @escaping () -> Void) {
        self.harness = harness
        self.root = harness.root
        self.inputs = harness.inputs
        self.onAppear = onAppear
    }

    var body: some View {
        RootHomeView(stateModel: harness.homeState,
            sensorHealthIssueManager: harness.sensorHealth,
            coreDataManager: harness.core,
            nightscoutSyncManager: harness.nightscout,
            actions: RootHomeActions(),
            penCalculatorQuickActionRequest: root.penCalculatorQuickActionRequest,
            penCalculatorQuickActionDeliveryRevision: root.penCalculatorQuickActionDeliveryRevision,
            allowsCalculatorQuickAction: inputs.allowsPresentation,
            consumeCalculatorQuickAction: harness.consume,
            miniChartStateManager: harness.miniChart)
            .environment(\.scenePhase, inputs.scenePhase)
            .onAppear(perform: onAppear)
    }
}

/// Keep the outer sheet in the hierarchy. Mounting the picker alone skips the
/// calculator navigation stack that Home constructs when opening Min mad.
@MainActor
private struct HomeCalculatorSheetHost: View {
    let core: CoreDataManager
    let startsInLibrary: Bool
    let open: PassthroughSubject<Void, Never>
    @State private var presented = false

    var body: some View {
        Color.clear
            .onReceive(open) { _ in presented = true }
            .sheet(isPresented: $presented) {
                PenDoseCalculatorScreen(coreDataManager: core, startsWithInsulin: !startsInLibrary, startsInLibrary: startsInLibrary,
                    onSave: { XCTFail("Opening the calculator must not log a treatment") },
                    onCancel: { presented = false })
            }
    }
}

/// Controls only clock/execution order. Queries, range selection, merging, invalidation and
/// main-queue completion all use RootHomeHistoricalDataCache and the real in-memory Core Data store.
@MainActor
private final class HistoricalCacheDriver {
    let stack = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var clockReads = 0
    var pendingLoads = [() -> Void]()

    func makeCache() -> RootHomeHistoricalDataCache {
        RootHomeHistoricalDataCache(
            coreDataManager: stack,
            now: {
                self.clockReads += 1
                return self.now
            },
            scheduleLoad: { self.pendingLoads.append($0) }
        )
    }

    func runNextLoad() throws {
        XCTAssertEqual(pendingLoads.count, 1, "No parallel cache loads")
        let load = try XCTUnwrap(pendingLoads.first)
        pendingLoads.removeFirst()
        load()
    }

    func storeStatus(at date: Date, reservoir: Double) async throws {
        var status = NightscoutDeviceStatus()
        status.id = "cache-test-\(date.timeIntervalSince1970)"
        status.createdAt = date
        status.updatedDate = date
        status.lastCheckedDate = date
        status.lastLoopDate = date
        status.pumpReservoir = reservoir
        let saved = await NightscoutDeviceStatusAccessor(coreDataManager: stack).upsert(status)
        XCTAssertTrue(saved)
    }

    func storeSiteChange(at date: Date) throws {
        let context = stack.privateManagedObjectContext
        try context.performAndWait {
            _ = TreatmentEntry(
                date: date, value: 0, treatmentType: .SiteChange,
                nightscoutEventType: "Site Change", enteredBy: nil,
                nsManagedObjectContext: context
            )
            try context.save()
        }
    }
}

final class RootHomeStatisticsEasterEggTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }

    private func date(_ month: Int, _ day: Int, hour: Int = 16, minute: Int = 0, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func easterEgg(_ date: Date, days: Int = 0, low: Double = 0, inRange: Double = 100,
                            high: Double = 0, enabled: Bool = true) -> RootHomeStatisticsEasterEgg? {
        RootHomeStatisticsEasterEggPolicy.easterEgg(low: low, inRange: inRange, high: high,
            days: days, now: date, calendar: calendar, enabled: enabled)
    }

    func testRequiresExactInRangeData() {
        let now = date(9, 10)
        XCTAssertEqual(easterEgg(now), .sunglasses)
        XCTAssertNil(easterEgg(now, low: 0.1, inRange: 99.9))
        XCTAssertNil(easterEgg(now, inRange: 99.9, high: 0.1))
        XCTAssertNil(easterEgg(now, inRange: 0))
        XCTAssertNil(easterEgg(now, inRange: .nan))
        XCTAssertNil(easterEgg(now, enabled: false))
    }

    func testTodayThresholdAndMidnight() {
        XCTAssertNil(easterEgg(date(9, 10, hour: 15, minute: 59)))
        XCTAssertEqual(easterEgg(date(9, 10)), .sunglasses)
        XCTAssertEqual(easterEgg(date(9, 10, hour: 23, minute: 59)), .sunglasses)
        XCTAssertNil(easterEgg(date(9, 11, hour: 0)))
        for days in [1, 7, 30, 90] {
            XCTAssertEqual(easterEgg(date(9, 10, hour: 0), days: days), .sunglasses)
        }
    }

    func testSeasonalDatesAndAdjacentDays() {
        for (month, day, expected) in [
            (1, 1, RootHomeStatisticsEasterEgg.newYear),
            (1, 2, .sunglasses),
            (10, 30, .sunglasses), (10, 31, .halloween), (11, 1, .sunglasses),
            (12, 22, .sunglasses), (12, 23, .christmas), (12, 31, .christmas)
        ] {
            XCTAssertEqual(easterEgg(date(month, day)), expected)
            XCTAssertNil(easterEgg(date(month, day, hour: 15)))
            XCTAssertEqual(easterEgg(date(month, day, hour: 0), days: 7), expected)
        }
        XCTAssertEqual(easterEgg(date(1, 1, year: 2027), days: 7), .newYear)
    }

    func testThresholdUsesWallClockAcrossDaylightSavingChanges() {
        for (month, day) in [(3, 29), (10, 25)] {
            XCTAssertNil(easterEgg(date(month, day, hour: 15, minute: 59)))
            XCTAssertEqual(easterEgg(date(month, day)), .sunglasses)
        }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        XCTAssertNil(RootHomeStatisticsEasterEggPolicy.easterEgg(low: 0, inRange: 100, high: 0,
            days: 0, now: date(9, 10), calendar: utc))
    }

    func testLoadingClearsEasterEggAndTimeRefreshDoesNotRestoreIt() {
        let model = RootHomeStateModel()
        model.updateStatistics(StatisticsManager.Statistics(lowStatisticValue: 0, highStatisticValue: 0,
            inRangeStatisticValue: 100, averageStatisticValue: 100, gmiPercentage: 5,
            cVStatisticValue: 0, lowLimitForTIR: 70, highLimitForTIR: 180, numberOfDaysUsed: 1))
        model.updateStatisticsEasterEgg(days: 0, now: date(9, 10), calendar: calendar)
        XCTAssertEqual(model.state.statistics.easterEgg, .sunglasses)
        model.setStatisticsLoading()
        XCTAssertNil(model.state.statistics.easterEgg)
        model.updateStatisticsEasterEgg(days: 0, now: date(9, 10), calendar: calendar)
        XCTAssertNil(model.state.statistics.easterEgg)
    }

    func testTimeRefreshHandlesForegroundReturnAndSeasonChange() {
        let model = RootHomeStateModel()
        model.updateStatistics(StatisticsManager.Statistics(lowStatisticValue: 0, highStatisticValue: 0,
            inRangeStatisticValue: 100, averageStatisticValue: 100, gmiPercentage: 5,
            cVStatisticValue: 0, lowLimitForTIR: 70, highLimitForTIR: 180, numberOfDaysUsed: 1))
        model.updateStatisticsEasterEgg(days: 0, now: date(9, 10, hour: 15), calendar: calendar)
        XCTAssertNil(model.state.statistics.easterEgg)
        model.updateStatisticsEasterEgg(days: 0, now: date(9, 10), calendar: calendar)
        XCTAssertEqual(model.state.statistics.easterEgg, .sunglasses)
        model.updateStatisticsEasterEgg(days: 0, now: date(9, 11, hour: 0), calendar: calendar)
        XCTAssertNil(model.state.statistics.easterEgg)
        model.updateStatisticsEasterEgg(days: 7, now: date(12, 31), calendar: calendar)
        XCTAssertEqual(model.state.statistics.easterEgg, .christmas)
        model.updateStatisticsEasterEgg(days: 7, now: date(1, 1, hour: 0, year: 2027), calendar: calendar)
        XCTAssertEqual(model.state.statistics.easterEgg, .newYear)
    }

    func testRequestContextRejectsChangedPeriodRangeDayAndTimeZone() {
        func context(days: Int = 0, range: Int = 0, low: Double = 70, high: Double = 180,
                     now: Date, calendar: Calendar) -> RootHomeStatisticsContext {
            RootHomeStatisticsContext(days: days, range: range, lowLimit: low, highLimit: high,
                isMgDl: true, now: now, calendar: calendar)
        }
        let now = date(9, 10)
        let original = context(now: now, calendar: calendar)
        XCTAssertEqual(original, context(now: date(9, 10, hour: 23), calendar: calendar))
        XCTAssertNotEqual(original, context(now: date(9, 11, hour: 0), calendar: calendar))
        XCTAssertNotEqual(original, context(days: 7, now: now, calendar: calendar))
        XCTAssertNotEqual(original, context(range: 1, now: now, calendar: calendar))
        XCTAssertNotEqual(original, context(high: 140, now: now, calendar: calendar))
        XCTAssertNotEqual(original, context(low: 80, now: now, calendar: calendar))
        var utc = calendar
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        XCTAssertNotEqual(original, context(now: now, calendar: utc))
        XCTAssertEqual(context(days: 7, now: now, calendar: calendar),
                       context(days: 7, now: date(9, 11), calendar: calendar))
    }
}


final class RootHomeNumberFormattingTests: XCTestCase {
    func testHomeGlucoseAndDeltaKeepUnitPrecisionAndLocale() {
        let danish = Locale(identifier: "da_DK")
        let english = Locale(identifier: "en_US")
        let glucose = 7.2.mmolToMgdl()
        XCTAssertEqual(RootHomeNumberFormatting.glucose(glucose, isMgDl: false, locale: danish), "7,2")
        XCTAssertEqual(RootHomeNumberFormatting.glucose(glucose, isMgDl: false, locale: english), "7.2")
        XCTAssertEqual(RootHomeNumberFormatting.glucose(130.2, isMgDl: true, locale: danish), "130")
        XCTAssertEqual(RootHomeNumberFormatting.glucoseText("+0.1", isMgDl: false, locale: danish), "+0,1")
        XCTAssertEqual(RootHomeNumberFormatting.glucoseText("+0.0", isMgDl: false, locale: danish), "+0,0")
        XCTAssertEqual(RootHomeNumberFormatting.glucoseText("+2", isMgDl: true, locale: danish), "+2")
        XCTAssertEqual(RootHomeNumberFormatting.number(2.75, maximumFractionDigits: 2, locale: danish), "2,75")
        XCTAssertEqual(RootHomeNumberFormatting.number(2, maximumFractionDigits: 2, locale: english), "2")
    }

    func testHomeFormattingPreservesClinicalAndUnavailableMarkers() {
        for text in ["HIGH", "LOW", "ERR", "???", "?SN", "?RF", "??0", "NaN", "inf"] {
            XCTAssertEqual(RootHomeNumberFormatting.glucoseText(text, isMgDl: false,
                locale: Locale(identifier: "da_DK")), text)
        }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var metric = TherapyMetricState(amount: 0, source: .local, referenceDate: date,
            expiresAt: date.addingTimeInterval(60), visibilityDeadline: date.addingTimeInterval(600))
        XCTAssertEqual(RootHomeNumberFormatting.therapyMetric(metric, isIOB: true, at: date),
            "0 \(Texts_HomeView.insulinUnit)")
        metric.reason = .readFailed
        XCTAssertEqual(RootHomeNumberFormatting.therapyMetric(metric, isIOB: true, at: date),
            "- \(Texts_HomeView.insulinUnit)", "Unknown must remain distinct from a valid zero")
        XCTAssertEqual(metric.formatted(isIOB: true, at: date), "- U",
            "Home formatting must not alter the shared therapy payload representation")
    }

    func testDanishHomeResourcesProvideConsistentAgeStatisticsAndInsulinUnits() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "da", ofType: "lproj"))
        let bundle = try XCTUnwrap(Bundle(path: path))
        func text(_ key: String, table: String) -> String {
            bundle.localizedString(forKey: key, value: nil, table: table)
        }
        XCTAssertEqual(text("ago", table: "HomeView"), "siden")
        XCTAssertEqual(text("presnooze", table: "HomeView"), "Alarmer og pauser")
        XCTAssertEqual(text("showHideItemsTitle", table: "HomeView"), "Visning på Hjem")
        XCTAssertEqual(text("common_minutes", table: "Common"), "min")
        XCTAssertEqual(text("common_dismiss", table: "Common"), "Luk")
        XCTAssertEqual(text("common_statistics_low", table: "Common"), "Lavt")
        XCTAssertEqual(text("common_statistics_high", table: "Common"), "Højt")
        XCTAssertEqual(text("common_statistics_inRange", table: "Common"), "I målområdet")
        XCTAssertEqual(text("common_statistics_average", table: "Common"), "Gennemsnit")
        XCTAssertEqual(text("home_insulinUnit", table: "HomeView"), "E")
    }
}


extension RootHomeInteractionTests {
    private func displayEvidenceFixture(at date: Date, modelID: String? = nil) throws ->
        (RootHomeForecastContext, GlucoseForecastPresentationOutcome, GlucoseChartState) {
        let context = forecastContext()
        let input = GlucoseForecastInput(glucose: stride(from: -30, through: 0, by: 5).map {
            GlucoseForecastSample(date: date.addingTimeInterval(Double($0 * 60)),
                glucoseMgdl: 120, sensorID: "sensor-a")
        }, treatments: [], settings: TherapyModelSettings(), sensitivityMgdlPerUnit: 40,
            carbohydrateRatioGramsPerUnit: 10, horizonMinutes: 60, now: date)
        let engine = GlucoseForecastEngine.predict(input)
        let ml = modelID.map { id in
            let points = engine.points.enumerated().map {
                GlucoseForecastPoint(date: $0.element.date,
                    glucoseMgdl: $0.element.glucoseMgdl + ($0.offset == 0 ? 0 : 10))
            }
            return GlucoseForecastMLForecast(points: points, band: points.map {
                GlucoseForecastMLBandPoint(date: $0.date, lowerMgdl: $0.glucoseMgdl - 15,
                    upperMgdl: $0.glucoseMgdl + 15)
            }, modelID: id)
        }
        let result = GlucoseForecastResult(points: engine.points, referenceDate: engine.referenceDate,
            reason: engine.reason, referenceSensorID: "sensor-a", mlForecast: ml)
        let snapshot = try GlucoseForecastLogSnapshot.make(input: input, result: result,
            context: .init(appVersion: "synthetic", appBuild: "test", sourceIdentity: "sensor:sensor-a",
                sensorIdentity: "sensor-a", knownReference: input.glucose.last,
                computedAt: date.addingTimeInterval(1), horizonMinutes: 60),
            capturesPresentation: true, mlBeforeCap: ml)
        var chart = GlucoseChartState.empty(startDate: date.addingTimeInterval(-3600), endDate: date)
        chart.newestBgReadingDate = date
        chart.newestBgReadingSensorID = "sensor-a"
        chart.newestBgReadingIsValidForDownstream = true
        return (context, .init(result: result, logSnapshot: snapshot), chart)
    }

    func testForecastEvidenceWaitsForChartAndKeepsCalculationTimeBeforeDisplay() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let (context, outcome, currentChart) = try displayEvidenceFixture(at: date, modelID: "model-a")
        var presentation = RootHomeForecastPresentationState()
        presentation.accept(outcome, context: context, requestedAt: date)
        var chart = currentChart
        chart.newestBgReadingDate = date.addingTimeInterval(-60)
        let hidden = presentation.displayableResult(context: context, chartState: chart,
            at: date.addingTimeInterval(2))
        XCTAssertNil(presentation.logSnapshotForDisplay(hidden, isVisible: true, at: date.addingTimeInterval(2)))
        let displayed = presentation.displayableResult(context: context, chartState: currentChart,
            at: date.addingTimeInterval(3))
        let record = try XCTUnwrap(presentation.logSnapshotForDisplay(displayed,
            isVisible: true, at: date.addingTimeInterval(3)))
        XCTAssertEqual(record.recordType, .presentation)
        XCTAssertEqual(record.computedAt, date.addingTimeInterval(1))
        XCTAssertEqual(record.presentation?.presentedAt, date.addingTimeInterval(3))
        XCTAssertEqual(record.presentation?.displayedPoints.map(\.glucoseMgdl),
            GlucoseForecastMLPresentation.points(in: outcome.result).map(\.glucoseMgdl))
        XCTAssertEqual(record.presentation?.modelID, "model-a")
        XCTAssertNil(outcome.logSnapshot?.presentation?.presentedAt)
    }

    func testForecastEvidenceRespectsVisibilitySourceFreshnessAndInputGates() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let (context, outcome, chart) = try displayEvidenceFixture(at: date)
        var presentation = RootHomeForecastPresentationState()
        presentation.accept(outcome, context: context, requestedAt: date)
        let now = date.addingTimeInterval(2)
        XCTAssertNil(presentation.logSnapshotForDisplay(outcome.result, isVisible: false, at: now))
        var changedContext = context
        changedContext.therapyRevision += 1
        var changedSensor = chart
        changedSensor.newestBgReadingSensorID = "sensor-b"
        let rejected = [
            presentation.displayableResult(context: changedContext, chartState: chart, at: now),
            presentation.displayableResult(context: context, chartState: changedSensor, at: now),
            presentation.displayableResult(context: context, chartState: chart, currentInputsAvailable: false, at: now),
            presentation.displayableResult(context: context, chartState: chart,
                at: date.addingTimeInterval(GlucoseForecastEngine.maximumGlucoseAge + 1)),
            nil // Original-readings-only and historical range offer no forecast to the chart.
        ]
        for result in rejected {
            XCTAssertNil(presentation.logSnapshotForDisplay(result, isVisible: true, at: now))
        }
        let record = try XCTUnwrap(presentation.logSnapshotForDisplay(outcome.result, isVisible: true, at: now))
        XCTAssertNil(record.presentation?.modelID)
        XCTAssertNil(record.presentation?.mlBeforeCapPoints)
        XCTAssertEqual(record.presentation?.displayedPoints.map(\.glucoseMgdl), record.points.map(\.glucoseMgdl))
    }

    func testForecastEvidenceCannotMixReplacedModelOrNewerCalculationWithOldDisplay() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let (context, first, _) = try displayEvidenceFixture(at: date, modelID: "model-a")
        let (_, replacement, _) = try displayEvidenceFixture(at: date, modelID: "model-b")
        var presentation = RootHomeForecastPresentationState()
        presentation.accept(first, context: context, requestedAt: date)
        let firstRecord = try XCTUnwrap(presentation.logSnapshotForDisplay(first.result, isVisible: true,
            at: date.addingTimeInterval(2)))
        presentation.accept(replacement, context: context, requestedAt: date)
        XCTAssertNil(presentation.logSnapshotForDisplay(first.result, isVisible: true, at: date.addingTimeInterval(2)))
        let next = try XCTUnwrap(presentation.logSnapshotForDisplay(replacement.result, isVisible: true,
            at: date.addingTimeInterval(2)))
        XCTAssertNotEqual(firstRecord.deduplicationKey, next.deduplicationKey)
        let (_, newer, _) = try displayEvidenceFixture(at: date.addingTimeInterval(60), modelID: "model-b")
        presentation.accept(newer, context: context, requestedAt: date.addingTimeInterval(60))
        XCTAssertNil(presentation.logSnapshotForDisplay(replacement.result, isVisible: true,
            at: date.addingTimeInterval(62)))
    }
}


extension RootHomeInteractionTests {
    @MainActor
    func testAdaptiveSettingsRowsKeepShortValuesCompactAndWrapLongValues() {
        let short = adaptiveSize(SettingsRowTextView(title: "Insulin", detail: "0,5 E", isEnabled: true),
            width: 320, textSize: .large)
        let longRow = SettingsRowTextView(title: "Insulinfølsomhed (ISF)",
            detail: "1,20 mmol/L pr. enhed insulin", isEnabled: true)
        let narrow = adaptiveSize(longRow, width: 200, textSize: .large)
        let wide = adaptiveSize(longRow, width: 768, textSize: .large)
        XCTAssertLessThanOrEqual(short.height, 25)
        XCTAssertEqual(wide.height, short.height, accuracy: 1)
        XCTAssertGreaterThan(narrow.height, wide.height + 15,
            "Long values need additional lines, rather than ellipsis or smaller text")
        XCTAssertLessThanOrEqual(narrow.width, 200)
    }

    @MainActor
    func testAdaptiveSettingsRowsSupportLargeTextAndMissingDetails() {
        let row = SettingsRowTextView(title: "Historik fra Apple Sundhed", detail: nil,
            isEnabled: false, icon: .init(symbolName: "heart.fill"), indicatorColor: .orange)
        let normal = adaptiveSize(row, width: 265, textSize: .large)
        let large = adaptiveSize(row, width: 265, textSize: .accessibility3)
        XCTAssertGreaterThan(large.height, normal.height,
            "A title without a detail must also wrap at accessible sizes")
        XCTAssertLessThanOrEqual(large.width, 265)
        let warning = SettingsRowTextView(title: "Sundhed", detail: "Afventer gyldige målinger",
            isEnabled: true, detailColor: .orange,
            detailIndicator: .init(color: .orange, accessibilityLabel: "Advarsel"))
        let warningSize = adaptiveSize(warning, width: 265, textSize: .accessibility3)
        XCTAssertGreaterThan(warningSize.height, normal.height)
        XCTAssertLessThanOrEqual(warningSize.width, 265)
    }

    @MainActor
    func testAdaptiveSourceRowsPreserveNormalHeightAndGrowWhenNeeded() {
        var source = RootHomeDataSourceState()
        source.title = "Libre 2 Plus EU"
        source.showsConnectionIcon = true
        var sensor = RootHomeSensorState()
        sensor.currentAge = "1d 8h"
        sensor.maxAge = "/ 15d 12h"
        let view = RootHomeDataSourceView(state: source, sensorState: sensor,
            sensorNoiseState: .init(), action: {})
        for width in [320.0, 430.0, 768.0] {
            XCTAssertEqual(adaptiveSize(view, width: width, textSize: .large).height,
                30, accuracy: 0.5, "Ordinary sensor text must keep the existing chart space")
        }
        let accessible = adaptiveSize(view, width: 265, textSize: .accessibility3)
        XCTAssertGreaterThan(accessible.height, 30)
        XCTAssertLessThanOrEqual(accessible.width, 265)
        source.title = "Følger · syntetisk-sensorforbindelse"
        source.detail = "Afventer nye målinger fra telefonen"
        source.detailColor = .orange
        source.detailSystemImage = "exclamationmark.triangle.fill"
        source.detailSystemImageAccessibilityLabel = "Forbindelsesadvarsel"
        let follower = RootHomeDataSourceView(state: source, sensorState: .init(),
            sensorNoiseState: .init(), action: {})
        let narrow = adaptiveSize(follower, width: 200, textSize: .large)
        XCTAssertGreaterThan(narrow.height, 30)
        XCTAssertLessThanOrEqual(narrow.width, 200)
    }

    @MainActor
    private func adaptiveSize<Content: View>(_ content: Content, width: CGFloat,
                                            textSize: DynamicTypeSize) -> CGSize {
        let host = UIHostingController(rootView: content.font(.body)
            .environment(\.dynamicTypeSize, textSize))
        return host.sizeThatFits(in: CGSize(width: width, height: 2000))
    }

    /// Render the production components with synthetic content; attachments stay outside Git.
    @MainActor
    func testRenderAdaptiveSettingsAndSourceRows() throws {
        for width in [320.0, 430.0, 768.0] {
            for textSize in [DynamicTypeSize.large, .accessibility3] {
                let image = ImageRenderer(content: adaptiveRowsFixture(width: width, textSize: textSize))
                image.scale = 2
                let attachment = XCTAttachment(image: try XCTUnwrap(image.uiImage))
                attachment.name = "Synthetic adaptive rows \(Int(width))pt \(textSize)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    @MainActor
    private func adaptiveRowsFixture(width: CGFloat, textSize: DynamicTypeSize) -> some View {
        var source = RootHomeDataSourceState()
        source.title = "Libre 2 Plus EU"
        source.showsConnectionIcon = true
        source.connectionColor = .green
        var sensor = RootHomeSensorState()
        sensor.currentAge = "1d 8h"
        sensor.maxAge = "/ 15d 12h"
        var noise = RootHomeSensorNoiseState()
        noise.showsIndicator = true
        noise.indicatorColor = .yellow
        noise.indicatorAccessibilityLabel = "Syntetisk støjstatus"
        var follower = RootHomeDataSourceState()
        follower.title = "Følger · syntetisk-sensorforbindelse"
        follower.detail = "Afventer nye målinger fra telefonen"
        follower.detailColor = .orange
        follower.showsConnectionIcon = true
        follower.showsKeepAliveIcon = true
        follower.detailSystemImage = "exclamationmark.triangle.fill"
        follower.detailSystemImageAccessibilityLabel = "Syntetisk forbindelsesadvarsel"
        return VStack(alignment: .leading, spacing: 16) {
            Text("Syntetiske visningsdata · \(Int(width)) pt · \(String(describing: textSize))")
                .font(.caption).foregroundStyle(.secondary)
            SettingsStaticRowView(title: "Blodsukkerprognose", detail: "60 minutter", isEnabled: true,
                showsDisclosure: true, action: {})
            Divider()
            SettingsStaticRowView(title: "Insulinfølsomhed (ISF)",
                detail: "1,20 mmol/L pr. enhed insulin", isEnabled: true,
                showsDisclosure: true, icon: .init(symbolName: "drop.fill"), action: {})
            Divider()
            SettingsStaticRowView(title: "Historik fra Apple Sundhed",
                detail: "Ingen læsbar historik fra den valgte Sundhed-kilde", isEnabled: true,
                showsDisclosure: true, detailColor: .orange,
                detailIndicator: .init(color: .orange, accessibilityLabel: "Syntetisk advarsel"), action: {})
            Divider()
            SettingsStaticRowView(title: "Ikke tilgængelig indstilling", detail: "Afventer gyldige data",
                isEnabled: false, showsDisclosure: false, indicatorColor: .red, action: {})
            Divider()
            RootHomeDataSourceView(state: source, sensorState: sensor, sensorNoiseState: noise, action: {})
            Divider()
            RootHomeDataSourceView(state: follower, sensorState: .init(), sensorNoiseState: .init(), action: {})
        }
        .padding(16)
        .frame(width: width)
        .background(ConstantsAppColors.background)
        .font(.body)
        .environment(\.locale, Locale(identifier: "da_DK"))
        .environment(\.colorScheme, .dark)
        .environment(\.dynamicTypeSize, textSize)
    }
}


extension RootHomeInteractionTests {
    @MainActor
    func testHomeRepeatMealCachesEvenEmptySearchUntilWindowOrDataChange() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-21T12:00:00Z"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        var repeatMeal = RootHomeRepeatMeal()
        var reads = 0
        func refresh(_ seconds: TimeInterval, _ treatments: Int = 0, _ metadata: UInt = 0, _ source: String = "") {
            let key = RootHomeRepeatMeal.Key(now: now.addingTimeInterval(seconds), calendar: calendar,
                treatments: treatments, metadata: metadata, source: source)
            repeatMeal.refresh(for: key) {
                reads += 1
                return nil
            }
        }
        for seconds in stride(from: 0, to: 1800, by: 15) { refresh(Double(seconds)) }
        XCTAssertEqual(reads, 1)
        refresh(1800)
        refresh(1810, 1)
        refresh(1820, 1, 1)
        refresh(1830, 1, 1, "other")
        XCTAssertEqual(reads, 5)
    }

    @MainActor
    func testHomeRepeatMealRevalidatesNamedMealAndNeverInheritsInsulin() throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let manager = TherapyMetricsManager()
        manager.configure(coreDataManager: core, externalStatus: { nil })
        let suite = "HomeRepeatTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-21T12:00:00Z"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        defaults.therapyDataSourceType = .none
        defaults.nightscoutEnabled = false
        XCTAssertTrue(TreatmentSourceCutover.persist(.init(cutoff: now.addingTimeInterval(-7 * 86400),
            insulinSourceBundleID: "test.insulin", carbohydrateSourceBundleID: "test.carbs"), defaults: defaults))
        let store = MealPlanMetadataStore(directory: folder)
        func calculator() -> PenDoseCalculatorViewModel {
            PenDoseCalculatorViewModel(coreDataManager: core, logJournal: PenDoseLogJournal(directory: folder),
                metadataStore: store, automaticallyFillMealDose: true, enablesCarbohydrateAdvice: true,
                mealShortcutDefaults: defaults, mealShortcutTherapyManager: manager, mealShortcutCalendar: { calendar })
        }
        let date = now.addingTimeInterval(-86400)
        let context = core.mainManagedObjectContext
        let entry = TreatmentEntry(date: date, value: 18, treatmentType: .Carbs, nightscoutEventType: nil,
                                   enteredBy: "Synthetic", nsManagedObjectContext: context)
        let dose = TreatmentEntry(date: date, value: 4, treatmentType: .Insulin, nightscoutEventType: nil,
                                  enteredBy: "Synthetic", nsManagedObjectContext: context)
        let mealID = UUID().uuidString
        entry.localTreatmentUUID = mealID
        entry.mealKindRaw = TreatmentMealKind.normal.rawValue
        entry.carbohydrateDurationMinutes = NSNumber(value: TreatmentMealKind.normal.durationMinutes)
        entry.plannedMealStateRaw = TreatmentMealState.confirmed.rawValue
        dose.localTreatmentUUID = UUID().uuidString
        try context.obtainPermanentIDs(for: [entry, dose])
        XCTAssertTrue(core.saveChangesSynchronously())
        XCTAssertNil(RootHomeRepeatMeal.candidate(in: calculator(), at: now), "Anonymous grams must not appear on Home")
        let name = "Rugbrød med æg og grønne asparges"
        let food = FoodPortion(parts: [
            .init(name: "Rugbrød", basis: .init(carbs: 30, amount: 100, unit: .g), quantity: 60, source: .photo)
        ])
        try store.stage(.init(mealUUID: mealID, bolusUUID: dose.localTreatmentUUID, loggedAt: date,
            plannedAt: nil, grams: 18, pizzaSettings: nil, mealKind: .normal, mealName: name, diary: .init(food: food)))
        let shown = try XCTUnwrap(RootHomeRepeatMeal.candidate(in: calculator(), at: now))
        XCTAssertEqual(shown.mealName, name)
        let draft = calculator()
        XCTAssertTrue(RootHomeRepeatMeal.prepare(shown, in: draft, core: core, at: now))
        XCTAssertEqual(draft.repeatedMeal?.food?.parts.first?.source, .photo)
        XCTAssertEqual(draft.carbohydratesText, "18")
        XCTAssertTrue(draft.insulinToLogText.isEmpty)
        XCTAssertNil(draft.confirmationDraft)
        XCTAssertFalse(RootHomeRepeatMeal.prepare(shown, in: draft, core: core, at: now))
        XCTAssertEqual(TreatmentEntryAccessor(coreDataManager: core).getLatestTreatments(howOld: nil).count, 2)

        let shortcut = RootHomeRepeatMealButton(meal: shown, currentReading: nil, open: {})
        for size in [DynamicTypeSize.large, .accessibility3] {
            let measured = adaptiveSize(shortcut, width: 265, textSize: size)
            XCTAssertGreaterThanOrEqual(measured.height, 44)
            XCTAssertLessThanOrEqual(measured.width, 265)
        }
        // Both candidate times are in a single Home cache interval. Re-ranking
        // must never replace or reject the already displayed, unmodified portion.
        let laterDate = date.addingTimeInterval(20 * 60)
        let later = TreatmentEntry(date: laterDate, value: 30, treatmentType: .Carbs, nightscoutEventType: nil,
                                   enteredBy: "Synthetic", nsManagedObjectContext: context)
        let laterID = UUID().uuidString
        later.localTreatmentUUID = laterID
        later.mealKindRaw = TreatmentMealKind.normal.rawValue
        later.carbohydrateDurationMinutes = NSNumber(value: TreatmentMealKind.normal.durationMinutes)
        later.plannedMealStateRaw = TreatmentMealState.confirmed.rawValue
        try context.obtainPermanentIDs(for: [later])
        XCTAssertTrue(core.saveChangesSynchronously())
        try store.stage(.init(mealUUID: laterID, bolusUUID: nil, loggedAt: laterDate, plannedAt: nil,
            grams: 30, pizzaSettings: nil, mealKind: .normal, mealName: "Andet måltid"))
        let atTap = now.addingTimeInterval(19 * 60)
        XCTAssertEqual(RootHomeRepeatMeal.candidate(in: calculator(), at: now.addingTimeInterval(60)), shown)
        XCTAssertEqual(RootHomeRepeatMeal.candidate(in: calculator(), at: atTap)?.objectID, later.objectID)
        let chosen = calculator()
        XCTAssertTrue(RootHomeRepeatMeal.prepare(shown, in: chosen, core: core, at: atTap))
        XCTAssertEqual(chosen.repeatedMeal, shown)
        XCTAssertNil(chosen.yesterdayMeal)
        XCTAssertTrue(chosen.insulinToLogText.isEmpty)
        XCTAssertFalse(RootHomeRepeatMeal.prepare(shown, in: calculator(), core: core,
                                                  at: now.addingTimeInterval(4 * 3600)))
        entry.value = 25
        XCTAssertTrue(core.saveChangesSynchronously())
        let stale = calculator()
        XCTAssertFalse(RootHomeRepeatMeal.prepare(shown, in: stale, core: core, at: now))
        XCTAssertTrue(stale.insulinToLogText.isEmpty && stale.carbohydratesText.isEmpty)
    }

    @MainActor
    func testMealSuggestionFitsNarrowCalculatorWithAndWithoutPhoto() throws {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let entry = TreatmentEntry(date: .now, value: 40, treatmentType: .Carbs, nightscoutEventType: nil,
            enteredBy: "Synthetic", nsManagedObjectContext: core.mainManagedObjectContext)
        var meal = YesterdayMealShortcut(objectID: entry.objectID, originalMealUUID: nil,
            date: .now, grams: 40, kind: .slow, originalDurationMinutes: 360,
            mealName: "Rugbrød med æg og grønne asparges")
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 50, height: 40)).pngData { context in
            UIColor.systemGreen.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 50, height: 40))
        }
        for size in [DynamicTypeSize.large, .accessibility2] {
            for hasPhoto in [false, true] {
                meal.thumbnail = hasPhoto ? photo : nil
                let row = MealRepeatRow(meal: meal, isSuggestion: true)
                    .frame(width: 254)
                    .background(Color(.secondarySystemGroupedBackground))
                    .environment(\.dynamicTypeSize, size)
                let image = try XCTUnwrap(ImageRenderer(content: row).uiImage)
                XCTAssertGreaterThanOrEqual(image.size.height, 48)
                XCTAssertLessThanOrEqual(image.size.width, 255)
                let attachment = XCTAttachment(image: image)
                attachment.name = "Synthetic suggestion photo=\(hasPhoto) \(size)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    @MainActor
    func testHomeLibraryShortcutPresentsSearchOverNarrowCalculatorWithoutLogging() async throws {
        try await checkHomeCalculatorSheet(startsInLibrary: true)
    }

    @MainActor
    func testHomeCalculatorShortcutPresentsInputsWithoutLogging() async throws {
        try await checkHomeCalculatorSheet(startsInLibrary: false)
    }

    @MainActor
    private func checkHomeCalculatorSheet(startsInLibrary: Bool) async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_UDID"] != nil,
                          "Only use temporary calculator settings in a simulator")
        let harness = try HostedHomeCalculatorHarness(attachRootImmediately: false)
        defer { harness.finish() }
        let defaults = UserDefaults.standard
        let keys = [PenDoseProfile.storageKey, "penDose.favoriteMeals.v1"]
        let saved = keys.map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in saved { defaults.set(value, forKey: key) } }
        for key in keys { defaults.removeObject(forKey: key) }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let previous = scene.windows.first { $0.isKeyWindow }
        let open = PassthroughSubject<Void, Never>()
        let sheet = HomeCalculatorSheetHost(core: harness.core, startsInLibrary: startsInLibrary, open: open)
        let host = UIHostingController(rootView: sheet.environment(\.locale, Locale(identifier: "da_DK")))
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 680)
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKey()
        }
        window.rootViewController = host
        window.makeKeyAndVisible()
        await harness.renderPendingChanges()
        open.send(())

        // Wait for the outer sheet and, for Min mad, the nested picker.
        let expected = startsInLibrary ? ["Søg efter mad eller retter"] : ["0", "0,0"]
        var visibleInputs = Set<String>()
        for _ in 0 ..< 100 {
            let calculator = host.presentedViewController
            let target = startsInLibrary ? calculator?.presentedViewController : calculator
            if let target, !target.isBeingPresented, let content = target.viewIfLoaded, content.window != nil {
                content.layoutIfNeeded()
                visibleInputs = Set(calculatorTextFields(in: content)
                    .filter { $0.window != nil && $0.isEnabled }.compactMap(\.placeholder))
                if visibleInputs.isSuperset(of: expected) { break }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(visibleInputs.isSuperset(of: expected), "Expected \(expected), saw \(visibleInputs)")
        if !startsInLibrary {
            XCTAssertNil(host.presentedViewController?.presentedViewController)
            let content = try XCTUnwrap(host.presentedViewController?.viewIfLoaded)
            let fields = calculatorTextFields(in: content).filter { $0.window != nil && $0.isEnabled }
            let insulin = try XCTUnwrap(fields.first { $0.placeholder == "0,0" })
            let carbs = try XCTUnwrap(fields.first { $0.placeholder == "0" })
            XCTAssertLessThan(insulin.convert(insulin.bounds, to: content).minY, carbs.convert(carbs.bounds, to: content).minY)
        }
        XCTAssertTrue(try harness.core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).isEmpty)
        XCTAssertFalse(harness.core.mainManagedObjectContext.hasChanges)
    }

    @MainActor
    func testSelectedMealKeepsPortionsAndManualFieldsOnNarrowCalculator() async throws {
        let harness = try HostedHomeCalculatorHarness(attachRootImmediately: false)
        defer { harness.finish() }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let previous = scene.windows.first { $0.isKeyWindow }
        defer { previous?.makeKey() }
        let portion = FoodPortion(parts: [
            .init(name: "Skyr", basis: .init(carbs: 4, amount: 100, unit: .g), quantity: 200),
            .init(name: "Blåbær", basis: .init(carbs: 10.5, amount: 100, unit: .g), quantity: 21)
        ])
        let meal = PenFavoriteMeal(name: "Skyr med blåbær", grams: try XCTUnwrap(portion.calculatedGrams),
                                   kind: .normal, food: portion)
        for (width, scheme) in [(CGFloat(430), ColorScheme.dark), (CGFloat(320), ColorScheme.light)] {
            let model = PenDoseCalculatorViewModel(coreDataManager: harness.core, profileProvider: { .prefilledUnconfirmed })
            model.insulinToLogText = "1,5"
            XCTAssertTrue(model.useLibraryPortion(meal, original: nil))
            let appeared = expectation(description: "Selected meal at \(width) pt")
            let screen = PenDoseCalculatorScreen(coreDataManager: harness.core, viewModel: model,
                onSave: { XCTFail("Rendering must not log a treatment") }, onCancel: {})
                .environment(\.locale, Locale(identifier: "da_DK"))
                .environment(\.colorScheme, scheme)
                .environment(\.dynamicTypeSize, .large)
                .onAppear { appeared.fulfill() }
            let host = UIHostingController(rootView: screen)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: width, height: width == 320 ? 680 : 932)
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }
            await fulfillment(of: [appeared], timeout: 2)
            try await Task.sleep(nanoseconds: 200_000_000)
            host.view.layoutIfNeeded()
            let scroll = try XCTUnwrap(calculatorScrollView(in: host.view))
            XCTAssertLessThanOrEqual(scroll.contentSize.width, scroll.bounds.width + 1)
            let fields = calculatorTextFields(in: host.view)
            let values = fields.compactMap(\.text)
            XCTAssertTrue(values.contains(meal.gramsInput))
            XCTAssertTrue(values.contains("1,5"))
            let foodField = try XCTUnwrap(fields.first { $0.placeholder == "0" })
            let insulinField = try XCTUnwrap(fields.first { $0.placeholder == "0,0" })
            XCTAssertLessThan(foodField.convert(foodField.bounds, to: host.view).minY,
                              insulinField.convert(insulinField.bounds, to: host.view).minY)
            XCTAssertEqual(model.ingredientReview()?.portion?.parts, portion.parts)
            XCTAssertNil(model.confirmationDraft)
            addCalculatorLayoutAttachment(host.view, name: "Synthetic selected meal \(Int(width))pt \(scheme)")
        }
        XCTAssertTrue(try harness.core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).isEmpty)
        XCTAssertFalse(harness.core.mainManagedObjectContext.hasChanges)
    }

    /// Mount the real screen: no treatment or dose is created by this presentation check.
    @MainActor
    func testRenderCalculatorStatusAtSmallWidthAndWithFocusedInput() async throws {
        let sourceHarness = try HostedHomeCalculatorHarness()
        defer { sourceHarness.finish() }
        let defaults = UserDefaults.standard
        let profileData = defaults.object(forKey: PenDoseProfile.storageKey)
        defaults.removeObject(forKey: PenDoseProfile.storageKey)
        defer { defaults.set(profileData, forKey: PenDoseProfile.storageKey) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let previous = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 680)
        defer {
            window.endEditing(true)
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKey()
        }
        for startsCartridgeChange in [false, true] {
            for size in [DynamicTypeSize.large, .accessibility3] {
                let appeared = expectation(description: "Synthetic calculator appears at \(size)")
                let screen = PenDoseCalculatorScreen(coreDataManager: sourceHarness.core, startsCartridgeChange: startsCartridgeChange,
                    onSave: { XCTFail("Visual check must not save") }, onCancel: {})
                    .environment(\.dynamicTypeSize, size)
                    .environment(\.colorScheme, .dark)
                    .onAppear { appeared.fulfill() }
                let host = UIHostingController(rootView: screen)
                window.rootViewController = host
                window.makeKeyAndVisible()
                await fulfillment(of: [appeared], timeout: 2)
                try await Task.sleep(nanoseconds: 200_000_000)
                host.view.layoutIfNeeded()
                if size.isAccessibilitySize,
                   let scroll = calculatorScrollView(in: host.view) {
                    scroll.setContentOffset(CGPoint(x: 0,
                        y: max(0, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)),
                        animated: false)
                    try await Task.sleep(nanoseconds: 150_000_000)
                    host.view.layoutIfNeeded()
                }
                addCalculatorLayoutAttachment(host.view, name: "Synthetic calculator status cartridge=\(startsCartridgeChange) \(size)")
                if size == .large {
                    let insulin = try XCTUnwrap(calculatorTextFields(in: host.view)
                        .first { $0.placeholder == "0,0" })
                    if startsCartridgeChange {
                        XCTAssertTrue(insulin.isFirstResponder, "Home's explicit cartridge action focuses the actual insulin total")
                    }
                    XCTAssertTrue(insulin.becomeFirstResponder())
                    try await Task.sleep(nanoseconds: 500_000_000)
                    host.view.layoutIfNeeded()
                    XCTAssertTrue(insulin.isFirstResponder)
                    addCalculatorLayoutAttachment(host.view, name: "Synthetic calculator status cartridge=\(startsCartridgeChange) with focused insulin")
                    window.endEditing(true)
                }
                window.rootViewController = nil
                await Task.yield()
            }
        }
        XCTAssertTrue(try sourceHarness.core.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest()).isEmpty)
        XCTAssertFalse(sourceHarness.core.mainManagedObjectContext.hasChanges)
    }

    @MainActor
    private func calculatorScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        return view.subviews.lazy.compactMap { self.calculatorScrollView(in: $0) }.first
    }

    @MainActor
    private func addCalculatorLayoutAttachment(_ view: UIView, name: String) {
        let image = UIGraphicsImageRenderer(bounds: view.bounds).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

extension RootHomeInteractionTests {
    @MainActor
    func testAdaptiveMenuLabelsKeepShortValuesCompactAndWrapLongSelections() {
        let short = SettingsMenuRowLabel(title: "Prognose", selectionTitle: "60 minutter")
        let long = SettingsMenuRowLabel(title: "Blodsukkerprognose",
            selectionTitle: "120 minutter (mere usikker)")
        let compact = menuLabelSize(short, width: 320, textSize: .large)
        let wide = menuLabelSize(long, width: 768, textSize: .large)
        let narrow = menuLabelSize(long, width: 265, textSize: .large)
        XCTAssertLessThanOrEqual(compact.height, 25)
        XCTAssertEqual(wide.height, compact.height, accuracy: 1)
        XCTAssertGreaterThan(narrow.height, wide.height + 15,
            "The uncertainty qualifier needs another line instead of truncation or smaller type")
        XCTAssertLessThanOrEqual(narrow.width, 265)
    }

    @MainActor
    func testAdaptiveMenuLabelsSupportLargestTextSymbolsAndDisabledValues() {
        for isEnabled in [true, false] {
            let row = SettingsMenuRowLabel(title: "Baggrundsforbindelse",
                selectionTitle: "Bluetooth fra en hjerteslagsenhed",
                selectionSymbolName: "antenna.radiowaves.left.and.right", isEnabled: isEnabled)
            let normal = menuLabelSize(row, width: 265, textSize: .large)
            let accessible = menuLabelSize(row, width: 265, textSize: .accessibility5)
            XCTAssertGreaterThan(accessible.height, normal.height + 20)
            XCTAssertLessThanOrEqual(accessible.width, 265)
            XCTAssertTrue(accessible.height.isFinite)
        }
    }

    @MainActor
    private func menuLabelSize<Content: View>(_ content: Content, width: CGFloat,
                                              textSize: DynamicTypeSize) -> CGSize {
        let host = UIHostingController(rootView: content.font(.body)
            .environment(\.dynamicTypeSize, textSize))
        return host.sizeThatFits(in: CGSize(width: width, height: 4000))
    }

    /// Exercise both real Menu branches in the Settings List, including disabled and symbol rows.
    @MainActor
    func testRenderAdaptiveNativeSettingsMenusWithoutSelectingValues() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let previousWindow = scene.windows.first { $0.isKeyWindow }
        defer { previousWindow?.makeKey() }
        var selectedIndexes: [Int] = []
        let options = [SettingsMenuOption(title: "60 minutter", isSelected: false),
            SettingsMenuOption(title: "120 minutter (mere usikker)", isSelected: true)]
        let rows = [
            SettingsRow(id: "synthetic.forecast", title: "Blodsukkerprognose",
                control: .menu(options: { options }, selectOption: { selectedIndexes.append($0) })),
            SettingsRow(id: "synthetic.selectionTitle", title: "Automatisk basal",
                control: .menuWithSelectionTitle(options: { options },
                    selectionTitle: { "Syntetisk lang valgt visning af automatisk basal" },
                    selectOption: { selectedIndexes.append($0) }), keepsControlLabelOnSingleLine: true),
            SettingsRow(id: "synthetic.symbol", title: "Baggrundsforbindelse", control: .menu(options: {
                [SettingsMenuOption(title: "Bluetooth fra en hjerteslagsenhed",
                    symbolName: "antenna.radiowaves.left.and.right", isSelected: true)]
            }, selectOption: { selectedIndexes.append($0) }), isEnabled: false)
        ]
        for width in [320.0, 430.0, 768.0] {
            for textSize in [DynamicTypeSize.large, .accessibility3] {
                let model = SettingsListModel(sections: [SettingsSectionModel(id: 0) {
                    SettingsSection(title: "Syntetiske visningsdata", rows: rows)
                }])
                let appeared = expectation(description: "Native Settings menus appear")
                let content = NavigationStack {
                    SettingsListView(listModel: model,
                        presenter: SettingsActionPresenter(router: SettingsRouter()), title: "Syntetisk test")
                }
                .environment(\.dynamicTypeSize, textSize)
                .environment(\.colorScheme, .dark)
                .onAppear { appeared.fulfill() }
                let host = UIHostingController(rootView: content)
                let window = UIWindow(windowScene: scene)
                window.frame = CGRect(x: 0, y: 0, width: width, height: 1200)
                window.rootViewController = host
                window.makeKeyAndVisible()
                defer {
                    window.isHidden = true
                    window.rootViewController = nil
                }
                await fulfillment(of: [appeared], timeout: 2)
                try await Task.sleep(nanoseconds: 150_000_000)
                host.view.layoutIfNeeded()
                let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                    XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
                }
                let attachment = XCTAttachment(image: image)
                attachment.name = "Synthetic Settings menus \(Int(width))pt \(textSize)"
                attachment.lifetime = .keepAlways
                add(attachment)
                XCTAssertTrue(selectedIndexes.isEmpty, "Presenting or resizing menus must not choose a value")
            }
        }
    }
}


extension RootHomeInteractionTests {
    /// Render the actual split sheet with synthetic quantities; opening it must not confirm a cartridge or dose.
    @MainActor
    func testRenderCartridgeSplitAtSmallAndLargeWidthWithKnownAndUnknownBalance() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let previous = scene.windows.first { $0.isKeyWindow }
        defer { previous?.makeKey() }
        var confirmations = 0
        for width in [320.0, 430.0] {
            for size in [DynamicTypeSize.large, .accessibility3] {
                for known in [true, false] {
                    let request = PenCartridgeAllocationRequest(baselineID: UUID(), bolusID: UUID().uuidString,
                        totalUnits: 6, suggestedOldUnits: known ? 3 : nil,
                        startsNewCartridge: known, allowsCartridgeChoice: !known, penStepUnits: 0.5)
                    let appeared = expectation(description: "Synthetic cartridge split appears")
                    let screen = PenCartridgeSplitEditor(request: request) { _, _ in
                        confirmations += 1
                        return true
                    }
                    .environment(\.dynamicTypeSize, size)
                    .environment(\.locale, Locale(identifier: "da_DK"))
                    .onAppear { appeared.fulfill() }
                    let host = UIHostingController(rootView: screen)
                    let window = UIWindow(windowScene: scene)
                    window.frame = CGRect(x: 0, y: 0, width: width, height: width == 320 ? 680 : 932)
                    window.rootViewController = host
                    window.makeKeyAndVisible()
                    defer {
                        window.isHidden = true
                        window.rootViewController = nil
                    }
                    await fulfillment(of: [appeared], timeout: 2)
                    try await Task.sleep(nanoseconds: 150_000_000)
                    host.view.layoutIfNeeded()
                    let scroll = try XCTUnwrap(calculatorScrollView(in: host.view))
                    XCTAssertLessThanOrEqual(scroll.contentSize.width, scroll.bounds.width + 1,
                        "The actual Form must not require horizontal scrolling")
                    if size == .large {
                        let input = try XCTUnwrap(calculatorTextFields(in: host.view)
                            .first { $0.placeholder == "Indtast enheder" })
                        XCTAssertEqual(input.text ?? "", known ? PenDoseDisplayFormatter.insulinInput(3) : "")
                        XCTAssertGreaterThanOrEqual(input.bounds.width, 44)
                    }
                    let label = "Synthetic cartridge split \(Int(width))pt \(size) \(known ? "known" : "unknown")"
                    addCalculatorLayoutAttachment(host.view, name: label)
                    if size.isAccessibilitySize {
                        scroll.setContentOffset(CGPoint(x: 0,
                            y: max(0, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)),
                            animated: false)
                        try await Task.sleep(nanoseconds: 150_000_000)
                        host.view.layoutIfNeeded()
                        addCalculatorLayoutAttachment(host.view, name: label + " confirmation")
                    }
                    XCTAssertEqual(confirmations, 0, "Presentation, scrolling and closing must not save anything")
                    window.isHidden = true
                    window.rootViewController = nil
                }
            }
        }
    }
}

extension RootHomeInteractionTests {
    func testCalculatorMLReferenceReusesAcceptedHomeValuesOnlyOnMatchingBaseline() throws {
        let date = Date()
        let (context, outcome, _) = try displayEvidenceFixture(at: date, modelID: "existing")
        let home = outcome.result
        let first = try XCTUnwrap(home.points.first)
        let sample = GlucoseForecastSample(date: date, glucoseMgdl: first.glucoseMgdl, sensorID: "sensor-a")
        let earlier = GlucoseForecastSample(date: date.addingTimeInterval(-600), glucoseMgdl: 120, sensorID: "sensor-a")
        let inputs = GlucoseForecastMLReferenceInputs(glucose: [earlier, sample], sourceSignature: "source",
            lowSoonActive: false, modelGeneration: 3)
        let reference = GlucoseForecastMLScenarioReference(result: home, inputs: inputs, context: context)
        let additional = GlucoseForecastPoint(date: date.addingTimeInterval(120 * 60), glucoseMgdl: 135)
        let baseline = GlucoseForecastResult(points: home.points + [additional], referenceDate: date,
            reason: nil, referenceSensorID: "sensor-a")
        func selected(_ result: GlucoseForecastResult = baseline, earlierSample: GlucoseForecastSample = earlier,
                      latest: GlucoseForecastSample = sample,
                      source: String = "source", model: String? = "existing", generation: Int = 3,
                      revision: Int = context.therapyRevision, lowSoon: Bool = false,
                      now: Date = date) -> GlucoseForecastMLForecast? {
            reference.matching(baseline: result, glucose: [earlierSample, latest], source: source, forecastRevision: revision,
                activeModelID: model, generation: generation, lowSoon: lowSoon, at: now)
        }

        let match = try XCTUnwrap(selected())
        XCTAssertEqual(match.points, home.mlForecast?.points)
        XCTAssertEqual(match.band, home.mlForecast?.band)
        XCTAssertEqual(match.points.last?.date, date.addingTimeInterval(60 * 60))
        XCTAssertNil(selected(latest: .init(date: date, glucoseMgdl: first.glucoseMgdl, sensorID: "replaced")))
        XCTAssertNil(selected(latest: .init(date: date, glucoseMgdl: first.glucoseMgdl + 1, sensorID: "sensor-a")))
        XCTAssertNil(selected(earlierSample: .init(date: earlier.date, glucoseMgdl: 130, sensorID: "sensor-a")))
        XCTAssertNil(selected(source: "different"))
        XCTAssertNil(selected(model: nil))
        XCTAssertNil(selected(model: "replacement"))
        XCTAssertNil(selected(generation: 4))
        XCTAssertNil(selected(revision: context.therapyRevision + 1))
        XCTAssertNil(selected(lowSoon: true))
        XCTAssertNil(selected(now: date.addingTimeInterval(GlucoseForecastEngine.maximumGlucoseAge + 1)))
        var different = baseline.points
        different[1] = .init(date: different[1].date, glucoseMgdl: different[1].glucoseMgdl + 1)
        XCTAssertNil(selected(.init(points: different, referenceDate: date, reason: nil,
                                    referenceSensorID: "sensor-a")))
        let withoutML = GlucoseForecastMLScenarioReference(result: baseline, inputs: inputs, context: context)
        XCTAssertNil(withoutML.matching(baseline: baseline, glucose: [earlier, sample], source: "source",
            forecastRevision: context.therapyRevision, activeModelID: "existing", generation: 3,
            lowSoon: false, at: date))
    }
}
