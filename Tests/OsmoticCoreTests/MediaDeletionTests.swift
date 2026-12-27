import Foundation
import Testing

@testable import OsmoticCore

struct MediaDeletionTests {
    private func file(handle: Int = 0x42c70, name: String = "DJI_20261201120000_0001_D.MP4") -> CameraFile {
        var f = CameraFile(path: "DCIM/DJI_001/\(name)", thumbPath: "", handle: handle, sizeBytes: 123, mediaType: 3)
        f.storageKnown = true
        return f
    }

    @Test func validatesOnlyUniqueActualHandlesAndUnchangedOriginals() throws {
        let original = file()
        try MediaDeletion.validate([original], against: [original])
        var inferred = original
        inferred.cmdHandle = inferred.handle
        inferred.handle = 0
        #expect(throws: MediaDeletionError.self) { try MediaDeletion.validate([inferred], against: [inferred]) }
        var shared = original
        shared.handleShared = true
        #expect(throws: MediaDeletionError.self) { try MediaDeletion.validate([shared], against: [shared]) }
        let duplicate = file(name: "DJI_20261201120000_0002_D.MP4")
        #expect(throws: MediaDeletionError.self) { try MediaDeletion.validate([original], against: [original, duplicate]) }
        var changed = original
        changed.sizeBytes += 1
        #expect(throws: MediaDeletionError.self) { try MediaDeletion.validate([original], against: [changed]) }
        changed = original
        changed.storageKnown = false
        #expect(throws: MediaDeletionError.self) { try MediaDeletion.validate([changed], against: [changed]) }
        #expect(throws: MediaDeletionError.self) { try MediaDeletion.validate([], against: [original]) }
    }

    @Test func singleHandleWirePayloadAndCounter() {
        #expect(MediaDeletion.payload(handle: 0x1234_5678, counter: 1) == [UInt8](hex: "017856341201000000000100000001010000"))
        #expect(MediaDeletion.payload(handle: 0x1234_5678, counter: 2) == [UInt8](hex: "017856341202000000000100000001010000"))
    }

    @Test func onlyAcceptsCrcValidMatchingSequenceReplyFromCamera() {
        let valid = DjiMessage(target: 0x0201, id: 20, type: 0x2800C0, payload: [0, 0])
        #expect(MediaDeletion.replyStatus(in: [valid.encode()], sequence: 20) == 0)
        #expect(MediaDeletion.replyStatus(in: [valid.encode()], sequence: 21) == nil)
        var wrong = valid
        wrong.target = 0x0102
        #expect(MediaDeletion.replyStatus(in: [wrong.encode()], sequence: 20) == nil)
        wrong = valid
        wrong.type = 0x280040
        #expect(MediaDeletion.replyStatus(in: [wrong.encode()], sequence: 20) == nil)
        var corrupt = valid.encode()
        corrupt[11] = 4
        #expect(MediaDeletion.replyStatus(in: [corrupt], sequence: 20) == nil)
        wrong = valid
        wrong.payload = [0xD6]
        #expect(MediaDeletion.replyStatus(in: [wrong.encode()], sequence: 20) == 0xD6)
        wrong.payload = []
        #expect(MediaDeletion.replyStatus(in: [wrong.encode()], sequence: 20) == nil)
    }

}

struct CardDeletionTests {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("card-delete-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("DCIM/DJI_001"), withIntermediateDirectories: true)
        return root.resolvingSymlinksInPath()
    }

    private func write(_ relative: String, on root: URL, text: String = "synthetic media") throws {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    @Test func confirmationPlanDoesNotDeleteAndOnlyExactSameDirectoryCompanionsAreRemoved() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        for path in [
            "DCIM/DJI_001/test.MP4", "DCIM/DJI_001/test.WAV", "DCIM/DJI_001/test.LRF",
            "DCIM/DJI_001/test_2.MP4", "DCIM/DJI_002/test.WAV", "exported/test.MP4",
        ] {
            try write(path, on: root)
        }
        let file = try #require(CardScanner.files(on: root).first { $0.name == "test.MP4" })
        let plan = try CardDeletion.prepare([file], on: root)
        #expect(plan.fileCount == 3)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(file.path).path))
        let result = CardDeletion.execute(plan)
        #expect(result.failure == nil)
        #expect(result.deletedIDs == [file.id])
        #expect(result.removedPaths.count == 3)
        for path in ["DCIM/DJI_001/test_2.MP4", "DCIM/DJI_002/test.WAV", "exported/test.MP4"] {
            #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path))
        }
    }

