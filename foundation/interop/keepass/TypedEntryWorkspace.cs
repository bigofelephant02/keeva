// Synthetic typed-workspace interoperability only; full Canonical remains unchanged.
using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Text.Json;
using System.Xml.Linq;
using KeePassLib;
using KeePassLib.Security;

partial class Program
{
    static PwEntry WorkspaceTarget(PwDatabase db) {
        return db.RootGroup.Groups.Single(g => g.Name == "Nested 合成").Entries.GetAt(0);
    }
    static void WorkspaceTargets(string work) {
        var db = Load(work, "input.kdbx", "password");
        string path = Path.Combine(work, "targets.json");
        using (var file = new FileStream(path, FileMode.CreateNew))
            JsonSerializer.Serialize(file, new { entry_id = StructuralId(WorkspaceTarget(db).Uuid), group_id = StructuralId(db.RootGroup.Uuid) });
    }
    static PwDatabase WorkspaceExpected(string work, string kind, PwDatabase actual) {
        var expected = Load(work, "input.kdbx", "password");
        using var mapping = JsonDocument.Parse(File.ReadAllText(Path.Combine(work, "mapping.json")));
        var id = StructuralUuid(mapping.RootElement.GetProperty("entry_id").GetString());
        var observed = actual.RootGroup.FindEntry(id, true);
        StructuralCheck(observed != null, 240);
        PwEntry entry;
        if (kind == "create") {
            StructuralCheck(expected.RootGroup.FindEntry(id, true) == null &&
                !expected.DeletedObjects.Any(o => o.Uuid.Equals(id)), 241);
            entry = new PwEntry(false, false); entry.SetUuid(id, false);
            entry.Strings.Set("Title", new ProtectedString(false, "SYNTHETIC_CREATED_TITLE"));
            entry.Strings.Set("Password", new ProtectedString(true, "SYNTHETIC_CREATED_PASSWORD"));
            entry.Strings.Set("Synthetic created custom", new ProtectedString(true, "SYNTHETIC_CREATED_CUSTOM"));
            entry.Tags = new List<string> { "synthetic-new-tag" };
            entry.Binaries.Set("created.bin", new ProtectedBinary(true, new byte[] {9,0,253}));
            entry.Binaries.Set("empty.bin", new ProtectedBinary(true, new byte[0]));
            StructuralFreshTimes(entry, observed);
            StructuralCheck(!observed.Expires && observed.ExpiryTime == observed.CreationTime, 242);
            entry.ExpiryTime = observed.CreationTime; entry.Expires = false;
            expected.RootGroup.AddEntry(entry, true);
        } else {
            entry = WorkspaceTarget(expected);
            StructuralCheck(entry.Uuid.Equals(id), 243);
            entry.CreateBackup();
            if (kind == "gui-edit") {
                entry.Strings.Set("Title", new ProtectedString(false, "Synthetic GUI Workspace"));
                entry.Binaries.Set("synthetic-added.bin", new ProtectedBinary(true, new byte[] {9,0,253,44}));
            } else if (kind == "edit") {
                entry.Strings.Set("Title", new ProtectedString(false, "SYNTHETIC_ATOMIC_EDIT"));
                entry.Strings.Set("Password", new ProtectedString(true, "SYNTHETIC_ATOMIC_PASSWORD"));
                entry.Tags = new List<string> { "synthetic-atomic" };
                entry.Binaries.Remove("shared.bin");
                entry.Binaries.Set("empty.bin", new ProtectedBinary(true, new byte[0]));
            } else StructuralCheck(kind == "add", 244);
            if (kind != "gui-edit") entry.Binaries.Set("added.bin", new ProtectedBinary(true, new byte[] {9,0,253,44}));
            entry.LastModificationTime = StructuralClock(entry.LastModificationTime, observed.LastModificationTime);
        }
        return expected;
    }
    static void CompareWorkspace(string work, string kind, bool resaved) {
        StructuralCheck(new[] { "edit", "create", "add", "gui-edit" }.Contains(kind), 245);
        var actual = Load(work, resaved ? "independent-result.kdbx" : "result.kdbx", "password");
        var expected = WorkspaceExpected(work, kind, actual);
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual))) {
            Console.Error.WriteLine("Typed workspace comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(246);
        }
    }
}
