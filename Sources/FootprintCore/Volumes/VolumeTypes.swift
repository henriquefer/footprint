import Foundation

/// A mounted disk, as the person sees it in Finder.
public struct VolumeInfo: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case startup
        case internalDisk
        case external
        case network
        case diskImage
    }

    public var id: String { mountPath }
    public let name: String
    /// Where Finder shows the volume: `/` or `/Volumes/Backup`.
    public let mountPath: String
    /// Where a scan starts. For the startup disk this is the writable data volume.
    public let scanPath: String
    /// The device of `scanPath`, for example `disk3s5`. Empty for a network volume.
    public let deviceID: String
    public let kind: Kind
    /// For example `APFS` or `ExFAT`.
    public let fileSystem: String
    public let capacity: Int64
    /// Bytes that are free now.
    public let free: Int64
    /// Bytes that macOS deletes by itself when an app needs space. They count as used.
    public let purgeable: Int64
    public let isReadOnly: Bool

    public var used: Int64 { max(0, capacity - free) }

    public init(
        name: String, mountPath: String, scanPath: String, deviceID: String, kind: Kind,
        fileSystem: String, capacity: Int64, free: Int64, purgeable: Int64, isReadOnly: Bool
    ) {
        self.name = name
        self.mountPath = mountPath
        self.scanPath = scanPath
        self.deviceID = deviceID
        self.kind = kind
        self.fileSystem = fileSystem
        self.capacity = capacity
        self.free = free
        self.purgeable = purgeable
        self.isReadOnly = isReadOnly
    }
}

/// The space of one APFS container. All its volumes share the same free space.
public struct ContainerUsage: Sendable, Hashable {
    public struct Volume: Sendable, Hashable, Identifiable {
        public enum Role: String, Sendable {
            case system = "System"
            case data = "Data"
            case preboot = "Preboot"
            case recovery = "Recovery"
            /// Swap files and the sleep image.
            case virtualMemory = "VM"
            case update = "Update"
            /// Any other role, and volumes without a role.
            case other = ""
        }

        public var id: String { deviceID }
        public let deviceID: String
        public let name: String
        public let role: Role
        public let used: Int64

        public init(deviceID: String, name: String, role: Role, used: Int64) {
            self.deviceID = deviceID
            self.name = name
            self.role = role
            self.used = used
        }
    }

    public let capacity: Int64
    public let free: Int64
    public let volumes: [Volume]

    /// Space that belongs to the container and to no volume: file system metadata.
    public var overhead: Int64 { max(0, capacity - free - volumes.reduce(0) { $0 + $1.used }) }

    public init(capacity: Int64, free: Int64, volumes: [Volume]) {
        self.capacity = capacity
        self.free = free
        self.volumes = volumes
    }
}

/// A frozen copy of a volume. It keeps the blocks of files that were deleted after its creation.
public struct LocalSnapshot: Identifiable, Hashable, Sendable {
    public enum Origin: Sendable {
        /// A local snapshot that Time Machine makes each hour.
        case timeMachine
        /// A finished backup on a Time Machine disk.
        case timeMachineBackup
        case systemUpdate
        case other
    }

    public let id: String
    public let name: String
    public let origin: Origin
    public let date: Date?
    /// macOS can delete the snapshot by itself when space is low.
    public let isPurgeable: Bool

    public init(id: String, name: String, origin: Origin, date: Date?, isPurgeable: Bool) {
        self.id = id
        self.name = name
        self.origin = origin
        self.date = date
        self.isPurgeable = isPurgeable
    }
}

/// A folder that a cloud service keeps in sync.
public struct CloudFolder: Identifiable, Hashable, Sendable {
    public enum Service: Hashable, Sendable {
        /// iCloud Drive itself, or the Desktop and Documents folders when iCloud syncs them.
        case iCloudDrive
        /// The iCloud documents of one app.
        case iCloudApp
        /// Dropbox, Google Drive, OneDrive and similar services.
        case thirdParty
    }

    public var id: String { path }
    public let name: String
    public let path: String
    public let service: Service

    public init(name: String, path: String, service: Service) {
        self.name = name
        self.path = path
        self.service = service
    }
}
