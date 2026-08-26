import XCTest
@testable import LocationSimulatorKit

/// `Coordinate` is the validation boundary for the whole system — it is the last place a bad
/// value can be rejected before it reaches device-control code.
final class CoordinateTests: XCTestCase {

    func testAcceptsOrdinaryCoordinates() throws {
        let knoxville = try Coordinate(latitude: 35.9606, longitude: -83.9207)
        XCTAssertEqual(knoxville.latitude, 35.9606)
        XCTAssertEqual(knoxville.longitude, -83.9207)
    }

    func testAcceptsExtremes() throws {
        // The poles and the antimeridian are valid, and rejecting them would be a real bug.
        XCTAssertNoThrow(try Coordinate(latitude: 90, longitude: 180))
        XCTAssertNoThrow(try Coordinate(latitude: -90, longitude: -180))
        XCTAssertNoThrow(try Coordinate(latitude: 0, longitude: 0))
    }

    func testRejectsOutOfRangeLatitude() {
        XCTAssertThrowsError(try Coordinate(latitude: 90.001, longitude: 0)) { error in
            XCTAssertEqual(error as? Coordinate.ValidationError, .latitudeOutOfRange(90.001))
        }
        XCTAssertThrowsError(try Coordinate(latitude: -91, longitude: 0))
    }

    func testRejectsOutOfRangeLongitude() {
        XCTAssertThrowsError(try Coordinate(latitude: 0, longitude: 180.5)) { error in
            XCTAssertEqual(error as? Coordinate.ValidationError, .longitudeOutOfRange(180.5))
        }
        XCTAssertThrowsError(try Coordinate(latitude: 0, longitude: -200))
    }

    func testRejectsNonFiniteValues() {
        // JSON cannot carry these, but a miscomputed value in the app could.
        XCTAssertThrowsError(try Coordinate(latitude: .nan, longitude: 0)) { error in
            XCTAssertEqual(error as? Coordinate.ValidationError, .notFinite)
        }
        XCTAssertThrowsError(try Coordinate(latitude: 0, longitude: .infinity))
    }

    /// Decoding must validate too. Without the custom `init(from:)`, a malformed request body
    /// would produce a Coordinate that skipped every check above.
    func testDecodingRejectsInvalidValues() {
        let invalid = Data(#"{"latitude": 999, "longitude": 0}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(Coordinate.self, from: invalid))

        let valid = Data(#"{"latitude": 39.7392, "longitude": -104.9903}"#.utf8)
        XCTAssertNoThrow(try JSONDecoder().decode(Coordinate.self, from: valid))
    }

    func testRoundTripsThroughJSON() throws {
        let original = try Coordinate(latitude: 39.7392, longitude: -104.9903)
        let decoded = try JSONDecoder().decode(Coordinate.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(original, decoded)
    }

    func testDisplayStringIsStable() throws {
        let coordinate = try Coordinate(latitude: 35.9606, longitude: -83.9207)
        XCTAssertEqual(coordinate.displayString, "35.960600, -83.920700")
    }
}
