// Internal large-page GUI fixture only; all contents are synthetic.
using System;
using System.IO;
using System.Linq;
using System.Text.Json;
using KeePassLib;
using KeePassLib.Security;

partial class Program
{
    static void VerifyHistoryAttachmentsGui(string work) {
        var db = Load(work, "input.kdbx", "password");
        var entry = db.RootGroup.Groups.Single(g => g.Name == "Nested 合成").Entries.GetAt(0);
        if (db.HistoryMaxItems != -1 || db.HistoryMaxSize != -1 || entry.History.UCount != 102 || entry.Binaries.UCount != 103)
            throw new InvalidDataException();
        if (!entry.Strings.Get("Password").IsProtected || entry.CustomData.Count == 0)
            throw new InvalidDataException();
        foreach (var previous in entry.History) {
            if (!previous.Strings.Get("Password").IsProtected || previous.Binaries.Get("shared.bin") == null || previous.CustomData.Count == 0)
                throw new InvalidDataException();
        }
        for (int index = 0; index < 102; ++index) {
            var bytes = entry.Binaries.Get("page-" + index.ToString("D3") + ".bin").ReadData();
            var expected = index % 2 == 0 ? new byte[0] : new byte[] {0, (byte)index, 255};
            if (!bytes.SequenceEqual(expected)) throw new InvalidDataException();
        }
    }
    static void PopulateHistoryAttachmentsGui(PwDatabase db, string work) {
        if (File.ReadAllText(Path.Combine(work, ".marker")) != "KEEPLUNE_SYNTHETIC_TYPED_HISTORY_ATTACHMENTS_GUI_V1\n")
            throw new ArgumentException();
        db.HistoryMaxItems = -1; db.HistoryMaxSize = -1;
        var entry = db.RootGroup.Groups.Single(g => g.Name == "Nested 合成").Entries.GetAt(0);
        if (entry.History.UCount != 2 || entry.Binaries.UCount != 1) throw new InvalidDataException();
        // Keep both original rich histories (including history-only bytes), then
        // append 100 complete snapshots with distinct public titles/timestamps.
        for (int index = 0; index < 100; ++index) {
            entry.Strings.Set("Title", new ProtectedString(false, "Synthetic page history " + (index + 2).ToString("D3")));
            entry.LastModificationTime = Stamp.AddSeconds(index + 1);
            entry.CreateBackup();
        }
        entry.Strings.Set("Title", new ProtectedString(false, "Synthetic paged entry"));
        entry.LastModificationTime = Stamp.AddSeconds(101);
        for (int index = 0; index < 102; ++index)
            entry.Binaries.Set("page-" + index.ToString("D3") + ".bin", new ProtectedBinary(true,
                index % 2 == 0 ? new byte[0] : new byte[] {0, (byte)index, 255}));
        if (entry.History.UCount != 102 || entry.Binaries.UCount != 103) throw new InvalidDataException();
        using (var file = new FileStream(Path.Combine(work, "targets.json"), FileMode.CreateNew))
            JsonSerializer.Serialize(file, new { entry_id = StructuralId(entry.Uuid), history_count = 102, attachment_count = 103 });
    }
}
