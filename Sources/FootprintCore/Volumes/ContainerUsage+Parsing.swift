import Foundation

extension ContainerUsage {
    /// Reads `diskutil apfs list -plist` and returns the container that holds `deviceID`.
    public static func parse(apfsList: Data, deviceID: String) -> ContainerUsage? {
        let wanted = volumeDeviceID(deviceID)
        guard let list = try? PropertyListDecoder().decode(APFSList.self, from: apfsList),
            let container = list.containers.first(where: { container in
                container.volumes?.contains { $0.deviceID == wanted } ?? false
            }),
            let capacity = container.capacity, let free = container.free
        else { return nil }

        let volumes = (container.volumes ?? []).compactMap { volume -> Volume? in
            guard let device = volume.deviceID else { return nil }
            let role = (volume.roles ?? []).lazy
                .compactMap { Volume.Role(rawValue: $0) }
                .first { $0 != .other }
            return Volume(
                deviceID: device, name: volume.name ?? device, role: role ?? .other, used: volume.used ?? 0)
        }
        return ContainerUsage(capacity: capacity, free: free, volumes: volumes)
    }

    public static func load(deviceID: String) async -> ContainerUsage? {
        let result = try? await CommandRunner.run("/usr/sbin/diskutil", ["apfs", "list", "-plist"])
        guard let result, result.status == 0 else { return nil }
        return parse(apfsList: result.output, deviceID: deviceID)
    }

    /// The startup disk runs from a snapshot: `disk2s1s1` belongs to the volume `disk2s1`.
    static func volumeDeviceID(_ deviceID: String) -> String {
        let parts = deviceID.split(separator: "s", omittingEmptySubsequences: false)
        // "disk2s1s1" splits into "di", "k2", "1" and "1".
        guard deviceID.hasPrefix("disk"), parts.count > 3 else { return deviceID }
        return parts.prefix(3).joined(separator: "s")
    }
}

private struct APFSList: Decodable {
    struct Container: Decodable {
        var capacity: Int64?
        var free: Int64?
        var volumes: [Volume]?

        enum CodingKeys: String, CodingKey {
            case capacity = "CapacityCeiling"
            case free = "CapacityFree"
            case volumes = "Volumes"
        }
    }

    struct Volume: Decodable {
        var deviceID: String?
        var name: String?
        var roles: [String]?
        var used: Int64?

        enum CodingKeys: String, CodingKey {
            case deviceID = "DeviceIdentifier"
            case name = "Name"
            case roles = "Roles"
            case used = "CapacityInUse"
        }
    }

    var containers: [Container]

    enum CodingKeys: String, CodingKey {
        case containers = "Containers"
    }
}
