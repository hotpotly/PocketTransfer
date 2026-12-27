import Foundation

public struct MediaDeletionResult: Sendable {
    public var deletedIDs: Set<String> = []
    public var removedPaths: Set<String> = []
    public var failure: String?
    public var uncertain = false

    public init() {}
}

public enum MediaDeletionError: Error, LocalizedError {
    case unsafeSelection, sourceChanged, incompleteCatalog, unavailable
    case rejected(Int)
    case unknown

    public var errorDescription: String? {
        switch self {
        case .unsafeSelection: String(localized: "These originals cannot be identified safely. Nothing was deleted.")
        case .sourceChanged: String(localized: "The source changed. Reload the library before deleting.")
        case .incompleteCatalog: String(localized: "The camera's file list could not be verified. Nothing was deleted.")
        case .unavailable: String(localized: "The camera is not ready for deletion. Reconnect and try again.")
        case .rejected(let status): String(localized: "The camera refused deletion (code \(status)).")
        case .unknown:
            String(
                localized:
                    "The camera did not confirm deletion. The file may already be gone. Reconnect to check; no retry was sent.")
        }
    }
}

public enum MediaDeletion {
    public static func validate(_ selected: [CameraFile], against catalog: [CameraFile]) throws {
        guard !selected.isEmpty, Set(selected.map(\.id)).count == selected.count else {
            throw MediaDeletionError.unsafeSelection
        }
        for f in selected {
            guard f.storageKnown, (0...1).contains(f.storage), f.handle > 0, f.handle <= Int(UInt32.max),
                !f.handleShared, !f.isPanorama, !f.isBurst,
                ["MP4", "MOV", "JPG", "JPEG", "DNG", "HEIC"].contains(f.ext),
                catalog.filter({ $0.handle == f.handle }).count == 1,
                let current = catalog.first(where: { $0.id == f.id }),
                current.storageKnown, !current.handleShared, current.handle == f.handle,
                current.sizeBytes == f.sizeBytes, current.mediaType == f.mediaType
            else { throw MediaDeletionError.unsafeSelection }
        }
    }

    static func payload(handle: Int, counter: Int) -> [UInt8] {
        [1] + LE.u32(handle) + LE.u32(counter) + [0] + LE.u32(1) + [1, 1, 0, 0]
    }

    static func replyStatus(in datagrams: [[UInt8]], sequence: Int) -> Int? {
        for data in datagrams {
            for f in DumlScanner.frames(in: data) where f.cmdSet == 0 && f.cmdId == 0x28 {
                guard let m = DjiMessage(frame: Array(data[f.start..<(f.start + f.length)])),
                    m.id == sequence, m.sender == 1, m.receiver == 2, m.flags & 0x80 != 0,
                    !m.payload.isEmpty
                else { continue }
                return m.payload.count >= 2 ? m.payload.u16le(0) : Int(m.payload[0])
            }
        }
        return nil
    }
}
