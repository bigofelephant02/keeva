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
        catch Failed.invariant(let line){FileHandle.standardError.write(Data("REMOVE_FIELD_INVARIANT_\(line)\n".utf8));exit(1)}
        catch let failure as NativeCoreFailure{FileHandle.standardError.write(Data("REMOVE_FIELD_CORE_\(failure.status)\n".utf8));exit(1)}
        catch{FileHandle.standardError.write(Data("REMOVE_FIELD_PLATFORM_FAILURE\n".utf8));exit(1)}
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
        let grant=try access.openBookmark(try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0remove-field-synthetic".utf8)))
        try FileManager.default.createDirectory(at:root.appendingPathComponent("private"),withIntermediateDirectories:false)
        let workspace=try NativeRecoveryWorkspace.open(applicationSupport:root.appendingPathComponent("private"),applicationIdentifier:"dev.keeplune.remove-field-probe")
        let identity=try workspace.sourceIdentity(forVaultAt:vault)
        let token=try NativeLocalWriteBinding.unlockSource(host:host,source:sourceID,password:p,keyfile:k)
        let binding=try NativeLocalWriteBinding.bindLegacy(host:host,token:token,name:"rust.kdbx",sourceID:identity,vaultAccess:access,vault:grant,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        guard let group=try groups(host,token).first(where:{$0["name"] as? String=="Nested 合成"}),let groupID=group["id"] as? String else{throw Failed.invariant(#line)}
        var bytes=[UInt8](repeating:0,count:65536),length=0
        let groupBytes=Array(groupID.utf8)
        try check(groupBytes.withUnsafeBufferPointer{g in bytes.withUnsafeMutableBufferPointer{kl_group_entries_page(host,token,g.baseAddress,g.count,0,100,$0.baseAddress,$0.count,&length)}}==KL_OK)
        guard let page=try JSONSerialization.jsonObject(with:Data(bytes.prefix(length))) as? [String:Any],let id=(page["entries"] as? [[String:Any]])?.first?["id"] as? String else{throw Failed.invariant(#line)}
        func remove(_ target: NativeLocalWriteBinding, _ name: String, _ revision: UInt64) throws {
            try target.mutate(try JSONSerialization.data(withJSONObject:["kind":"remove_field","id":id,"name":name,"revision":revision]))
        }
        func refuse(_ name: String, _ revision: UInt64, _ status: UInt32) throws {
            do { try remove(binding,name,revision); throw Failed.invariant(#line) }
            catch let error as NativeCoreFailure { try check(error.status == status) }
        }
        try refuse("Synthetic protected",1,UInt32(KL_CONFLICT))
        for name in ["Title","UserName","Password","URL","Notes",""] { try refuse(name,0,UInt32(KL_INVALID_ARGUMENT)) }
        try refuse("missing",0,UInt32(KL_NOT_FOUND))
        try check(try binding.state().revision == 0)
        try remove(binding,"Synthetic protected",0)
        try check(try binding.state().revision == 1)
        try refuse("Synthetic protected",0,UInt32(KL_CONFLICT))
        try refuse("Synthetic protected",1,UInt32(KL_NOT_FOUND))
        try check(try history(host,token,id)["total"] as? Int == 3)
        try check(try Data(contentsOf:vault) == original)
        try check(kl_host_lock_all(host) == KL_OK)
        let fresh = try source(host,original)
        let (restored,freshToken) = try NativeLocalWriteBinding.restore(host:host,source:fresh,name:"rust.kdbx",sourceID:identity,password:p,keyfile:k,vaultAccess:access,vault:grant,recoveryAccess:workspace.recoveryAccess,recovery:workspace.recovery)
        try restored.save()
        try Data(contentsOf:vault).write(to:root.appendingPathComponent("removed-protected.kdbx"),options:.withoutOverwriting)
        try remove(restored,"Synthetic empty",try restored.state().revision)
        try restored.save()
        try check(try history(host,freshToken,id)["total"] as? Int == 4)
        try Data(contentsOf:vault).write(to:root.appendingPathComponent("removed-both.kdbx"),options:.withoutOverwriting)
        try restored.mutate(try JSONSerialization.data(withJSONObject:["kind":"restore_history","id":id,"index":2,"revision":try restored.state().revision]))
        try restored.save()
        try check(try history(host,freshToken,id)["total"] as? Int == 5)
        try Data(contentsOf:vault).write(to:root.appendingPathComponent("restored-fields.kdbx"),options:.withoutOverwriting)
        let batch = try JSONSerialization.data(withJSONObject:[
            ["name":"UserName","value":"batch-user","protected":NSNull()],
            ["name":"Synthetic protected","value":"","protected":NSNull(),"remove":true]
        ])
        try restored.edit(entry:id,fields:batch)
        let pending = try restored.state()
        try check(pending.revision > pending.saved_revision)
        try restored.save()
        try check(try history(host,freshToken,id)["total"] as? Int == 6)
        try Data(contentsOf:vault).write(to:root.appendingPathComponent("batch-removed.kdbx"),options:.withoutOverwriting)
        try check(try Data(contentsOf:root.appendingPathComponent("input.kdbx")) == original)
        print("PASS: field removal, batch replacement/removal, encrypted recovery, save and history restoration")
    }
}
