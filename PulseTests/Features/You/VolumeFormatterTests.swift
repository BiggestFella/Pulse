import XCTest
@testable import Pulse

final class VolumeFormatterTests: XCTestCase {
    func testMillionsCompactToOneDecimalM() {
        let r = VolumeFormatter.compact(2_100_000)
        XCTAssertEqual(r.value, "2.1")
        XCTAssertEqual(r.unit, "M")
    }

    func testThousandsCompactToK() {
        let r = VolumeFormatter.compact(48_500)
        XCTAssertEqual(r.value, "48.5")
        XCTAssertEqual(r.unit, "K")
    }

    func testSmallVolumeHasNoUnit() {
        let r = VolumeFormatter.compact(420)
        XCTAssertEqual(r.value, "420")
        XCTAssertEqual(r.unit, "")
    }

    func testZeroVolume() {
        let r = VolumeFormatter.compact(0)
        XCTAssertEqual(r.value, "0")
        XCTAssertEqual(r.unit, "")
    }

    func testWholeMillionDropsTrailingZero() {
        let r = VolumeFormatter.compact(3_000_000)
        XCTAssertEqual(r.value, "3")
        XCTAssertEqual(r.unit, "M")
    }

    // MARK: - Single source of truth variants (BAK-232)

    func testAbbreviatedUpper() {
        XCTAssertEqual(VolumeFormatter.abbreviatedUpper(920), "920")
        XCTAssertEqual(VolumeFormatter.abbreviatedUpper(12_400), "12.4K")
        XCTAssertEqual(VolumeFormatter.abbreviatedUpper(184_000), "184K")
        XCTAssertEqual(VolumeFormatter.abbreviatedUpper(1_200_000), "1.2M")
    }

    func testAbbreviatedLowercase() {
        XCTAssertEqual(VolumeFormatter.abbreviated(800), "800")
        XCTAssertEqual(VolumeFormatter.abbreviated(5_000), "5k")
        XCTAssertEqual(VolumeFormatter.abbreviated(12_400), "12.4k")
        XCTAssertEqual(VolumeFormatter.abbreviated(1_200_000), "1.2m")
    }

    func testBoundaryPromotesTierInsteadOfRendering1000K() {
        XCTAssertEqual(VolumeFormatter.abbreviatedUpper(999_950), "1M")
        XCTAssertEqual(VolumeFormatter.compact(999_950).unit, "M")
        XCTAssertEqual(VolumeFormatter.abbreviatedUpper(999.95), "1K")
    }
}
