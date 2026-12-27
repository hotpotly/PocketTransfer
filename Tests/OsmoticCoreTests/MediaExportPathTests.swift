import Foundation
import Testing

@testable import OsmoticCore

struct MediaExportPathTests {
    @Test func exportsDirectlyWithoutDateFolders() {
        let root = URL(fileURLWithPath: "/chosen/destination")
        let file = CameraFile(path: "DCIM/DJI_001/DJI_20261201120000_0001_D.MP4", thumbPath: "")
        #expect(MediaExportPath.destination(for: file, root: root).path == "/chosen/destination/DJI_20261201120000_0001_D.MP4")
        let unsafe = CameraFile(path: "../clip.MP4", thumbPath: "")
        #expect(MediaExportPath.destination(for: unsafe, root: root).deletingLastPathComponent().path == root.path)
    }
}
