import Foundation
import XCTest

@testable import FootprintCore

final class SupportTests: XCTestCase {
    func testFormatsBytesLikeFinder() {
        let expected: [(Int64, String)] = [
            (0, "0 bytes"), (1, "1 byte"), (999, "999 bytes"), (1_000, "1 KB"), (999_499, "999 KB"),
            (999_500, "1 MB"), (1_250_000, "1.25 MB"), (12_340_000, "12.3 MB"),
            (123_400_000, "123 MB"), (1_000_000_000, "1 GB"), (494_384_795_648, "494 GB"),
            (2_000_398_934_016, "2 TB"), (-1_250_000, "-1.25 MB"),
        ]
        for (value, text) in expected { XCTAssertEqual(value.formattedBytes, text) }
    }

    func testTreemapFillsTheAreaWithoutOverlap() {
        let bounds = CGRect(x: 10, y: 20, width: 640, height: 400)
        let values: [Double] = [500, 300, 120, 60, 60, 30, 10, 5, 1]
        let rects = Treemap.layout(values, in: bounds)
        let total = values.reduce(0, +)

        XCTAssertEqual(rects.count, values.count)
        for (rect, value) in zip(rects, values) {
            let area = Double(rect.width * rect.height)
            XCTAssertEqual(area, value / total * 256_000, accuracy: 0.5)
            XCTAssertTrue(bounds.insetBy(dx: -0.01, dy: -0.01).contains(rect))
        }
        for (index, a) in rects.enumerated() {
            for b in rects[(index + 1)...] {
                let overlap = a.insetBy(dx: 0.01, dy: 0.01).intersection(b)
                XCTAssertTrue(overlap.isNull || overlap.width * overlap.height < 0.01)
            }
        }
    }

    func testTreemapHandlesEmptyInput() {
        XCTAssertTrue(Treemap.layout([], in: CGRect(x: 0, y: 0, width: 10, height: 10)).isEmpty)
        XCTAssertEqual(Treemap.layout([0, 0], in: CGRect(x: 0, y: 0, width: 10, height: 10)), [.zero, .zero])
        XCTAssertEqual(Treemap.layout([1], in: .zero), [.zero])
    }

    func testPackageTypes() {
        XCTAssertTrue(PackageTypes.isPackage(name: "Safari.app"))
        XCTAssertTrue(PackageTypes.isPackage(name: "Photos Library.PhotosLibrary"))
        XCTAssertFalse(PackageTypes.isPackage(name: ".app"))
        XCTAssertFalse(PackageTypes.isPackage(name: "app"))
        XCTAssertFalse(PackageTypes.isPackage(name: "folder.with.dots"))
        XCTAssertFalse(PackageTypes.isPackage(name: "com.utmapp.UTM"))
        XCTAssertFalse(PackageTypes.isPackage(name: "com.example.app"))
        XCTAssertTrue(PackageTypes.isPackage(name: "com.example.helper.xpc"))
        XCTAssertTrue(PackageTypes.isPackage(name: "Version 1.2.3.app"))
    }
}
