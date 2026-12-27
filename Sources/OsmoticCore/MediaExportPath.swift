import Foundation

public enum MediaExportPath {
    public static func destination(for file: CameraFile, root: URL) -> URL {
        root.appendingPathComponent(file.localName)
    }
}
