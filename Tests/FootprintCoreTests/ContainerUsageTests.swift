import Foundation
import XCTest

@testable import FootprintCore

final class ContainerUsageTests: XCTestCase {
    private func volume(_ device: String, _ name: String, used: Int64, roles: [String]) -> String {
        let roleList = roles.map { "<string>\($0)</string>" }.joined()
        return """
            <dict>
                <key>CapacityInUse</key><integer>\(used)</integer>
                <key>CapacityQuota</key><integer>0</integer>
                <key>DeviceIdentifier</key><string>\(device)</string>
                <key>Name</key><string>\(name)</string>
                <key>Roles</key><array>\(roleList)</array>
            </dict>
            """
    }

    private func container(capacity: Int64, free: Int64, _ volumes: [String]) -> String {
        """
        <dict>
            <key>CapacityCeiling</key><integer>\(capacity)</integer>
            <key>CapacityFree</key><integer>\(free)</integer>
            <key>Volumes</key><array>\(volumes.joined())</array>
        </dict>
        """
    }

    private var list: Data {
        let small = container(
            capacity: 524_288_000, free: 518_934_528,
            [volume("disk1s2", "xART", used: 20_480, roles: ["xART"])])
        let main = container(
            capacity: 343_073_095_680, free: 103_125_618_688,
            [
                volume("disk2s1", "Macintosh HD", used: 12_644_749_312, roles: ["System"]),
                volume("disk2s5", "Data", used: 218_256_228_352, roles: ["Unknown", "Data"]),
                volume("disk2s6", "VM", used: 20_480, roles: ["VM"]),
                volume("disk2s7", "Extra", used: 4096, roles: []),
            ])
        let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict><key>Containers</key><array>\(small)\(main)</array></dict></plist>
            """
        return Data(plist.utf8)
    }

    func testFindsTheContainerOfAVolume() throws {
        let usage = try XCTUnwrap(ContainerUsage.parse(apfsList: list, deviceID: "disk2s5"))
        XCTAssertEqual(usage.capacity, 343_073_095_680)
        XCTAssertEqual(usage.free, 103_125_618_688)
        XCTAssertEqual(usage.volumes.map(\.deviceID), ["disk2s1", "disk2s5", "disk2s6", "disk2s7"])
        XCTAssertEqual(usage.volumes.map(\.role), [.system, .data, .virtualMemory, .other])
        XCTAssertEqual(usage.volumes[1].used, 218_256_228_352)
        XCTAssertEqual(usage.volumes[0].name, "Macintosh HD")
    }

    func testSnapshotDeviceBelongsToItsVolume() {
        let usage = ContainerUsage.parse(apfsList: list, deviceID: "disk2s1s1")
        XCTAssertEqual(usage?.capacity, 343_073_095_680)
        XCTAssertEqual(ContainerUsage.volumeDeviceID("disk12s3s1"), "disk12s3")
        XCTAssertEqual(ContainerUsage.volumeDeviceID("disk12s3"), "disk12s3")
        XCTAssertEqual(ContainerUsage.volumeDeviceID("disk4"), "disk4")
    }

    func testUnknownDeviceAndBadInput() {
        XCTAssertNil(ContainerUsage.parse(apfsList: list, deviceID: "disk9s1"))
        XCTAssertNil(ContainerUsage.parse(apfsList: list, deviceID: ""))
        XCTAssertNil(ContainerUsage.parse(apfsList: Data("not a plist".utf8), deviceID: "disk2s5"))
    }
}
