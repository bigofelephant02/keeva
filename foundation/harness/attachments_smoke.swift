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
        catch Failed.invariant(let line){FileHandle.standardError.write(Data("ATTACHMENT_INVARIANT_\(line)\n".utf8));exit(1)}
        catch let failure as NativeCoreFailure{FileHandle.standardError.write(Data("ATTACHMENT_CORE_\(failure.status)\n".utf8));exit(1)}
        catch{FileHandle.standardError.write(Data("ATTACHMENT_PLATFORM_FAILURE\n".utf8));exit(1)}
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
        let scope = Scope(root)
        let access=NativeWriteDirectoryAccess(backend:scope);defer{access.shutdown()}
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

        let readName = "shared.bin", added = Data([9, 0, 253, 44])
        func listing(_ session: KlSessionToken) throws -> [String:Any] {
            let id = Array(id.utf8); var bytes=[UInt8](repeating:0,count:65536), length=0
            try check(id.withUnsafeBufferPointer { entry in bytes.withUnsafeMutableBufferPointer { kl_entry_attachments(host,session,entry.baseAddress,entry.count,0,100,$0.baseAddress,$0.count,&length) } } == KL_OK)
            guard let result=try JSONSerialization.jsonObject(with:Data(bytes.prefix(length))) as? [String:Any] else {throw Failed.invariant(#line)}
            return result
        }
        func remove(_ binding: NativeLocalWriteBinding, _ name: String, _ revision: UInt64) throws {
            try binding.mutate(JSONSerialization.data(withJSONObject:["kind":"remove_attachment","id":id,"name":name,"revision":revision]))
        }
        func export(_ session: KlSessionToken, _ name: String, _ revision: UInt64, _ filename: String) throws {
            try NativeLocalWriteBinding.exportAttachment(host:host,token:session,entry:id,name:name,revision:revision,access:access,capability:grant,filename:filename)
        }
        if CommandLine.arguments.count > 3 && CommandLine.arguments[3] == "large" {
            let input = try JSONSerialization.data(withJSONObject:["id":id,"revision":0,
                "fields":[["name":"Title","value":"SYNTHETIC_LARGE_ATTACHMENT","protected":NSNull()]]])
            do {
                let oversized = Data(repeating:9,count:NativeFileAccess.maxSnapshotBytes + 1)
                try binding.editEntry(input,attachments:[NativeNewAttachment(name:"too-large.bin",data:oversized)])
                throw Failed.invariant(#line)
            } catch let failure as NativeCoreFailure { try check(failure.status == KL_RESOURCE_LIMIT) }
            try check(try binding.state().revision == 0)
            let large = try Data(contentsOf:root.appendingPathComponent("large-input.bin"))
            try check(large.count == 17 * 1024 * 1024)
            try binding.editEntry(input,attachments:[NativeNewAttachment(name:"large.bin",data:large)])
            try check(try binding.state().revision == 1)
            try export(token,"large.bin",1,"large-native-export.bin")
            try check(Data(contentsOf:root.appendingPathComponent("large-native-export.bin")) == large)
            scope.allow(false)
            var failed = false
            do { try binding.save() } catch { failed = true }
            try check(failed)
            try check(try Data(contentsOf:vault) == original)
            scope.allow(true)
            try check(kl_host_lock_all(host) == KL_OK)
            let fresh = try source(host,original)
            let freshGrant = try access.openBookmark(try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0large-synthetic".utf8)))
            let (restored,_) = try NativeLocalWriteBinding.restore(host:host,source:fresh,name:"rust.kdbx",sourceID:identity,password:p,keyfile:k,vaultAccess:access,vault:freshGrant,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
            try restored.save()
            try check(try Data(contentsOf:root.appendingPathComponent("input.kdbx")) == original)
            print("PASS: large attachment budget refusal, edit/export, failed save and encrypted recovery")
            return
        }
        let removeStandard = CommandLine.arguments.count > 3 && CommandLine.arguments[3] == "standard-fields"
        if CommandLine.arguments.count > 3 && (CommandLine.arguments[3] == "atomic" || removeStandard) {
            let count = try history(host, token, id)["total"] as? Int
            let fields: [[String:Any]] = removeStandard ? ["Title","UserName","Password","URL","Notes"].map {
                ["name":$0, "value":"", "protected":NSNull(), "remove":true] as [String:Any]
            } : [["name":"Title", "value":"SYNTHETIC_ATOMIC_EDIT", "protected":NSNull()],
                                         ["name":"Password", "value":"SYNTHETIC_ATOMIC_PASSWORD", "protected":true]]
            func input(_ revision: UInt64) throws -> Data {
                try JSONSerialization.data(withJSONObject: ["id":id, "revision":revision,
                    "fields":fields, "tags":removeStandard ? NSNull() : ["synthetic-atomic"],
                    "remove_attachments":removeStandard ? [] : ["shared.bin"]])
            }
            let attachments = removeStandard ? [] : [NativeNewAttachment(name:"added.bin", data:added),
                               NativeNewAttachment(name:"empty.bin", data:Data())]
            do { try binding.editEntry(input(1), attachments:attachments); throw Failed.invariant(#line) }
            catch let failure as NativeCoreFailure { try check(failure.status == KL_CONFLICT) }
            do { try binding.editEntry(input(0), attachments:[NativeNewAttachment(name:"../bad", data:added)]); throw Failed.invariant(#line) }
            catch let failure as NativeCoreFailure { try check(failure.status == KL_INVALID_ARGUMENT) }
            try check(try binding.state().revision == 0)
            try check(try history(host,token,id)["total"] as? Int == count)
            try binding.editEntry(input(0), attachments:attachments)
            try check(try binding.state().revision == 1)
            try check(try history(host,token,id)["total"] as? Int == (count ?? 0) + 1)
            scope.allow(false)
            var failed = false
            do { try binding.save() } catch { failed = true }
            try check(failed)
            try check(try Data(contentsOf:vault) == original)
            scope.allow(true)
            try check(kl_host_lock_all(host) == KL_OK)
            do { try binding.editEntry(input(1), attachments:attachments); throw Failed.invariant(#line) }
            catch let failure as NativeCoreFailure { try check([UInt32(KL_INVALID_HANDLE),UInt32(KL_LOCKED),UInt32(KL_STALE_EPOCH)].contains(failure.status)) }
            let fresh = try source(host,original)
            let freshGrant=try access.openBookmark(try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0atomic-synthetic".utf8)))
            let (restored,freshToken)=try NativeLocalWriteBinding.restore(host:host,source:fresh,name:"rust.kdbx",sourceID:identity,password:p,keyfile:k,vaultAccess:access,vault:freshGrant,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
            try check(try history(host,freshToken,id)["total"] as? Int == (count ?? 0) + 1)
            try restored.save()
            if removeStandard {
                try NativeLocalWriteBinding.exportAttachment(host:host,token:freshToken,entry:id,name:"shared.bin",
                    revision:try restored.state().revision,access:access,capability:freshGrant,filename:"standard-fields-export.bin")
                try check(Data(contentsOf:root.appendingPathComponent("standard-fields-export.bin")) == Data([0,1,255,7]))
            }
            try check(try Data(contentsOf:root.appendingPathComponent("input.kdbx")) == original)
            print("PASS: atomic field/tag/attachment edit, exact revision, one history, permission failure and encrypted recovery")
            return
        }
        try check(try listing(token)["total"] as? Int == 1)
        try export(token,readName,0,"original-export.bin")
        try check(Data(contentsOf:root.appendingPathComponent("original-export.bin")) == Data([0,1,255,7]))
        do { try export(token,readName,0,"original-export.bin"); throw Failed.invariant(#line) }
        catch let failure as NativeCoreFailure { try check(failure.status == KL_CONFLICT) }
        try binding.addAttachment(entry:id,name:"added.bin",data:added,revision:0)
        try check(try listing(token)["total"] as? Int == 2)
        for revision: UInt64 in [0,1] {
            do { try binding.addAttachment(entry:id,name:"added.bin",data:added,revision:revision); throw Failed.invariant(#line) }
            catch let failure as NativeCoreFailure { try check(failure.status == KL_CONFLICT) }
        }
        try check(try binding.state().revision == 1)
        try export(token,"added.bin",1,"added-export.bin")
        try check(Data(contentsOf:root.appendingPathComponent("added-export.bin")) == added)
        try binding.save()
        try Data(contentsOf:vault).write(to:root.appendingPathComponent("added.kdbx"),options:.withoutOverwriting)
        try remove(binding,"shared.bin",1)
        try check(try listing(token)["total"] as? Int == 1)
        try check(kl_host_lock_all(host) == KL_OK)
        do { try export(token,"added.bin",2,"revoked-export.bin"); throw Failed.invariant(#line) }
        catch let failure as NativeCoreFailure { try check(failure.status == KL_INVALID_HANDLE || failure.status == KL_STALE_EPOCH || failure.status == KL_LOCKED) }
        try check(!FileManager.default.fileExists(atPath:root.appendingPathComponent("revoked-export.bin").path))
        let current=try Data(contentsOf:vault), fresh=try source(host,current)
        let (restored,freshToken)=try NativeLocalWriteBinding.restore(host:host,source:fresh,name:"rust.kdbx",sourceID:identity,password:p,keyfile:k,vaultAccess:access,vault:grant,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        try restored.save()
        try Data(contentsOf:vault).write(to:root.appendingPathComponent("removed.kdbx"),options:.withoutOverwriting)
        try restored.mutate(JSONSerialization.data(withJSONObject:["kind":"restore_history","id":id,"index":2,"revision":try restored.state().revision]))
        try restored.save()
        try check(try listing(freshToken)["total"] as? Int == 1)
        try Data(contentsOf:vault).write(to:root.appendingPathComponent("restored.kdbx"),options:.withoutOverwriting)
        try check(try Data(contentsOf:root.appendingPathComponent("input.kdbx"))==original)
        print("PASS: formal attachment add/remove/export, history and lock recovery")
    }
}

// Historical direct-C transport only; Runner never compiles this harness.
extension NativeLocalWriteBinding {
    static func exportAttachment(host: UInt64, token: KlSessionToken, entry: String, name: String, revision: UInt64,
                                 access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability, filename: String) throws {
        let id = Array(entry.utf8), name = Array(name.utf8), filename = Array(filename.utf8)
        var attempted = false, code = UInt32(KL_STORAGE_UNAVAILABLE)
        do {
            try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
                attempted = true
                code = id.withUnsafeBufferPointer { id in name.withUnsafeBufferPointer { name in filename.withUnsafeBufferPointer { file in
                    kl_attachment_export(host, token, id.baseAddress, id.count, name.baseAddress, name.count, revision, scope, file.baseAddress, file.count)
                } } }
            } }
            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        } catch {
            if attempted && (code == KL_OK || code == KL_COMMIT_UNCERTAIN) { throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN)) }
            throw error
        }
    }
}
