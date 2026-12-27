import Darwin
import Foundation

public struct CardDeletionPlan: Sendable {
    fileprivate struct Identity: Sendable, Equatable {
        let device: Int32
        let inode: UInt64
        let size: Int64
        let modifiedSeconds: Int
        let modifiedNanos: Int
        let changedSeconds: Int
        let changedNanos: Int

        init(_ value: stat) {
            device = value.st_dev
            inode = value.st_ino
            size = value.st_size
            modifiedSeconds = value.st_mtimespec.tv_sec
            modifiedNanos = value.st_mtimespec.tv_nsec
            changedSeconds = value.st_ctimespec.tv_sec
            changedNanos = value.st_ctimespec.tv_nsec
        }

        func sameObject(_ other: Identity) -> Bool { device == other.device && inode == other.inode }
    }

    fileprivate struct Entry: Sendable {
        let path: String
        let identity: Identity
    }

    fileprivate let volume: URL
    fileprivate let root: Identity
    fileprivate let entries: [Entry]
    fileprivate let originals: [String: String]
    public var fileCount: Int { entries.count }
}

public enum CardDeletion {
    public static func prepare(_ files: [CameraFile], on volume: URL) throws -> CardDeletionPlan {
        guard !files.isEmpty, volume.standardizedFileURL.path == volume.resolvingSymlinksInPath().standardizedFileURL.path else {
            throw MediaDeletionError.unsafeSelection
        }
        let root = try openRoot(volume)
        defer { close(root) }
        let rootID = try identity(root)
        var paths = Set<String>()
        var entries: [CardDeletionPlan.Entry] = []
        var originals: [String: String] = [:]
        for file in files {
            guard CardScanner.mainExts.contains(file.ext) else { throw MediaDeletionError.unsafeSelection }
            let main = try fileIdentity(file.path, root: root)
            guard main.size == file.sizeBytes else { throw MediaDeletionError.sourceChanged }
            originals[file.id] = file.path
            let directory = (file.path as NSString).deletingLastPathComponent
            let stem = (file.name as NSString).deletingPathExtension
            var extensions = ["WAV", "LRF", "LRV"]
            if ["JPG", "JPEG"].contains(file.ext) { extensions.append("DNG") }
            for ext in extensions {
                let path = "\(directory)/\(stem).\(ext)"
                if paths.contains(path) { continue }
                do {
                    let id = try fileIdentity(path, root: root)
                    entries.append(.init(path: path, identity: id))
                    paths.insert(path)
                } catch let error as POSIXError where error.code == .ENOENT {
                    continue
                }
            }
            if paths.insert(file.path).inserted { entries.append(.init(path: file.path, identity: main)) }
        }
        return CardDeletionPlan(volume: volume, root: rootID, entries: entries, originals: originals)
    }

    public static func execute(_ plan: CardDeletionPlan) -> MediaDeletionResult {
        var result = MediaDeletionResult()
        do {
            let root = try openRoot(plan.volume)
            defer { close(root) }
            guard try plan.root.sameObject(identity(root)) else { throw MediaDeletionError.sourceChanged }
            for entry in plan.entries {
                guard try fileIdentity(entry.path, root: root) == entry.identity else { throw MediaDeletionError.sourceChanged }
            }
            for entry in plan.entries {
                try withParent(entry.path, root: root) { parent, name in
                    guard try fileIdentity(name, parent: parent) == entry.identity else { throw MediaDeletionError.sourceChanged }
                    guard unlinkat(parent, name, 0) == 0 else { throw posixError() }
                }
                result.removedPaths.insert(entry.path)
            }
        } catch { result.failure = error.localizedDescription }
        result.deletedIDs = Set(plan.originals.filter { result.removedPaths.contains($0.value) }.map(\.key))
        return result
    }

    private static func openRoot(_ volume: URL) throws -> Int32 {
        let fd = open(volume.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw posixError() }
        return fd
    }

    private static func identity(_ fd: Int32) throws -> CardDeletionPlan.Identity {
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw posixError() }
        return .init(info)
    }

    private static func fileIdentity(_ name: String, parent: Int32) throws -> CardDeletionPlan.Identity {
        var info = stat()
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw posixError() }
        guard (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1 else { throw MediaDeletionError.unsafeSelection }
        return .init(info)
    }

    private static func fileIdentity(_ path: String, root: Int32) throws -> CardDeletionPlan.Identity {
        try withParent(path, root: root) { try fileIdentity($1, parent: $0) }
    }

    private static func withParent<T>(_ path: String, root: Int32, body: (Int32, String) throws -> T) throws -> T {
        let parts = path.components(separatedBy: "/")
        guard parts.count >= 3, parts[0] == "DCIM",
            parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0") })
        else {
            throw MediaDeletionError.unsafeSelection
        }
        var parent = dup(root)
        guard parent >= 0 else { throw posixError() }
        defer { close(parent) }
        for part in parts.dropLast() {
            let next = openat(parent, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard next >= 0 else { throw posixError() }
            close(parent)
            parent = next
        }
        return try body(parent, parts.last!)
    }

    private static func posixError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
