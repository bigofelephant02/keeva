import Foundation
private enum Failure: Error { case invariant }
@main struct CredentialKeyfileProbe {
    static func check(_ value: Bool) throws { if !value { throw Failure.invariant } }
    static func main() {
        do {
            let vault = URL(fileURLWithPath: "/synthetic-credential-policy/合成.kdbx")
            for path in ["/synthetic-credential-policy/合成.kdbx", "/SYNTHETIC-CREDENTIAL-POLICY/合成.kdbx", "/synthetic-credential-policy/.keeplune-transaction.new", "/different/.keeplune-backup-synthetic.kdbx", "/synthetic-credential-policy/.keeplune-backup-synthetic.kdbx"] {
                try check(!NativeCredentialKeyfilePolicy.isSafeLocation(keyfile: URL(fileURLWithPath: path), vault: vault))
            }
            for path in ["/synthetic-credential-policy/private.keyx", "/different/合成.kdbx"] {
                try check(NativeCredentialKeyfilePolicy.isSafeLocation(keyfile: URL(fileURLWithPath: path), vault: vault))
            }
            try check(!NativeCredentialKeyfilePolicy.isSafeLocation(
                keyfile: URL(fileURLWithPath: "/synthetic-credential-policy/cafe\u{301}.kdbx"),
                vault: URL(fileURLWithPath: "/synthetic-credential-policy/caf\u{e9}.kdbx")))
            func observation(_ device: UInt64,_ inode: UInt64) -> FileObservation {
                FileObservation(device: device, inode: inode, size: 32, modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0, sha256: Data())
            }
            try check(!NativeCredentialKeyfilePolicy.isDifferentFile(keyfile: observation(1,2), vault: observation(1,2)))
            try check(NativeCredentialKeyfilePolicy.isDifferentFile(keyfile: observation(1,3), vault: observation(1,2)))
            try check(NativeCredentialKeyfilePolicy.isDifferentFile(keyfile: observation(2,2), vault: observation(1,2)))
            print("PASS: credential keyfile rejects vault identity and managed names, preserves unrelated selections")
        } catch { FileHandle.standardError.write(Data("CREDENTIAL_KEYFILE_POLICY_FAILURE\n".utf8)); exit(1) }
    }
}
