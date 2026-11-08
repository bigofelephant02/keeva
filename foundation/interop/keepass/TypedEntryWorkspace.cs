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
    static PwDatabase WorkspaceExpected(string work, string kind, PwDatabase actual, bool resaved) {
        var expected = Load(work, "input.kdbx", "password");
        using var mapping = JsonDocument.Parse(File.ReadAllText(Path.Combine(work, "mapping.json")));
        var id = StructuralUuid(mapping.RootElement.GetProperty("entry_id").GetString());
        var observed = actual.RootGroup.FindEntry(id, true);
        StructuralCheck(observed != null, 240);
        PwEntry entry;
        if (kind == "create" || kind == "gui-create-note") {
            if (kind == "gui-create-note") {
                var originalIds = new HashSet<string>(expected.RootGroup.GetEntries(true).Select(e => StructuralId(e.Uuid)));
                var added = actual.RootGroup.GetEntries(true).Where(e => !originalIds.Contains(StructuralId(e.Uuid))).ToList();
                StructuralCheck(added.Count == 1 && added[0].Uuid.Equals(id), 247);
            }
            StructuralCheck(expected.RootGroup.FindEntry(id, true) == null &&
                !expected.DeletedObjects.Any(o => o.Uuid.Equals(id)), 241);
            entry = new PwEntry(false, false); entry.SetUuid(id, false);
            if (kind == "gui-create-note") {
                entry.Strings.Set("Title", new ProtectedString(false, "GUI Synthetic Note"));
                // This fixture is explicitly create-fields: its wire ProtectNotes
                // default is true. Official KeePass Load/Save later normalizes
                // standard fields to its defaults, as in CompareManagementLoaded.
                entry.Strings.Set("Notes", new ProtectedString(!resaved, "synthetic note text"));
                entry.Binaries.Set("created.bin", new ProtectedBinary(true, new byte[] {9,0,253}));
            } else {
                entry.Strings.Set("Title", new ProtectedString(false, "SYNTHETIC_CREATED_TITLE"));
                entry.Strings.Set("Keeplune.Type", new ProtectedString(false, "login"));
                entry.Strings.Set("Password", new ProtectedString(true, "SYNTHETIC_CREATED_PASSWORD"));
                entry.Strings.Set("Synthetic created custom", new ProtectedString(true, "SYNTHETIC_CREATED_CUSTOM"));
                entry.Tags = new List<string> { "synthetic-new-tag" };
                entry.Binaries.Set("created.bin", new ProtectedBinary(true, new byte[] {9,0,253}));
                entry.Binaries.Set("empty.bin", new ProtectedBinary(true, new byte[0]));
            }
            StructuralFreshTimes(entry, observed);
            StructuralCheck(!observed.Expires && observed.ExpiryTime == observed.CreationTime, 242);
            entry.ExpiryTime = observed.CreationTime; entry.Expires = false;
            expected.RootGroup.AddEntry(entry, true);
        } else {
            entry = WorkspaceTarget(expected);
            StructuralCheck(entry.Uuid.Equals(id), 243);
            entry.CreateBackup();
            if (kind == "gui-totp-title") {
                entry.Strings.Set("Title", new ProtectedString(false, "synthetic TOTP checked"));
            } else if (kind == "gui-edit") {
                entry.Strings.Set("Title", new ProtectedString(false, "Synthetic GUI Workspace"));
                entry.Binaries.Set("synthetic-added.bin", new ProtectedBinary(true, new byte[] {9,0,253,44}));
            } else if (kind == "edit") {
                entry.Strings.Set("Title", new ProtectedString(false, "SYNTHETIC_ATOMIC_EDIT"));
                entry.Strings.Set("Password", new ProtectedString(true, "SYNTHETIC_ATOMIC_PASSWORD"));
                entry.Tags = new List<string> { "synthetic-atomic" };
                entry.Binaries.Remove("shared.bin");
                entry.Binaries.Set("empty.bin", new ProtectedBinary(true, new byte[0]));
            } else StructuralCheck(kind == "add", 244);
            if (kind != "gui-edit" && kind != "gui-totp-title") entry.Binaries.Set("added.bin", new ProtectedBinary(true, new byte[] {9,0,253,44}));
            entry.LastModificationTime = StructuralClock(entry.LastModificationTime, observed.LastModificationTime);
        }
        return expected;
    }
    static void CompareWorkspace(string work, string kind, bool resaved) {
        StructuralCheck(new[] { "edit", "create", "add", "gui-edit", "gui-create-note", "gui-totp-title" }.Contains(kind), 245);
        var actual = Load(work, resaved ? "independent-result.kdbx" : "result.kdbx", "password");
        var expected = WorkspaceExpected(work, kind, actual, resaved);
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual))) {
            Console.Error.WriteLine("Typed workspace comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(246);
        }
    }
}