    @Test func changedFileAbortsEntirePlanBeforeAnyDeletion() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("DCIM/DJI_001/test.MP4", on: root)
        try write("DCIM/DJI_001/test.WAV", on: root)
        let plan = try CardDeletion.prepare(CardScanner.files(on: root), on: root)
        try write("DCIM/DJI_001/test.MP4", on: root, text: "replacement with different size")
        let result = CardDeletion.execute(plan)
        #expect(result.failure != nil && result.removedPaths.isEmpty)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("DCIM/DJI_001/test.WAV").path))
    }

    @Test func rejectsTraversalAndSymlinkedFilesOrDirectories() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("DCIM/DJI_001/test.MP4", on: root)
        let original = try #require(CardScanner.files(on: root).first)
        for path in ["../test.MP4", "/DCIM/DJI_001/test.MP4", "DCIM/../test.MP4"] {
            var bad = original
            bad.path = path
            #expect(throws: (any Error).self) { try CardDeletion.prepare([bad], on: root) }
        }
        let link = root.appendingPathComponent("DCIM/DJI_001/test.WAV")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent(original.path))
        #expect(throws: (any Error).self) { try CardDeletion.prepare([original], on: root) }
        try FileManager.default.removeItem(at: link)
        let plan = try CardDeletion.prepare([original], on: root)
        let dir = root.appendingPathComponent("DCIM/DJI_001")
        let moved = root.appendingPathComponent("kept")
        try FileManager.default.moveItem(at: dir, to: moved)
        try FileManager.default.createSymbolicLink(at: dir, withDestinationURL: moved)
        #expect(CardDeletion.execute(plan).failure != nil)
        #expect(FileManager.default.fileExists(atPath: moved.appendingPathComponent("test.MP4").path))
    }

    @Test func selectedRawAndJpegCompanionAreDeduplicated() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("DCIM/DJI_001/test.JPG", on: root)
        try write("DCIM/DJI_001/test.DNG", on: root)
        let files = CardScanner.files(on: root)
        let plan = try CardDeletion.prepare(files, on: root)
        #expect(plan.fileCount == 2)
        let result = CardDeletion.execute(plan)
        #expect(result.deletedIDs.count == 2 && result.failure == nil)
    }
}

@Suite(.serialized) struct CameraDeletionSessionTests {
    private func session(_ camera: FakeCamera) -> CameraSession {
        var model = CameraModel.resolve(modelId: 0x0020, name: "OsmoPocket3")
        model.datalinkPort = camera.port
        model.tcpPoke = false
        return CameraSession(ip: "127.0.0.1", model: model, interfaceName: nil, log: { _ in })
    }

    @Test(.timeLimit(.minutes(1))) func confirmsSequentialSingleFileDeletes() async throws {
        let cam = try FakeCamera(manifest: try fixture("op3_15.bin"), refusePlaybackCommand: false)
        defer { cam.stop() }
        let s = session(cam)
        let library = await s.connect()
        let selected = Array(library.files.filter { $0.handle > 0 && !$0.handleShared && $0.isVideo }.prefix(2))
        #expect(selected.count == 2)
        let result = await s.deleteOriginals(selected)
        await s.close()
        #expect(result.failure == nil)
        #expect(result.deletedIDs == Set(selected.map(\.id)))
        #expect(
            cam.deletePayloads
                == selected.enumerated().map { MediaDeletion.payload(handle: $0.element.handle, counter: $0.offset + 1) })
    }

    @Test(.timeLimit(.minutes(1))) func stopsAfterRefusalAndReportsOnlyConfirmedFiles() async throws {
        let cam = try FakeCamera(
            manifest: try fixture("op3_15.bin"), refusePlaybackCommand: false, deletionReplies: [0, 0xD6, 0])
        defer { cam.stop() }
        let s = session(cam)
        let library = await s.connect()
        let selected = Array(library.files.filter { $0.handle > 0 && !$0.handleShared && $0.isVideo }.prefix(3))
        let result = await s.deleteOriginals(selected)
        await s.close()
        #expect(result.failure != nil && !result.uncertain)
        #expect(result.deletedIDs == [selected[0].id])
        #expect(cam.deletePayloads.count == 2)
    }

    @Test(.timeLimit(.minutes(1))) func neverRetriesAnUnacknowledgedDeleteEvenOnAnotherCall() async throws {
        let cam = try FakeCamera(manifest: try fixture("op3_15.bin"), refusePlaybackCommand: false, deletionReplies: [nil])
        defer { cam.stop() }
        let s = session(cam)
        let library = await s.connect()
        let selected = Array(library.files.filter { $0.handle > 0 && !$0.handleShared && $0.isVideo }.prefix(2))
        let result = await s.deleteOriginals(selected)
        let again = await s.deleteOriginals(selected)
        await s.close()
        #expect(result.uncertain && again.uncertain)
        #expect(result.deletedIDs.isEmpty)
        #expect(cam.deletePayloads.count == 1)
    }

    @Test(.timeLimit(.minutes(1))) func rejectsIncompleteFreshCatalogWithoutSendingAnyDelete() async throws {
        let cam = try FakeCamera(
            manifest: try fixture("op3_15.bin"), refusePlaybackCommand: false, deletionManifest: [45, 0, 0, 0])
        defer { cam.stop() }
        let s = session(cam)
        let library = await s.connect()
        let selected = Array(library.files.filter { $0.handle > 0 && !$0.handleShared && $0.isVideo }.prefix(1))
        let result = await s.deleteOriginals(selected)
        await s.close()
        #expect(result.failure != nil && !result.uncertain)
        #expect(cam.deletePayloads.isEmpty)
    }
}
