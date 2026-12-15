import Foundation

// =============================================================================
//  PrivateFile.swift
//  ---------------------------------------------------------------------------
//  Writes personal data so that it is readable by this user only from the
//  first byte (no brief window at the default 0644), and atomically, so a
//  crash mid-write never leaves half a file behind.
// =============================================================================

enum PrivateFile {

    static func write(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        // Write through a symlink (e.g. a memory file kept in iCloud Drive)
        // rather than replacing the link with a regular file.
        let target = url.resolvingSymlinksInPath()
        let dir = target.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        }
        let tmp = dir.appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: target.path])
        }
        if rename(tmp.path, target.path) != 0 {
            let code = errno
            try? fm.removeItem(at: tmp)
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: target.path,
                                                           NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)])
        }
    }

    static func write(_ text: String, to url: URL) throws {
        try write(Data(text.utf8), to: url)
    }
}
