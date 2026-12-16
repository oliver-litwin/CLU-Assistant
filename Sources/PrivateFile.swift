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
        // O_EXCL + 0600: the file is created owner-only, never at the umask default.
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw posixError(errno, path: target.path) }
        let written = writeAll(fd, data) && fsync(fd) == 0
        let writeErrno = errno
        close(fd)
        guard written else {
            unlink(tmp.path)
            throw posixError(writeErrno, path: target.path)
        }
        if rename(tmp.path, target.path) != 0 {
            let code = errno
            unlink(tmp.path)
            throw posixError(code, path: target.path)
        }
    }

    static func write(_ text: String, to url: URL) throws {
        try write(Data(text.utf8), to: url)
    }

    /// Appends to the end of a file, creating it owner-only (0600) if needed.
    /// O_APPEND makes each write land at the end even if another writer has
    /// appended in between.
    static func append(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        }
        let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
        guard fd >= 0 else { throw posixError(errno, path: url.path) }
        defer { close(fd) }
        guard writeAll(fd, data), fsync(fd) == 0 else { throw posixError(errno, path: url.path) }
    }
}

private func writeAll(_ fd: Int32, _ data: Data) -> Bool {
    data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> Bool in
        guard let base = buffer.baseAddress else { return true }
        var offset = 0
        while offset < buffer.count {
            let n = write(fd, base + offset, buffer.count - offset)
            if n < 0 {
                if errno == EINTR { continue }
                return false
            }
            offset += n
        }
        return true
    }
}

private func posixError(_ code: Int32, path: String) -> Error {
    CocoaError(.fileWriteUnknown, userInfo: [
        NSFilePathErrorKey: path,
        NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    ])
}
