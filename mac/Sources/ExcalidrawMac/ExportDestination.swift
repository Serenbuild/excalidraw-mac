import Foundation
import Darwin

/// Keep incomplete downloads separate and on the same file system as the destination.
final class ExportDestination {
    private let target: URL
    private let directory: URL
    let staging: URL

    init(_ target: URL) throws {
        self.target = target
        directory = target.deletingLastPathComponent()
            .appendingPathComponent(".export-" + UUID().uuidString, isDirectory: true)
        staging = directory.appendingPathComponent("payload")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    }

    func publish() throws {
        let info = try staging.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? 0) > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // A same-volume rename replaces the old file in one operation, or leaves it intact.
        guard Darwin.rename(staging.path, target.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}

func acceptsEditorMessage(mainFrame: Bool, url: URL?) -> Bool {
    guard mainFrame, let url else { return false }
    return url.scheme == WebAssetSchemeHandler.scheme && url.host == WebAssetSchemeHandler.host
        && url.path == "/index.html" && url.port == nil && url.user == nil && url.password == nil
}
