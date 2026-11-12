import Foundation
import Darwin
import CryptoKit

/// An error after publication cannot be reported as a retryable failed write.
enum SelectedVaultReplacementFailure: Error {
    case commitUncertain
}

/// A single coordinated file operation. The caller supplies the current
/// file scope, expected observation, and its own publication/revocation gate.
enum SelectedVaultReplacement {
    static func replace(
        at url: URL,
        matching expected: FileObservation,
        encrypted: Data,
        publish: (_ replace: () throws -> Void) throws -> Void
    ) throws -> FileObservation {
        guard url.isFileURL, !encrypted.isEmpty,
              encrypted.count <= NativeFileAccess.maxSnapshotBytes else {
            throw FileAccessFailure.invalidGrant
        }
        try NativeFileAccess.requireRegularFile(url)
        let replacementDirectory = try FileManager.default.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: url,
            create: true
        )
        defer { try? FileManager.default.removeItem(at: replacementDirectory) }
        let staged = replacementDirectory.appendingPathComponent("encrypted-candidate")
        try stage(encrypted, at: staged)
        let hash = Data(SHA256.hash(data: encrypted))

        var coordinationError: NSError?
        var result: Result<FileObservation, Error>?
        var published = false
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: url, options: .forReplacing, error: &coordinationError
        ) { coordinated in
            result = Result {
                guard coordinated.standardizedFileURL == url.standardizedFileURL else {
                    throw FileAccessFailure.conflict
                }
                guard try NativeFileAccess.readBounded(coordinated).observation == expected else {
                    throw FileAccessFailure.conflict
                }
                try publish {
                    guard !published else { throw SelectedVaultReplacementFailure.commitUncertain }
                    guard renamex_np(staged.path, coordinated.path, 0) == 0 else {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                    published = true
                }
                guard published else { throw FileAccessFailure.revoked }
                let observed = try NativeFileAccess.readBounded(coordinated).observation
                guard observed.sha256 == hash else {
                    throw SelectedVaultReplacementFailure.commitUncertain
                }
                return observed
            }
        }
        do {
            if let coordinationError { throw FileAccessFailure.coordination(coordinationError) }
            guard let result else { throw FileAccessFailure.unavailable }
            return try result.get()
        } catch {
            if published { throw SelectedVaultReplacementFailure.commitUncertain }
            throw error
        }
    }

    private static func stage(_ encrypted: Data, at url: URL) throws {
        let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { Darwin.close(fd) }
        try encrypted.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { throw FileAccessFailure.invalidGrant }
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, base.advanced(by: offset), buffer.count - offset)
                if written < 0, errno == EINTR { continue }
                guard written > 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                offset += written
            }
        }
        guard fsync(fd) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
