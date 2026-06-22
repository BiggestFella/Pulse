import XCTest
@testable import Pulse

final class TempoTests: XCTestCase {
    func testCanonicalRoundTrips() {
        let t = Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0)
        XCTAssertEqual(t.canonical, "3-1-1-0")
        XCTAssertEqual(Tempo(canonical: "3-1-1-0"), t)
    }

    func testParseRejectsMalformedInput() {
        XCTAssertNil(Tempo(canonical: "3-1"))        // too few parts
        XCTAssertNil(Tempo(canonical: "3-1-1-0-2"))  // too many parts
        XCTAssertNil(Tempo(canonical: "a-b-c-d"))    // non-numeric
        XCTAssertNil(Tempo(canonical: ""))           // empty
        XCTAssertNil(Tempo(canonical: "3--1-0"))     // empty middle part
        XCTAssertNil(Tempo(canonical: "-1-1-1-0"))   // negative
    }

    func testParseToleratesSurroundingWhitespace() {
        XCTAssertEqual(Tempo(canonical: "  3-1-1-0 "),
                       Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0))
    }

    func testDisplayRendersExplosiveConcentricAsX() {
        XCTAssertEqual(Tempo(eccentric: 3, pauseBottom: 1, concentric: 0, pauseTop: 0).display, "3·1·X·0")
        XCTAssertEqual(Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0).display, "3·1·1·0")
    }

    func testPerRepSecondsSumsPhases() {
        XCTAssertEqual(Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0).perRepSeconds, 5)
    }

    func testPresetsAreNonEmptyAndCanonicalParseBack() {
        XCTAssertFalse(Tempo.presets.isEmpty)
        for preset in Tempo.presets {
            XCTAssertEqual(Tempo(canonical: preset.canonical), preset)
        }
    }

    func testCodableRoundTrip() throws {
        let t = Tempo(eccentric: 2, pauseBottom: 0, concentric: 2, pauseTop: 0)
        let decoded = try JSONDecoder().decode(Tempo.self, from: try JSONEncoder().encode(t))
        XCTAssertEqual(decoded, t)
    }
}
