import Foundation
import Darwin
import KeepluneNative

private enum Failed: Error { case invariant(Int) }
private func check(_ value: Bool, line: Int = #line) throws { if !value { throw Failed.invariant(line) } }
private final class Scope: DirectoryWriteScopeBackend, @unchecked Sendable {
    let url: URL
    private let mutex = NSLock()
    private var allowed = true
    init(_ url: URL) { self.url = url }
    func allow(_ value: Bool) { mutex.lock(); allowed = value; mutex.unlock() }
    func resolveWrite(_ data: Data) throws -> (url: URL, stale: Bool) { (url, false) }
    func startWrite(_ url: URL) -> Bool { mutex.lock(); defer { mutex.unlock() }; return allowed }
    func stopWrite(_ url: URL) {}
}
private func source(_ host: UInt64, _ encrypted: Data) throws -> UInt64 {
    var source: UInt64 = 0, version: UInt64 = 0, ticket = KlSourceReadTicket()
    try check(kl_source_create(host, &source) == KL_OK)
    try check(kl_source_read_begin(host, source, &ticket) == KL_OK)
    try check(encrypted.withUnsafeBytes { kl_source_read_publish(host, ticket, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, &version) } == KL_OK)
    return source
}
private func entry(_ host: UInt64, _ token: KlSessionToken) throws -> String {
    var buffer = [UInt8](repeating: 0, count: 65536), count = 0
    try check(buffer.withUnsafeMutableBufferPointer { kl_entries_page(host, token, 0, 1, $0.baseAddress, $0.count, &count) } == KL_OK)
    let object = try JSONSerialization.jsonObject(with: Data(buffer.prefix(count))) as? [String: Any]
    guard let entries = object?["entries"] as? [[String: Any]], let id = entries.first?["id"] as? String else { throw Failed.invariant(#line) }
    return id
}
private func groups(_ host: UInt64, _ token: KlSessionToken) throws -> [[String: Any]] {
    var buffer = [UInt8](repeating: 0, count: 2 * 1024 * 1024), count = 0
    try check(buffer.withUnsafeMutableBufferPointer { kl_groups_page(host, token, 0, 100, $0.baseAddress, $0.count, &count) } == KL_OK)
    let data = try JSONSerialization.jsonObject(with: Data(buffer.prefix(count))) as? [String: Any]
    guard let groups = data?["groups"] as? [[String: Any]] else { throw Failed.invariant(#line) }
    return groups
}
private func history(_ host: UInt64,_ token: KlSessionToken,_ id: String) throws -> [String:Any] {
    var bytes=[UInt8](repeating:0,count:65536),length=0
    let id=Array(id.utf8)
    try check(id.withUnsafeBufferPointer { entry in bytes.withUnsafeMutableBufferPointer { kl_entry_history(host,token,entry.baseAddress,entry.count,0,100,$0.baseAddress,$0.count,&length) } } == KL_OK)
    guard let result=try JSONSerialization.jsonObject(with:Data(bytes.prefix(length))) as? [String:Any] else {throw Failed.invariant(#line)}
    return result
}
@main struct Probe {
    static func main(){
        do{try run()}
        catch Failed.invariant(let line){FileHandle.standardError.write(Data("SAVE_AS_INVARIANT_\(line)\n".utf8));exit(1)}
        catch let failure as NativeCoreFailure{FileHandle.standardError.write(Data("SAVE_AS_CORE_\(failure.status)\n".utf8));exit(1)}
        catch{FileHandle.standardError.write(Data("SAVE_AS_PLATFORM_FAILURE\n".utf8));exit(1)}
    }
    static func run()throws{
        let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true),mode=CommandLine.arguments[2]
        try check(try String(contentsOf:root.appendingPathComponent(".keeplune-interop-fixture"),encoding:.utf8)=="synthetic-only-v1\n")
        try check(["password","combo","keyfile","empty-combo"].contains(mode))
        let p:Data?=mode=="keyfile" ? nil:Data((mode=="empty-combo" ? "":"fixture-only").utf8)
        let k:Data?=mode=="password" ? nil:Data(repeating:7,count:32)
        let original=try Data(contentsOf:root.appendingPathComponent("input.kdbx")),vault=root.appendingPathComponent("rust.kdbx")
        try original.write(to:vault,options:.withoutOverwriting)
        var host:UInt64=0;try check(kl_host_create(&host)==KL_OK);defer{_=kl_host_destroy(host)}
        let sourceID=try source(host,original)
        let access=NativeWriteDirectoryAccess(backend:Scope(root));defer{access.shutdown()}
        let grant=try access.openBookmark(try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0history-synthetic".utf8)))
        try FileManager.default.createDirectory(at:root.appendingPathComponent("private"),withIntermediateDirectories:false)
        let workspace=try NativeRecoveryWorkspace.open(applicationSupport:root.appendingPathComponent("private"),applicationIdentifier:"dev.keeplune.history-probe")
        let identity=try workspace.sourceIdentity(forVaultAt:vault)
        let token=try NativeLocalWriteBinding.unlockSource(host:host,source:sourceID,password:p,keyfile:k)
        let binding=try NativeLocalWriteBinding.bindLegacy(host:host,token:token,name:"rust.kdbx",sourceID:identity,vaultAccess:access,vault:grant,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        guard let group=try groups(host,token).first(where:{$0["name"] as? String=="Nested 合成"}),let groupID=group["id"] as? String else{throw Failed.invariant(#line)}
        var bytes=[UInt8](repeating:0,count:65536),length=0
        let groupBytes=Array(groupID.utf8)
        try check(groupBytes.withUnsafeBufferPointer{g in bytes.withUnsafeMutableBufferPointer{kl_group_entries_page(host,token,g.baseAddress,g.count,0,100,$0.baseAddress,$0.count,&length)}}==KL_OK)
        guard let page=try JSONSerialization.jsonObject(with:Data(bytes.prefix(length))) as? [String:Any],let id=(page["entries"] as? [[String:Any]])?.first?["id"] as? String else{throw Failed.invariant(#line)}

        func edits(_ name: String, _ value: String, _ protected: Bool) throws -> Data {
            try JSONSerialization.data(withJSONObject:[["name":name,"value":value,"protected":protected]])
        }
        try binding.edit(entry:id,fields:edits("Save As edit","synthetic preserved change",true))
        try check(try binding.state().revision==1 && binding.state().saved_revision==0)
        var revision: UInt64 = 91
        try check(kl_session_revision(host,token,&revision)==KL_OK && revision==1)
        let canceled=try NativeSaveAsBinding.prepare(host:host,token:token,revision:1,access:access,capability:grant,name:"canceled.kdbx")
        canceled.cancel()
        do { try canceled.create(); throw Failed.invariant(#line) } catch let error as NativeCoreFailure { try check(error.status==KL_INVALID_HANDLE) }
        try check(try binding.state().revision==1)
        let existing=try NativeSaveAsBinding.prepare(host:host,token:token,revision:1,access:access,capability:grant,name:"rust.kdbx")
        do { try existing.create(); throw Failed.invariant(#line) } catch let error as NativeCoreFailure { try check(error.status==KL_CONFLICT) }
        try check(try existing.state()==3 && Data(contentsOf:vault)==original)
        existing.cancel()
        do { _=try NativeSaveAsBinding.prepare(host:host,token:token,revision:0,access:access,capability:grant,name:"stale.kdbx"); throw Failed.invariant(#line) }
        catch let error as NativeCoreFailure { try check(error.status==KL_CONFLICT) }
        let initialCopyAccess=NativeWriteDirectoryAccess(backend:Scope(root));defer{initialCopyAccess.shutdown()}
        let initialCopyGrant=try initialCopyAccess.openBookmark(try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0copy-initial".utf8)))
        var request=try NativeSaveAsBinding.prepare(host:host,token:token,revision:1,access:initialCopyAccess,capability:initialCopyGrant,name:"copy 合成.kdbx")
        do { try request.finish(recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery); throw Failed.invariant(#line) }
        catch let error as NativeCoreFailure { try check(error.status==KL_CONFLICT) }
        try check(kl_session_revision(host,token,&revision)==KL_OK && revision==1)
        try request.create(); try check(try request.state()==4)
        try check(try binding.state().revision==1 && binding.state().saved_revision==0)
        let replacementAccess=NativeWriteDirectoryAccess(backend:Scope(root));defer{replacementAccess.shutdown()}
        let replacementGrant=try replacementAccess.openBookmark(try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0copy-replacement".utf8)))
        let retainedOldRequest=request
        request=try request.reauthorized(access:replacementAccess,capability:replacementGrant)
        initialCopyAccess.shutdown()
        try check(try request.state()==4 && retainedOldRequest.state()==4)
        let beforeFinish=try NativeLocalWriteBinding.inspectRecovery(sourceID:identity,observed:original,access:workspace.recoveryAccess,capability:workspace.recovery)
        try check(beforeFinish.disposition==1)
        try request.finish(recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        try request.finish(recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        try check(kl_session_revision(host,token,&revision) != KL_OK)
        let afterFinish=try NativeLocalWriteBinding.inspectRecovery(sourceID:identity,observed:original,access:workspace.recoveryAccess,capability:workspace.recovery)
        try check(afterFinish.disposition==0)
        let copy=root.appendingPathComponent("copy 合成.kdbx"), copied=try Data(contentsOf:copy), copiedSource=try source(host,copied)
        try copied.write(to:root.appendingPathComponent("saved-copy.kdbx"),options:.withoutOverwriting)
        let copiedToken=try NativeLocalWriteBinding.unlockSource(host:host,source:copiedSource,password:p,keyfile:k)
        let copiedIdentity=try workspace.sourceIdentity(forVaultAt:copy)
        let continued=try NativeLocalWriteBinding.bindLegacy(host:host,token:copiedToken,name:"copy 合成.kdbx",sourceID:copiedIdentity,vaultAccess:access,vault:grant,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        try continued.edit(entry:id,fields:edits("After Save As","synthetic continued edit",false));try continued.save()
        try Data(contentsOf:copy).write(to:root.appendingPathComponent("continued.kdbx"),options:.withoutOverwriting)
        try check(try Data(contentsOf:vault)==original)
        try check(!FileManager.default.fileExists(atPath:root.appendingPathComponent("stale.kdbx").path))
        try check(!FileManager.default.fileExists(atPath:root.appendingPathComponent("canceled.kdbx").path))
        // A newer draft from an independently restored session must survive
        // finishing an older verified copy, even when the old revision matches.
        var otherHost:UInt64=0;try check(kl_host_create(&otherHost)==KL_OK);defer{_=kl_host_destroy(otherHost)}
        let firstSource=try source(otherHost,original)
        let firstToken=try NativeLocalWriteBinding.unlockSource(host:otherHost,source:firstSource,password:p,keyfile:k)
        let first=try NativeLocalWriteBinding.bindLegacy(host:otherHost,token:firstToken,name:"rust.kdbx",sourceID:identity,vaultAccess:access,vault:grant,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        try first.edit(entry:id,fields:edits("Copied generation","synthetic first draft",false))
        let firstCopy=try NativeSaveAsBinding.prepare(host:otherHost,token:firstToken,revision:1,access:access,capability:grant,name:"older-copy.kdbx")
        try firstCopy.create()
        let restoredSource=try source(otherHost,original)
        let (newer,newerToken)=try NativeLocalWriteBinding.restore(host:otherHost,source:restoredSource,name:"rust.kdbx",sourceID:identity,password:p,keyfile:k,vaultAccess:access,vault:grant,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        let earlierConfirmation=try NativeLocalWriteBinding.observeRecoveryForRetirement(sourceID:identity,access:workspace.recoveryAccess,capability:workspace.recovery)
        try newer.edit(entry:id,fields:edits("Newer generation","synthetic newer draft",true))
        let recoveryName="recovery-"+identity.map{String(format:"%02x",$0)}.joined()+".klr"
        let recoveryFile=root.appendingPathComponent("private/dev.keeplune.history-probe/Recovery/"+recoveryName)
        let newestEncrypted=try Data(contentsOf:recoveryFile)
        let newestBefore=try NativeLocalWriteBinding.inspectRecovery(sourceID:identity,observed:original,access:workspace.recoveryAccess,capability:workspace.recovery)
        do { try firstCopy.finish(recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery); throw Failed.invariant(#line) }
        catch let error as NativeCoreFailure { try check(error.status==KL_CONFLICT) }
        let newestAfter=try NativeLocalWriteBinding.inspectRecovery(sourceID:identity,observed:original,access:workspace.recoveryAccess,capability:workspace.recovery)
        try check(newestBefore.disposition==1 && newestAfter.disposition==1 && newestEncrypted==Data(contentsOf:recoveryFile))
        try check(kl_session_revision(otherHost,firstToken,&revision) != KL_OK)
        try check(kl_session_revision(otherHost,newerToken,&revision)==KL_OK && revision==2)
        try check(kl_session_close(otherHost,newerToken.handle)==KL_OK)
        do { try NativeLocalWriteBinding.retireRecovery(earlierConfirmation,access:workspace.recoveryAccess,capability:workspace.recovery); throw Failed.invariant(#line) }
        catch let error as NativeCoreFailure { try check(error.status==KL_CONFLICT) }
        try check(try Data(contentsOf:recoveryFile)==newestEncrypted)
        let latestConfirmation=try NativeLocalWriteBinding.observeRecoveryForRetirement(sourceID:identity,access:workspace.recoveryAccess,capability:workspace.recovery)
        try NativeLocalWriteBinding.retireRecovery(latestConfirmation,access:workspace.recoveryAccess,capability:workspace.recovery)
        try NativeLocalWriteBinding.retireRecovery(latestConfirmation,access:workspace.recoveryAccess,capability:workspace.recovery)
        do { _=try NativeLocalWriteBinding.observeRecoveryForRetirement(sourceID:identity,access:workspace.recoveryAccess,capability:workspace.recovery); throw Failed.invariant(#line) }
        catch let error as NativeCoreFailure { try check(error.status==KL_NOT_FOUND) }
        try check(try Data(contentsOf:vault)==original)
        // Real conditional-save conflict, then keep the in-memory changes as
        // a fresh copy. The external file is a different valid same-key vault.
        let conflictFile=root.appendingPathComponent("conflict-source.kdbx")
        try original.write(to:conflictFile,options:.withoutOverwriting)
        let conflictSource=try source(otherHost,original)
        let conflictToken=try NativeLocalWriteBinding.unlockSource(host:otherHost,source:conflictSource,password:p,keyfile:k)
        let conflictIdentity=try workspace.sourceIdentity(forVaultAt:conflictFile)
        let conflicted=try NativeLocalWriteBinding.bindLegacy(host:otherHost,token:conflictToken,name:conflictFile.lastPathComponent,sourceID:conflictIdentity,vaultAccess:access,vault:grant,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        try conflicted.edit(entry:id,fields:edits("Save As edit","synthetic preserved change",true))
        let external=try Data(contentsOf:copy)
        try check(external != original)
        try external.write(to:conflictFile,options:.atomic)
        do { try conflicted.save(); throw Failed.invariant(#line) }
        catch let error as NativeCoreFailure { try check(error.status==KL_CONFLICT) }
        // Preflight conflict refuses before a save attempt: model stays Dirty.
        try check(try conflicted.state().phase==1 && conflicted.state().revision==1 && conflicted.state().saved_revision==0)
        let preserved=try NativeSaveAsBinding.prepare(host:otherHost,token:conflictToken,revision:1,access:access,capability:grant,name:"conflict-kept.kdbx")
        try preserved.create()
        try preserved.finish(recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        try check(try Data(contentsOf:conflictFile)==external)
        let retired=try NativeLocalWriteBinding.inspectRecovery(sourceID:conflictIdentity,observed:external,access:workspace.recoveryAccess,capability:workspace.recovery)
        try check(retired.disposition==0)
        // Locked recovery conflict: authenticate the selected private record,
        // create a new file, never an original-file writer or decrypted session.
        let lockedFile=root.appendingPathComponent("locked-source.kdbx")
        try original.write(to:lockedFile,options:.withoutOverwriting)
        let beforeLockSource=try source(otherHost,original)
        let beforeLockToken=try NativeLocalWriteBinding.unlockSource(host:otherHost,source:beforeLockSource,password:p,keyfile:k)
        let lockedIdentity=try workspace.sourceIdentity(forVaultAt:lockedFile)
        let locked=try NativeLocalWriteBinding.bindLegacy(host:otherHost,token:beforeLockToken,name:lockedFile.lastPathComponent,sourceID:lockedIdentity,vaultAccess:access,vault:grant,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        try locked.edit(entry:id,fields:edits("Save As edit","synthetic preserved change",true))
        let oldLockedObservation=try NativeLocalWriteBinding.observeRecoveryForRetirement(sourceID:lockedIdentity,access:workspace.recoveryAccess,capability:workspace.recovery)
        try locked.edit(entry:id,fields:edits("After Save As","synthetic continued edit",false))
        try check(kl_host_lock_all(otherHost)==KL_OK)
        try copied.write(to:lockedFile,options:.atomic)
        let reopenedSource=try source(otherHost,copied)
        let observation=try NativeLocalWriteBinding.observeRecoveryForRetirement(sourceID:lockedIdentity,access:workspace.recoveryAccess,capability:workspace.recovery)
        let recoveryConflict=try NativeLocalWriteBinding.inspectRecovery(sourceID:lockedIdentity,observed:copied,access:workspace.recoveryAccess,capability:workspace.recovery)
        try check(recoveryConflict.disposition==3)
        do { _=try NativeRecoverySaveAsRequest.prepare(host:otherHost,source:reopenedSource,observation:oldLockedObservation,password:p,keyfile:k,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery); throw Failed.invariant(#line) }
        catch let error as NativeCoreFailure { try check(error.status==KL_CONFLICT) }
        let wrongPassword:Data?=p == nil ? nil:Data("synthetic-wrong".utf8)
        let wrongKey:Data?=p == nil ? Data(repeating:8,count:32):k
        do { _=try NativeRecoverySaveAsRequest.prepare(host:otherHost,source:reopenedSource,observation:observation,password:wrongPassword,keyfile:wrongKey,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery); throw Failed.invariant(#line) }
        catch let error as NativeCoreFailure { try check(error.status==KL_AUTHENTICATION_FAILED) }
        let canceledRecovery=try NativeRecoverySaveAsRequest.prepare(host:otherHost,source:reopenedSource,observation:observation,password:p,keyfile:k,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        canceledRecovery.cancel()
        let lateRecovery=try NativeRecoverySaveAsRequest.prepare(host:otherHost,source:reopenedSource,observation:observation,password:p,keyfile:k,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        try check(kl_host_lock_all(otherHost)==KL_OK)
        do { _=try lateRecovery.destination(access:access,capability:grant,name:"late-recovery.kdbx"); throw Failed.invariant(#line) }
        catch let error as NativeCoreFailure { try check(error.status==KL_STALE_EPOCH) }
        let reopenedAfterLock=try source(otherHost,copied)
        let preparedRecovery=try NativeRecoverySaveAsRequest.prepare(host:otherHost,source:reopenedAfterLock,observation:observation,password:p,keyfile:k,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        let recovered=try preparedRecovery.destination(access:access,capability:grant,name:"recovered-copy.kdbx")
        try recovered.create();try recovered.finish(recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        try check(try Data(contentsOf:lockedFile)==copied)
        try check(!FileManager.default.fileExists(atPath:root.appendingPathComponent("late-recovery.kdbx").path))
        try check(try NativeLocalWriteBinding.inspectRecovery(sourceID:lockedIdentity,observed:copied,access:workspace.recoveryAccess,capability:workspace.recovery).disposition==0)
        // The original is physically absent. A detached private-record request
        // must not invent an original snapshot, editing session or write binding.
        try check(kl_host_lock_all(otherHost)==KL_OK)
        let missingFile=root.appendingPathComponent("missing-source.kdbx")
        try original.write(to:missingFile,options:.withoutOverwriting)
        let missingSource=try source(otherHost,original)
        let missingToken=try NativeLocalWriteBinding.unlockSource(host:otherHost,source:missingSource,password:p,keyfile:k)
        let missingIdentity=try workspace.sourceIdentity(forVaultAt:missingFile)
        let missing=try NativeLocalWriteBinding.bindLegacy(host:otherHost,token:missingToken,name:missingFile.lastPathComponent,sourceID:missingIdentity,vaultAccess:access,vault:grant,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        try missing.edit(entry:id,fields:edits("Save As edit","synthetic preserved change",true))
        let staleMissing=try NativeLocalWriteBinding.observeRecoveryForRetirement(sourceID:missingIdentity,access:workspace.recoveryAccess,capability:workspace.recovery)
        try missing.edit(entry:id,fields:edits("After Save As","synthetic continued edit",false))
        try check(kl_host_lock_all(otherHost)==KL_OK)
        try FileManager.default.removeItem(at:missingFile)
        let missingObservation=try NativeLocalWriteBinding.observeRecoveryForRetirement(sourceID:missingIdentity,access:workspace.recoveryAccess,capability:workspace.recovery)
        do { _=try NativeRecoverySaveAsRequest.prepare(host:otherHost,source:nil,observation:staleMissing,password:p,keyfile:k,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery); throw Failed.invariant(#line) }
        catch let error as NativeCoreFailure { try check(error.status==KL_CONFLICT) }
        do { _=try NativeRecoverySaveAsRequest.prepare(host:otherHost,source:nil,observation:missingObservation,password:wrongPassword,keyfile:wrongKey,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery); throw Failed.invariant(#line) }
        catch let error as NativeCoreFailure { try check(error.status==KL_AUTHENTICATION_FAILED) }
        let canceledMissing=try NativeRecoverySaveAsRequest.prepare(host:otherHost,source:nil,observation:missingObservation,password:p,keyfile:k,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        canceledMissing.cancel()
        do { _=try canceledMissing.destination(access:access,capability:grant,name:"canceled-missing.kdbx"); throw Failed.invariant(#line) }
        catch let error as NativeCoreFailure { try check(error.status==KL_INVALID_HANDLE) }
        let lateMissing=try NativeRecoverySaveAsRequest.prepare(host:otherHost,source:nil,observation:missingObservation,password:p,keyfile:k,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        try check(kl_host_lock_all(otherHost)==KL_OK)
        do { _=try lateMissing.destination(access:access,capability:grant,name:"late-missing.kdbx"); throw Failed.invariant(#line) }
        catch let error as NativeCoreFailure { try check(error.status==KL_STALE_EPOCH) }
        let detached=try NativeRecoverySaveAsRequest.prepare(host:otherHost,source:nil,observation:missingObservation,password:p,keyfile:k,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        let missingCopy=try detached.destination(access:access,capability:grant,name:"detached-copy.kdbx")
        try missingCopy.create();try missingCopy.finish(recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        try check(!FileManager.default.fileExists(atPath:missingFile.path))
        try check(!FileManager.default.fileExists(atPath:root.appendingPathComponent("late-missing.kdbx").path))
        try check(!FileManager.default.fileExists(atPath:root.appendingPathComponent("canceled-missing.kdbx").path))
        try check(try NativeLocalWriteBinding.inspectRecovery(sourceID:missingIdentity,observed:original,access:workspace.recoveryAccess,capability:workspace.recovery).disposition==0)
        print("PASS: ordinary Save As from current dirty session, cancellation, original retention and continued editing")
    }
}
