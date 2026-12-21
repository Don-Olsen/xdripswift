import UIKit
import XCTest
@testable import xdrip

@MainActor final class MealAssistantTests: XCTestCase {
    private let pass = String(repeating: "a", count: 64)

    func testCredentialsAreScopedToOneHTTPSHost() throws {
        for host in ["http://demo.example.com", "admin@demo.example.com", "demo.example.com/a",
                     "demo.example.com?key", "127.0.0.1", "demo..example.com", ".example.com", "localhost"] {
            XCTAssertNil(MealAssistantRelay(host: host, pass: pass))
        }
        XCTAssertNil(MealAssistantRelay(host: "demo.example.com", pass: "sk-" + pass))
        let relay = try XCTUnwrap(MealAssistantRelay(host: " Demo.example.com ", pass: pass))
        let request = try relay.request(.question("Om en time?"))
        XCTAssertEqual(request.url?.absoluteString, "https://demo.example.com/v1/assist")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + pass)
        let fields = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
        XCTAssertEqual(fields, ["question": "Om en time?"])
        XCTAssertThrowsError(try relay.request(.question("  ")))
        XCTAssertThrowsError(try relay.request(.question(String(repeating: "æ", count: 151))))
    }

    func testPhotoCarriesOnlyJPEGAndRespectsServerLimit() throws {
        let relay = try XCTUnwrap(MealAssistantRelay(host: "demo.example.com", pass: pass))
        let pixels = Data([255, 216, 255]) + Data(repeating: 255, count: 749_997)
        let body = try XCTUnwrap(relay.request(.photo(pixels)).httpBody)
        XCTAssertLessThanOrEqual(body.count, 1_000_100)
        let fields = try JSONDecoder().decode([String: String].self, from: body)
        XCTAssertEqual(Array(fields.keys), ["image"])
        XCTAssertTrue(fields["image"] == pixels.base64EncodedString())
        XCTAssertThrowsError(try relay.request(.photo(pixels + Data([1]))))
        XCTAssertThrowsError(try relay.request(.photo(Data([1, 2, 3]))))
    }

    func testForecastOnlyUsesSupportedLocalHorizons() throws {
        for time in [-1, 0, 15, 30, 60, 90, 120, 600] {
            let question = Data("{\"minutes\":\(time),\"answer\":\"ignored\"}".utf8)
            XCTAssertEqual(try MealAssistantRelay.horizon(question), [30, 60, 120].contains(time) ? time : nil)
        }
        XCTAssertThrowsError(try MealAssistantRelay.horizon(Data(#"{"minutes":"60"}"#.utf8)))
    }

    func testMixedPhotoKeepsUncertaintyAndDoesNotAcceptRemoteNutrientsOrWeight() throws {
        let data = Data(#"{"foods":[{"name":"Skyr","uncertain":true,"partial":false,"grams":900,"carbs":999},{"name":"Blåbær","uncertain":false,"partial":false}],"isolated":true}"#.utf8)
        let items = try MealAssistantRelay.items(data)
        XCTAssertEqual(items.map(\.name), ["Skyr", "Blåbær"])
        XCTAssertEqual(items.map(\.needsIdentityChoice), [true, false])
        XCTAssertTrue(items.allSatisfy { !$0.isolatedOnFlatSurface && $0.estimatedGrams == nil })
        let draft = FoodReview(label: .init(), meals: [], items: items)
        XCTAssertNil(draft.reviewedMeal())
    }

    func testCitrusPiecesAndMalformedRepliesNeverBecomeAWholeFruit() throws {
        let food = #"{"name":"Mandarin","uncertain":false,"partial":true}"#
        let one = Data("{\"foods\":[\(food)],\"isolated\":true}".utf8)
        let item = try XCTUnwrap(MealAssistantRelay.items(one).first)
        XCTAssertTrue(item.isPartialFruit)
        XCTAssertFalse(item.isolatedOnFlatSurface)
        XCTAssertNil(item.count)
        XCTAssertNil(item.estimatedGrams)
        let repeated = Data("{\"foods\":[\(food),\(food)],\"isolated\":false}".utf8)
        XCTAssertThrowsError(try MealAssistantRelay.items(repeated))
        XCTAssertThrowsError(try MealAssistantRelay.items(Data(#"{"foods":[{}],"isolated":false}"#.utf8)))
    }
}
