using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Reflection;
using System.Xml.Linq;
using KeePassLib;
using KeePassLib.Keys;
using KeePassLib.Security;
using KeePassLib.Serialization;
using KeePassLib.Collections;
using KeePassLib.Cryptography.Cipher;
using KeePassLib.Cryptography.KeyDerivation;
using KeePassLib.Utility;

// Synthetic development tooling only. Never print decrypted values or XML.
partial class Program
{
    sealed class ManagementFailure : Exception { public readonly int Code; public ManagementFailure(int code) { Code = code; } }
    static readonly DateTime Stamp = new DateTime(2026, 1, 2, 3, 4, 5, DateTimeKind.Utc);

    static PwDatabase NewDb(string work = null, string mode = "password")
    {
        bool guiPassword = mode == "gui-password";
        if (guiPassword) mode = "password";
        bool changed = mode.StartsWith("changed-");
        if (changed) mode = mode.Substring(8);
        var key = new CompositeKey();
        if (mode != "keyfile") key.AddUserKey(new KcpPassword(mode == "empty-combo" ? "" : guiPassword ? "fixture-next-only" : changed ? "changed-synthetic-only" : "fixture-only"));
        if (mode != "password") key.AddUserKey(new KcpKeyFile(Path.Combine(work, changed ? "changed.keyx" : "synthetic.keyx")));
        var db = new PwDatabase();
        db.New(new IOConnectionInfo(), key);
        return db;
    }

    static void Custom(StringDictionaryEx data)
    {
        data.Set("Keeplune.Synthetic", " 合成 metadata & <xml>\n", Stamp);
        data.Set("_LAST_MODIFIED", "synthetic-reserved-value", null);
    }

    static void Configure(PwDatabase db, string profile)
    {
        var parts = profile.Split('-');
        if (parts.Length != 2) throw new ArgumentException();
        if (parts[0] == "aes")
        {
            db.KdfParameters = new AesKdf().GetDefaultParameters();
            db.KdfParameters.SetUInt64(AesKdf.ParamRounds, 10);
        }
        else
        {
            if (parts[0] != "argon2d" && parts[0] != "argon2id") throw new ArgumentException();
            db.KdfParameters = new Argon2Kdf(parts[0] == "argon2d" ? Argon2Type.D : Argon2Type.ID).GetDefaultParameters();
            db.KdfParameters.SetUInt64(Argon2Kdf.ParamMemory, 65536);
            db.KdfParameters.SetUInt64(Argon2Kdf.ParamIterations, 1);
            db.KdfParameters.SetUInt32(Argon2Kdf.ParamParallelism, 1);
        }
        if (parts[1] == "aes") db.DataCipherUuid = new StandardAesEngine().CipherUuid;
        else if (parts[1] == "chacha") db.DataCipherUuid = new ChaCha20Engine().CipherUuid;
        else throw new ArgumentException();
    }

    static void Populate(PwDatabase db)
    {
        db.Name = "Synthetic preservation 合成";
        db.Description = "Development fixture only";
        db.MasterKeyChangeForceOnce = true;
        db.PublicCustomData.SetUInt32("Synthetic.U32", 42);
        db.PublicCustomData.SetUInt64("Synthetic.U64", 4294967297);
        db.PublicCustomData.SetBool("Synthetic.Bool", true);
        db.PublicCustomData.SetInt32("Synthetic.I32", -42);
        db.PublicCustomData.SetInt64("Synthetic.I64", -4294967297);
        db.PublicCustomData.SetString("Synthetic.String", "合成 public metadata");
        db.PublicCustomData.SetByteArray("Synthetic.Bytes", new byte[] { 0, 255, 7 });
        Custom(db.CustomData);
        var icon = new PwCustomIcon(new PwUuid(true), Convert.FromBase64String("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a3ioAAAAASUVORK5CYII="));
        icon.Name = "Synthetic icon";
        icon.LastModificationTime = Stamp;
        db.CustomIcons.Add(icon);
        db.RootGroup.Tags.Add("synthetic-root");
        Custom(db.RootGroup.CustomData);
        var nested = new PwGroup(true, true, "Nested 合成", PwIcon.Folder);
        nested.Tags.Add("synthetic-group");
        nested.CustomIconUuid = icon.Uuid;
        nested.PreviousParentGroup = db.RootGroup.Uuid;
        Custom(nested.CustomData);
        db.RootGroup.AddGroup(nested, true);
        var recycle = new PwGroup(true, true, "Synthetic recycle", PwIcon.TrashBin);
        db.RootGroup.AddGroup(recycle, true);
        db.RecycleBinEnabled = true;
        db.RecycleBinUuid = recycle.Uuid;
        db.RecycleBinChanged = Stamp;
        var shared = new ProtectedBinary(false, new byte[] { 0, 1, 255, 7 });
        for (int i = 0; i < 2; ++i)
        {
            var entry = new PwEntry(true, true);
            entry.Strings.Set(PwDefs.TitleField, new ProtectedString(false, "Synthetic " + i));
            entry.Strings.Set(PwDefs.PasswordField, new ProtectedString(true, "Synthetic-only"));
            entry.Strings.Set("Synthetic protected", new ProtectedString(true, " 合成 & <xml>\n"));
            entry.Strings.Set("Synthetic empty", new ProtectedString(false, ""));
            entry.QualityCheck = false;
            entry.CustomIconUuid = icon.Uuid;
            entry.Tags.Add("synthetic-entry");
            entry.PreviousParentGroup = recycle.Uuid;
            Custom(entry.CustomData);
            entry.Binaries.Set("shared.bin", shared);
            if (i == 0)
            {
                entry.Binaries.Set("history-only.bin", new ProtectedBinary(false, new byte[] { 88, 0, 254, 42 }));
                entry.LastModificationTime = Stamp.AddDays(-1);
                entry.CreateBackup();
                entry.LastModificationTime = Stamp;
                entry.CreateBackup();
                entry.Binaries.Remove("history-only.bin");
            }
            (i == 0 ? nested : recycle).AddEntry(entry, true);
        }
        db.DeletedObjects.Add(new PwDeletedObject(new PwUuid(true), Stamp));
    }

    static void SaveNew(PwDatabase db, string file, uint forceVersion = 0)
    {
        using (var output = new FileStream(file, FileMode.CreateNew, FileAccess.Write))
        {
            var writer = new KdbxFile(db);
            writer.ForceVersion = forceVersion;
            writer.Save(output, null, KdbxFormat.Default, null);
        }
    }

    static PwDatabase Load(string work, string file, string mode)
    {
        var db = NewDb(work, mode);
        using (var input = File.OpenRead(Path.Combine(work, file)))
            new KdbxFile(db).Load(input, KdbxFormat.Default, null);
        return db;
    }

    static XElement Canonical(PwDatabase db)
    {
        var stream = new MemoryStream();
        new KdbxFile(db).Save(stream, null, KdbxFormat.PlainXml, null);
        var root = XElement.Parse(System.Text.Encoding.UTF8.GetString(stream.ToArray()));
        var pool = new Dictionary<string, string>();
        var binaries = root.Element("Meta").Element("Binaries");
        foreach (var binary in binaries.Elements("Binary"))
        {
            byte[] bytes = Convert.FromBase64String(binary.Value);
            if ((string)binary.Attribute("Compressed") == "True") bytes = MemUtil.Decompress(bytes);
            pool[(string)binary.Attribute("ID")] = Convert.ToHexString(SHA256.HashData(bytes));
        }
        foreach (var entry in root.Descendants("Entry"))
            foreach (var binary in entry.Elements("Binary"))
            {
                var value = binary.Element("Value");
                value.Value = pool[(string)value.Attribute("Ref")];
                value.Attribute("Ref").Remove();
            }
        binaries.Remove();
        root.Element("Meta").Element("Generator")?.Remove();
        root.Element("Meta").Element("HeaderHash")?.Remove();
        // PublicCustomData is outside XML. Include its typed wire values in the
        // in-memory comparison so XML-only checks cannot miss header data loss.
        var customHeader = new XElement("PublicCustomData");
        using (var reader = new BinaryReader(new MemoryStream(VariantDictionary.Serialize(db.PublicCustomData))))
        {
            reader.ReadUInt16();
            while (true)
            {
                byte kind = reader.ReadByte();
                if (kind == 0) break;
                byte[] key = reader.ReadBytes(reader.ReadInt32());
                byte[] value = reader.ReadBytes(reader.ReadInt32());
                customHeader.Add(new XElement("Item", new XAttribute("Type", kind),
                    new XElement("Key", Convert.ToBase64String(key)), new XElement("Value", Convert.ToBase64String(value))));
            }
        }
        root.Add(customHeader);
        Order(root);
        return root;
    }

    static void Order(XElement node)
    {
        foreach (var child in node.Elements().ToList()) Order(child);
        if (!node.HasElements) return;
        var children = node.Elements().ToList();
        if (node.Name == "History" || node.Name == "Root") return;
        var sorted = children.Where(c => node.Name != "Group" || (c.Name != "Entry" && c.Name != "Group"))
            .OrderBy(c => c.Name.LocalName, StringComparer.Ordinal)
            .ThenBy(c => c.ToString(SaveOptions.DisableFormatting), StringComparer.Ordinal).ToList();
        if (node.Name == "Group") sorted.AddRange(children.Where(c => c.Name == "Entry" || c.Name == "Group"));
        node.ReplaceNodes(sorted);
    }

    static string Difference(XElement a, XElement b)
    {
        if (a.Name != b.Name || !a.Attributes().Select(x => x.ToString()).SequenceEqual(b.Attributes().Select(x => x.ToString()))) return a.Name.LocalName;
        var ac = a.Elements().ToList();
        var bc = b.Elements().ToList();
        if (ac.Count != bc.Count || (ac.Count == 0 && a.Value != b.Value)) return a.Name.LocalName;
        for (int i = 0; i < ac.Count; ++i)
            if (!XNode.DeepEquals(ac[i], bc[i])) return a.Name.LocalName + "/" + Difference(ac[i], bc[i]);
        return a.Name.LocalName;
    }

    static void Compare(string work, string mode, string candidate = "rust.kdbx")
    {
        var before = Canonical(Load(work, "input.kdbx", mode));
        var after = Canonical(Load(work, candidate, mode));
        if (!XNode.DeepEquals(before, after))
        {
            Console.Error.WriteLine("Independent comparison failed: " + Difference(before, after));
            throw new InvalidDataException();
        }
    }

    static void CompareSaveAs(string work, string mode, string phase, bool resaved)
    {
        bool continued = phase == "continued" || phase == "recovery" || phase == "detached";
        string file = phase == "detached" ? "detached-copy.kdbx" : phase == "recovery" ? "recovered-copy.kdbx" : continued ? "continued.kdbx" : phase == "conflict" ? "conflict-kept.kdbx" : "saved-copy.kdbx";
        var expected = Load(work, "input.kdbx", mode);
        var actual = Load(work, (resaved ? "independent-" : "") + file, mode);
        var entry = expected.RootGroup.Groups.Single(g => g.Name == "Nested 合成").Entries.GetAt(0);
        var observed = actual.RootGroup.FindEntry(entry.Uuid, true);
        if (observed == null || observed.History.UCount != (continued ? 4U : 3U)) throw new ManagementFailure(130);
        entry.CreateBackup(); entry.Strings.Set("Save As edit", new ProtectedString(true, "synthetic preserved change"));
        entry.LastModificationTime = continued ? observed.History.GetAt(3).LastModificationTime : observed.LastModificationTime;
        if (entry.LastModificationTime < Stamp || entry.LastModificationTime > DateTime.UtcNow.AddMinutes(1)) throw new ManagementFailure(131);
        if (continued) {
            entry.CreateBackup(); entry.Strings.Set("After Save As", new ProtectedString(false, "synthetic continued edit"));
            entry.LastModificationTime = observed.LastModificationTime;
        }
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual))) {
            Console.Error.WriteLine("SaveAs comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(132);
        }
    }

    static void CompareTypedSave(string work, int phase, bool resaved)
    {
        if (phase < 1 || phase > 2) throw new ManagementFailure(135);
        string file = phase == 1 ? "off.kdbx" : "on.kdbx";
        var expected = Load(work, "input.kdbx", "gui-password");
        var actual = Load(work, (resaved ? "independent-" : "") + file, "gui-password");
        var entry = expected.RootGroup.Groups.Single(g => g.Name == "Nested 合成").Entries.GetAt(0);
        var observed = actual.RootGroup.FindEntry(entry.Uuid, true);
        if (entry.History.UCount != 3 || observed == null || observed.History.UCount != (uint)(3 + phase))
            throw new ManagementFailure(136);
        bool protect = entry.Strings.Get(PwDefs.TitleField).IsProtected;
        entry.CreateBackup();
        entry.Strings.Set(PwDefs.TitleField, new ProtectedString(protect, "Synthetic typed off"));
        entry.LastModificationTime = phase == 1 ? observed.LastModificationTime : observed.History.GetAt(observed.History.UCount - 1).LastModificationTime;
        if (phase == 2) {
            entry.CreateBackup();
            entry.Strings.Set(PwDefs.TitleField, new ProtectedString(protect, "Synthetic typed on"));
            entry.LastModificationTime = observed.LastModificationTime;
        }
        if (entry.LastModificationTime < Stamp || entry.LastModificationTime > DateTime.UtcNow.AddMinutes(1))
            throw new ManagementFailure(137);
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual))) {
            Console.Error.WriteLine("Typed save comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(138);
        }
    }

    static void CompareTypedMetadata(string work, bool resaved, string credentialMode = "gui-password", string targetName = "Synthetic Typed Metadata")
    {
        var expected = Load(work, "input.kdbx", credentialMode);
        var actual = Load(work, (resaved ? "independent-" : "") + "renamed.kdbx", credentialMode);
        if (expected.Name == targetName || actual.Name != targetName ||
            actual.NameChanged < expected.NameChanged || actual.NameChanged > DateTime.UtcNow.AddMinutes(1) ||
            actual.SettingsChanged < expected.SettingsChanged || actual.SettingsChanged != actual.NameChanged)
            throw new ManagementFailure(151);
        // KeePass DatabaseSettingsForm.OnBtnOK updates SettingsChanged before
        // Name/NameChanged. Match that explicit metadata edit, not a normalizer.
        // Entries, histories, attachments and every other value remain exact.
        expected.Name = targetName;
        expected.NameChanged = actual.NameChanged;
        expected.SettingsChanged = actual.SettingsChanged;
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual))) {
            Console.Error.WriteLine("Typed metadata comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(152);
        }
    }

    static PwEntry HistoryDeleteTarget(PwDatabase db)
    {
        var entry = db.RootGroup.Groups.Single(g => g.Name == "Nested 合成").Entries.GetAt(0);
        if (entry.History.UCount != 3) throw new ManagementFailure(153);
        return entry;
    }

    static void ExportHistorySource(string work, bool sizeOnly)
    {
        var db = Load(work, "source.kdbx", "gui-password");
        HistoryDeleteTarget(db);
        // XC 2.7.12 does not import this KeePass-only flag. Construct an
        // explicitly compatible fixture; never normalize product output.
        db.MasterKeyChangeForceOnce = false;
        if (sizeOnly) { db.HistoryMaxItems = -1; db.HistoryMaxSize = -1; }
        using (var output = new FileStream(Path.Combine(work, "source.xml"), FileMode.CreateNew, FileAccess.Write))
            new KdbxFile(db).Save(output, null, KdbxFormat.PlainXml, null);
    }

    static void CompareEntryPayload(PwEntry expected, PwEntry actual)
    {
        if (!expected.Uuid.Equals(actual.Uuid) || expected.Strings.UCount > actual.Strings.UCount ||
            expected.Binaries.UCount != actual.Binaries.UCount || expected.History.UCount != actual.History.UCount)
            throw new ManagementFailure(160);
        foreach (var field in expected.Strings) {
            var observed = actual.Strings.Get(field.Key);
            if (observed == null || observed.IsProtected != field.Value.IsProtected ||
                observed.ReadString() != field.Value.ReadString()) throw new ManagementFailure(161);
        }
        foreach (var field in actual.Strings) {
            if (expected.Strings.Get(field.Key) != null) continue;
            // Fixture construction only: XC materializes absent standard empty
            // fields. Product outputs still use the unchanged full Canonical.
            if (!PwDefs.GetStandardFields().Contains(field.Key) || field.Value.ReadString() != "")
                throw new ManagementFailure(165);
        }
        foreach (var binary in expected.Binaries) {
            var observed = actual.Binaries.Get(binary.Key);
            if (observed == null) throw new ManagementFailure(162);
            if (!observed.ReadData().SequenceEqual(binary.Value.ReadData())) throw new ManagementFailure(166);
            if (observed.IsProtected != binary.Value.IsProtected)
                Console.WriteLine("CONSTRUCTION_BINARY_MEMORY_PROTECTION_DIFFERENCE: bytes unchanged");
        }
        for (uint i = 0; i < expected.History.UCount; ++i)
            CompareEntryPayload(expected.History.GetAt(i), actual.History.GetAt(i));
    }

    static void CompareHistoryImport(string work)
    {
        var expected = NewDb(work, "gui-password");
        using (var input = File.OpenRead(Path.Combine(work, "source.xml")))
            new KdbxFile(expected).Load(input, KdbxFormat.PlainXml, null);
        var actual = Load(work, "input.kdbx", "gui-password");
        HistoryDeleteTarget(expected); HistoryDeleteTarget(actual);
        if (expected.RootGroup.GetEntries(true).UCount != actual.RootGroup.GetEntries(true).UCount)
            throw new ManagementFailure(163);
        foreach (var entry in expected.RootGroup.GetEntries(true)) {
            var observed = actual.RootGroup.FindEntry(entry.Uuid, true);
            if (observed == null) throw new ManagementFailure(164);
            CompareEntryPayload(entry, observed);
        }
        var ec = Canonical(expected); var ac = Canonical(actual);
        if (!XNode.DeepEquals(ec.Element("Root"), ac.Element("Root")))
            Console.WriteLine("CONSTRUCTION_ROOT_DIFFERENCE: " + Difference(ec.Element("Root"), ac.Element("Root")));
        if (!XNode.DeepEquals(ec.Element("Meta"), ac.Element("Meta")))
            Console.WriteLine("CONSTRUCTION_META_DIFFERENCE: " + Difference(ec.Element("Meta"), ac.Element("Meta")));
        Console.WriteLine("PASS: construction preserves all current/history field values, protection flags and attachment bytes; actual XC input is product baseline");
    }

    static void CompareDeleteHistory(string work, bool resaved)
    {
        var expected = Load(work, "input.kdbx", "gui-password");
        var actual = Load(work, (resaved ? "independent-" : "") + "deleted.kdbx", "gui-password");
        var entry = HistoryDeleteTarget(expected);
        var observed = actual.RootGroup.FindEntry(entry.Uuid, true);
        if (observed == null || observed.History.UCount != 2) throw new ManagementFailure(154);
        entry.History.RemoveAt(0);
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual))) {
            int groupIndex = 0;
            foreach (var group in expected.RootGroup.GetGroups(true)) {
                var found = actual.RootGroup.FindGroup(group.Uuid, true);
                if (found != null) Console.Error.WriteLine("GROUP_ICON_DIAGNOSTIC index=" + groupIndex +
                    " expected=" + (int)group.IconId + " actual=" + (int)found.IconId +
                    " custom_uuid_equal=" + group.CustomIconUuid.Equals(found.CustomIconUuid));
                ++groupIndex;
            }
            Console.Error.WriteLine("History delete comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(155);
        }
    }

    static void CompareSizeOnlyHistory(string work, bool resaved)
    {
        var expected = Load(work, "input.kdbx", "gui-password");
        var actual = Load(work, (resaved ? "independent-" : "") + "pruned.kdbx", "gui-password");
        if (expected.HistoryMaxItems != -1 || expected.HistoryMaxSize != -1 ||
            actual.HistoryMaxItems != -1 || actual.HistoryMaxSize != 1) throw new ManagementFailure(156);
        var entry = HistoryDeleteTarget(expected);
        var observed = actual.RootGroup.FindEntry(entry.Uuid, true);
        if (observed == null || observed.History.UCount != 0 ||
            actual.SettingsChanged < expected.SettingsChanged ||
            actual.SettingsChanged > DateTime.UtcNow.AddMinutes(1)) throw new ManagementFailure(157);
        expected.HistoryMaxSize = 1;
        expected.SettingsChanged = actual.SettingsChanged;
        foreach (var current in expected.RootGroup.GetEntries(true)) current.History.Clear();
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual))) {
            Console.Error.WriteLine("History size-only comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(158);
        }
    }

    static void CompareDirectPasswordReset(string work, bool resaved)
    {
        var expected = Load(work, "restored.kdbx", "password");
        var actual = Load(work, (resaved ? "independent-" : "") + "rekeyed.kdbx", "gui-password");
        if (actual.MasterKeyChanged < Stamp || actual.MasterKeyChanged > DateTime.UtcNow.AddMinutes(1))
            throw new ManagementFailure(133);
        expected.MasterKeyChanged = actual.MasterKeyChanged;
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual))) {
            Console.Error.WriteLine("Credentials comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(134);
        }
    }

    static void CompareCredentials(string work, string oldMode, string newMode, int phase, bool resaved)
    {
        string file = phase == 1 ? "changed.kdbx" : phase == 2 ? "edited.kdbx" : "reverted.kdbx";
        var expected = Load(work, "input.kdbx", oldMode);
        var actual = Load(work, (resaved ? "independent-" : "") + file, phase == 3 ? oldMode : "changed-" + newMode);
        if (actual.MasterKeyChanged < Stamp || actual.MasterKeyChanged > DateTime.UtcNow.AddMinutes(1)) throw new ManagementFailure(120);
        expected.MasterKeyChanged = actual.MasterKeyChanged;
        if (phase >= 2) {
            var entry = expected.RootGroup.Groups.Single(g => g.Name == "Nested 合成").Entries.GetAt(0);
            var observed = actual.RootGroup.FindEntry(entry.Uuid, true);
            if (observed == null || observed.History.UCount != 3) throw new ManagementFailure(121);
            entry.CreateBackup(); entry.Strings.Set("After credential change", new ProtectedString(true, "synthetic changed field"));
            if (observed.LastModificationTime < Stamp || observed.LastModificationTime > DateTime.UtcNow.AddMinutes(1)) throw new ManagementFailure(122);
            entry.LastModificationTime = observed.LastModificationTime;
        }
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual))) {
            Console.Error.WriteLine("Credentials comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(123);
        }
    }

    static void CompareAttachments(string work, string mode, int phase, bool resaved)
    {
        string file = phase == 1 ? "added.kdbx" : phase == 2 ? "removed.kdbx" : "restored.kdbx";
        var expected = Load(work, "input.kdbx", mode);
        var actual = Load(work, (resaved ? "independent-" : "") + file, mode);
        var entry = expected.RootGroup.Groups.Single(g => g.Name == "Nested 合成").Entries.GetAt(0);
        var observed = actual.RootGroup.FindEntry(entry.Uuid, true);
        if (observed == null || observed.History.UCount != (uint)(2 + phase)) throw new ManagementFailure(110);
        entry.CreateBackup();
        entry.Binaries.Set("added.bin", new ProtectedBinary(true, new byte[] {9, 0, 253, 44}));
        entry.LastModificationTime = phase >= 2 ? observed.History.GetAt(3).LastModificationTime : observed.LastModificationTime;
        if (entry.LastModificationTime < Stamp || entry.LastModificationTime > DateTime.UtcNow.AddMinutes(1)) throw new ManagementFailure(111);
        if (phase >= 2) {
            entry.CreateBackup(); entry.Binaries.Remove("shared.bin");
            entry.LastModificationTime = phase == 3 ? observed.History.GetAt(4).LastModificationTime : observed.LastModificationTime;
        }
        if (phase == 3) {
            entry.RestoreFromBackup(2); entry.Touch(true, false);
            entry.LastModificationTime = observed.LastModificationTime; entry.LastAccessTime = observed.LastAccessTime;
        }
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual))) {
            Console.Error.WriteLine("Attachment comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(112);
        }
    }

    static void CompareLargeAttachment(string work, string mode, bool resaved)
    {
        var expected = Load(work, "input.kdbx", mode);
        var actual = Load(work, resaved ? "independent-rust.kdbx" : "rust.kdbx", mode);
        var entry = expected.RootGroup.Groups.Single(g => g.Name == "Nested 合成").Entries.GetAt(0);
        var observed = actual.RootGroup.FindEntry(entry.Uuid, true);
        if (observed == null || observed.History.UCount != entry.History.UCount + 1) throw new ManagementFailure(134);
        entry.CreateBackup();
        entry.Strings.Set(PwDefs.TitleField, new ProtectedString(false, "SYNTHETIC_LARGE_ATTACHMENT"));
        entry.Binaries.Set("large.bin", new ProtectedBinary(true, File.ReadAllBytes(Path.Combine(work, "large-input.bin"))));
        entry.LastModificationTime = observed.LastModificationTime;
        if (entry.LastModificationTime < Stamp || entry.LastModificationTime > DateTime.UtcNow.AddMinutes(1)) throw new ManagementFailure(135);
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual))) throw new ManagementFailure(136);
    }

    static void CompareStandardFields(string work, string mode, string uuid = null)
    {
        var expected = Load(work, "input.kdbx", mode);
        var actual = Load(work, "rust.kdbx", mode);
        var entry = uuid == null ? expected.RootGroup.Groups.Single(g => g.Name == "Nested 合成").Entries.GetAt(0)
            : expected.RootGroup.FindEntry(new PwUuid(Convert.FromBase64String(uuid)), true);
        var observed = actual.RootGroup.FindEntry(entry.Uuid, true);
        if (observed == null || observed.History.UCount != entry.History.UCount + 1) throw new ManagementFailure(131);
        entry.CreateBackup();
        foreach (string name in new[] { "Title", "UserName", "Password", "URL", "Notes" })
        {
            if (entry.Strings.Get(name) == null || observed.Strings.Get(name) != null) throw new ManagementFailure(132);
            entry.Strings.Remove(name);
        }
        entry.LastModificationTime = observed.LastModificationTime;
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual))) throw new ManagementFailure(133);
    }

    static void CompareRemovedFields(string work, string mode, int phase, bool resaved)
    {
        string file = phase == 1 ? "removed-protected.kdbx" : phase == 2 ? "removed-both.kdbx" : "restored-fields.kdbx";
        var expected = Load(work, "input.kdbx", mode);
        var actual = Load(work, (resaved ? "independent-" : "") + file, mode);
        var entry = expected.RootGroup.Groups.Single(g => g.Name == "Nested 合成").Entries.GetAt(0);
        var observed = actual.RootGroup.FindEntry(entry.Uuid, true);
        if (observed == null || observed.History.UCount != 2U + (uint)phase) throw new ManagementFailure(121);
        entry.CreateBackup();
        entry.Strings.Remove("Synthetic protected");
        var first = phase == 1 ? observed : observed.History.GetAt(3);
        if (first.LastModificationTime < Stamp || first.LastModificationTime > DateTime.UtcNow.AddMinutes(1)) throw new ManagementFailure(122);
        entry.LastModificationTime = first.LastModificationTime;
        if (phase >= 2) {
            entry.CreateBackup(); entry.Strings.Remove("Synthetic empty");
            var second = phase == 2 ? observed : observed.History.GetAt(4);
            if (second.LastModificationTime < first.LastModificationTime || second.LastModificationTime > DateTime.UtcNow.AddMinutes(1)) throw new ManagementFailure(123);
            entry.LastModificationTime = second.LastModificationTime;
        }
        if (phase == 3) {
            entry.RestoreFromBackup(2); entry.Touch(true, false);
            if (observed.LastModificationTime != observed.LastAccessTime) throw new ManagementFailure(124);
            entry.LastModificationTime = observed.LastModificationTime;
            entry.LastAccessTime = observed.LastAccessTime;
        }
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual))) {
            Console.Error.WriteLine("Field removal comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(125);
        }
    }

    static void CompareHistory(string work, string mode, bool undo, bool resaved)
    {
        string file = (undo ? "undone.kdbx" : "restored.kdbx");
        var expected = Load(work, "input.kdbx", mode);
        var actual = Load(work, (resaved ? "independent-" : "") + file, mode);
        var entry = expected.RootGroup.Groups.Single(g => g.Name == "Nested 合成").Entries.GetAt(0);
        var observed = actual.RootGroup.FindEntry(entry.Uuid, true);
        if (observed == null || observed.History.UCount != (undo ? 5U : 4U)) throw new ManagementFailure(101);
        entry.CreateBackup();
        entry.Strings.Set("Notes", new ProtectedString(true, "SYNTHETIC_BEFORE_HISTORY_RESTORE"));
        entry.LastModificationTime = observed.History.GetAt(3).LastModificationTime;
        entry.RestoreFromBackup(0);
        entry.Touch(true, false);
        var first = undo ? observed.History.GetAt(4) : observed;
        if (first.LastModificationTime != first.LastAccessTime || first.LastModificationTime < Stamp || first.LastModificationTime > DateTime.UtcNow.AddMinutes(1)) throw new ManagementFailure(102);
        entry.LastModificationTime = first.LastModificationTime;
        entry.LastAccessTime = first.LastAccessTime;
        if (undo) {
            entry.RestoreFromBackup(3); entry.Touch(true, false);
            if (observed.LastModificationTime != observed.LastAccessTime || observed.LastModificationTime < first.LastModificationTime || observed.LastModificationTime > DateTime.UtcNow.AddMinutes(1)) throw new ManagementFailure(103);
            entry.LastModificationTime = observed.LastModificationTime;
            entry.LastAccessTime = observed.LastAccessTime;
            if (!resaved && !observed.Strings.Get("Notes").IsProtected) throw new ManagementFailure(104);
        }
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual))) {
            Console.Error.WriteLine("History comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(105);
        }
    }

    // Actual GUI restore without the harness's preceding synthetic edit.
    static void CompareDirectHistory(string work, string mode, bool resaved)
    {
        var expected = Load(work, "input.kdbx", mode);
        var actual = Load(work, (resaved ? "independent-" : "") + "restored.kdbx", mode);
        var entry = expected.RootGroup.Groups.Single(g => g.Name == "Nested 合成").Entries.GetAt(0);
        var observed = actual.RootGroup.FindEntry(entry.Uuid, true);
        if (entry.History.UCount != 2 || observed == null || observed.History.UCount != 3)
            throw new ManagementFailure(106);
        entry.RestoreFromBackup(0);
        entry.Touch(true, false);
        if (observed.LastModificationTime != observed.LastAccessTime ||
            observed.LastModificationTime < Stamp || observed.LastModificationTime > DateTime.UtcNow.AddMinutes(1))
            throw new ManagementFailure(107);
        entry.LastModificationTime = observed.LastModificationTime;
        entry.LastAccessTime = observed.LastAccessTime;
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual))) {
            Console.Error.WriteLine("History comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(108);
        }
    }

    static void CompareRecycle(string work, string mode, int phase, bool resaved)
    {
        if (phase < 1 || phase > 8) throw new ManagementFailure(91);
        var expected = Load(work, "input.kdbx", mode);
        var actual = Load(work, (resaved ? "independent-recycle-" : "recycle-") + phase + ".kdbx", mode);
        var nested = expected.RootGroup.Groups.Single(g => g.Name == "Nested 合成");
        var bin = expected.RootGroup.FindGroup(expected.RecycleBinUuid, true);
        var first = nested.Entries.GetAt(0);
        DateTime originalEntryClock = first.LocationChanged, originalGroupClock = nested.LocationChanged;
        Action<PwEntry, PwGroup> moveEntry = (entry, target) => { var old = entry.ParentGroup; old.Entries.Remove(entry); target.AddEntry(entry, true); entry.PreviousParentGroup = old.Uuid; };
        Action<PwGroup, PwGroup> moveGroup = (group, target) => { var old = group.ParentGroup; old.Groups.Remove(group); target.AddGroup(group, true); group.PreviousParentGroup = old.Uuid; };
        Action<PwUuid> tombstone = uuid => {
            var observed = actual.DeletedObjects.SingleOrDefault(o => o.Uuid.Equals(uuid));
            if (observed == null || observed.DeletionTime > DateTime.UtcNow.AddMinutes(1) || observed.DeletionTime < Stamp) throw new ManagementFailure(92);
            expected.DeletedObjects.Add(new PwDeletedObject(uuid, observed.DeletionTime));
        };
        moveEntry(first, bin);
        if (phase >= 2) moveEntry(first, nested);
        if (phase >= 3) moveGroup(nested, bin);
        if (phase >= 4) moveGroup(nested, expected.RootGroup);
        if (phase >= 5) {
            moveEntry(first, bin); moveGroup(nested, bin);
            bin.Groups.Remove(nested); tombstone(nested.Uuid);
            foreach (var entry in expected.RootGroup.GetEntries(true)) {
                if (entry.PreviousParentGroup.Equals(nested.Uuid)) entry.PreviousParentGroup = PwUuid.Zero;
                foreach (var history in entry.History) if (history.PreviousParentGroup.Equals(nested.Uuid)) history.PreviousParentGroup = PwUuid.Zero;
            }
        }
        if (phase >= 6) moveEntry(first, expected.RootGroup);
        if (phase >= 7) { moveEntry(first, bin); bin.Entries.Remove(first); tombstone(first.Uuid); }
        if (phase >= 8) {
            foreach (var entry in bin.Entries.ToList()) { tombstone(entry.Uuid); bin.Entries.Remove(entry); }
        }
        if (phase <= 6) {
            var observed = actual.RootGroup.FindEntry(first.Uuid, true);
            if (observed == null || observed.LocationChanged < originalEntryClock || observed.LocationChanged > DateTime.UtcNow.AddMinutes(1)) throw new ManagementFailure(93);
            first.LocationChanged = observed.LocationChanged;
        }
        if (phase >= 3 && phase <= 4) {
            var observed = actual.RootGroup.FindGroup(nested.Uuid, true);
            if (observed == null || observed.LocationChanged < originalGroupClock || observed.LocationChanged > DateTime.UtcNow.AddMinutes(1)) throw new ManagementFailure(94);
            nested.LocationChanged = observed.LocationChanged;
        }
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual))) {
            Console.Error.WriteLine("Recycle comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(95);
        }
    }

    static void PopulateDisabledPolicy(PwDatabase db, string scenario)
    {
        if (!new[] { "entry", "group", "ancestor" }.Contains(scenario)) throw new ArgumentException();
        var nested = db.RootGroup.Groups.Single(g => g.Name == "Nested 合成");
        var bin = db.RootGroup.FindGroup(db.RecycleBinUuid, true);
        // Keep a former-parent reference in both current and historical data;
        // deleting the active subtree must clear these references, not its owner.
        var survivor = bin.Entries.GetAt(0);
        survivor.PreviousParentGroup = nested.Uuid;
        survivor.Binaries.Set("survivor-history.bin", new ProtectedBinary(false, new byte[] { 27, 0, 253, 81 }));
        survivor.CreateBackup();
        survivor.Binaries.Remove("survivor-history.bin");
        nested.AddGroup(new PwGroup(true, true, "Synthetic delete child", PwIcon.Folder), true);
        if (scenario == "ancestor")
        {
            var parent = db.RootGroup;
            for (int index = 0; index < 84; ++index)
            {
                var child = new PwGroup(true, true, index == 0 ? "Synthetic recycle ancestor" : "Synthetic recycle depth", PwIcon.Folder);
                parent.AddGroup(child, true); parent = child;
            }
            bin.ParentGroup.Groups.Remove(bin);
            parent.AddGroup(bin, true);
            bin.PreviousParentGroup = db.RootGroup.Uuid;
        }
    }

    static void CompareDisabledPolicy(string work, string mode, string scenario, int phase, bool resaved)
    {
        if (!new[] { "entry", "group", "ancestor" }.Contains(scenario) || phase < 1 || phase > 2) throw new ManagementFailure(131);
        var expected = Load(work, "input.kdbx", mode);
        var actual = Load(work, (resaved ? "independent-disabled-" : "disabled-") + phase + ".kdbx", mode);
        var nested = expected.RootGroup.Groups.Single(g => g.Name == "Nested 合成");
        var first = nested.Entries.GetAt(0);
        if (actual.RecycleBinEnabled || !actual.RecycleBinUuid.Equals(expected.RecycleBinUuid) ||
            actual.RecycleBinChanged < expected.RecycleBinChanged || actual.RecycleBinChanged > DateTime.UtcNow.AddMinutes(1) ||
            actual.SettingsChanged < expected.SettingsChanged || actual.SettingsChanged > DateTime.UtcNow.AddMinutes(1)) throw new ManagementFailure(132);
        expected.RecycleBinEnabled = false;
        expected.RecycleBinChanged = actual.RecycleBinChanged;
        expected.SettingsChanged = actual.SettingsChanged;
        if (phase == 2)
        {
            var disabled = Load(work, "disabled-1.kdbx", mode);
            if (actual.RecycleBinChanged != disabled.RecycleBinChanged || actual.SettingsChanged != disabled.SettingsChanged) throw new ManagementFailure(133);
            Action<PwUuid> tombstone = uuid => {
                var observed = actual.DeletedObjects.SingleOrDefault(o => o.Uuid.Equals(uuid));
                if (observed == null || observed.DeletionTime > DateTime.UtcNow.AddMinutes(1) || observed.DeletionTime < Stamp) throw new ManagementFailure(134);
                expected.DeletedObjects.Add(new PwDeletedObject(uuid, observed.DeletionTime));
            };
            if (scenario == "entry")
            {
                nested.Entries.Remove(first); tombstone(first.Uuid);
            }
            else if (scenario == "group")
            {
                var removed = nested.GetGroups(true).Select(group => group.Uuid).Concat(new[] { nested.Uuid }).ToList();
                foreach (var entry in nested.GetEntries(true)) tombstone(entry.Uuid);
                foreach (var uuid in removed) tombstone(uuid);
                nested.ParentGroup.Groups.Remove(nested);
                foreach (var entry in expected.RootGroup.GetEntries(true))
                {
                    if (removed.Any(uuid => uuid.Equals(entry.PreviousParentGroup))) entry.PreviousParentGroup = PwUuid.Zero;
                    foreach (var old in entry.History)
                        if (removed.Any(uuid => uuid.Equals(old.PreviousParentGroup))) old.PreviousParentGroup = PwUuid.Zero;
                }
            }
            // Ancestor deletion was refused: every field, attachment, historical
            // byte and metadata value must remain identical to the disabled state.
        }
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual)))
        {
            Console.Error.WriteLine("Disabled recycle comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(135);
        }
    }

    static void InspectNew(string work, string mode)
    {
        var db = Load(work, "input.kdbx", mode);
        InspectNewLoaded(db, "SYNTHETIC_NEW_VAULT");
    }

    static void InspectNewLoaded(PwDatabase db, string title, uint entries = 0)
    {
        if (db.RootGroup.Name != title || db.RootGroup.GetEntries(true).UCount != entries || db.RootGroup.Groups.UCount != 0) throw new ManagementFailure(71);
        if (db.HistoryMaxItems != 10 || db.HistoryMaxSize != 6 * 1024 * 1024) throw new ManagementFailure(74);
        if (!db.DataCipherUuid.Equals(new StandardAesEngine().CipherUuid) || !db.KdfParameters.KdfUuid.Equals(new Argon2Kdf(Argon2Type.ID).Uuid)) throw new ManagementFailure(72);
        if (db.KdfParameters.GetUInt64(Argon2Kdf.ParamMemory, 0) != 67108864UL || db.KdfParameters.GetUInt64(Argon2Kdf.ParamIterations, 0) != 3UL || db.KdfParameters.GetUInt32(Argon2Kdf.ParamParallelism, 0) != 2) throw new ManagementFailure(73);
    }

    static void InspectTypedCreation(string work, string mode, string title = "Synthetic Typed Creation", string entryTitle = null)
    {
        var original = Load(work, "Synthetic Typed Creation.kdbx", mode);
        InspectNewLoaded(original, title, entryTitle == null ? 0U : 1U);
        if (entryTitle != null) {
            var entry = original.RootGroup.GetEntries(true).GetAt(0);
            if (entry.Strings.ReadSafe("Title") != entryTitle || entry.History.UCount != 0 || entry.Binaries.UCount != 0) throw new ManagementFailure(76);
        }
        var expected = Canonical(original);
        SaveNew(original, Path.Combine(work, "independent-typed-creation.kdbx"));
        var reopened = Load(work, "independent-typed-creation.kdbx", mode);
        InspectNewLoaded(reopened, title, entryTitle == null ? 0U : 1U);
        if (!XNode.DeepEquals(expected, Canonical(reopened))) throw new ManagementFailure(75);
    }

    static void CompareManagement(string work, string mode, string candidate = "rust.kdbx", bool sourceWireProtection = true)
    {
        var before = Load(work, "input.kdbx", mode);
        var after = Load(work, candidate, mode);
        CompareManagementLoaded(before, after, candidate, sourceWireProtection);
    }

    static void CompareMovement(string work, string mode, string candidate = "rust.kdbx")
    {
        var before = Load(work, "input.kdbx", mode);
        var after = Load(work, candidate, mode);
        var group = after.RootGroup.GetGroups(true).Single(g => g.Name == "SYNTHETIC_RENAMED_GROUP");
        var original = before.RootGroup.GetEntries(true).OrderBy(e => e.Uuid.ToHexString(), StringComparer.Ordinal).First();
        var moved = after.RootGroup.FindEntry(original.Uuid, true);
        if (group.ParentGroup.Name != "Nested 合成" || !group.PreviousParentGroup.Equals(before.RootGroup.Uuid) || !moved.ParentGroup.Uuid.Equals(group.Uuid) || !moved.PreviousParentGroup.Equals(original.ParentGroup.Uuid)) throw new ManagementFailure(81);
        if (group.Entries.UCount != 2 || moved.LocationChanged < original.LocationChanged) throw new ManagementFailure(82);
        // Reverse only the independently verified structural changes so the
        // existing exact rich comparator can verify every other persisted value.
        group.Entries.Remove(moved);
        after.RootGroup.FindGroup(original.ParentGroup.Uuid, true).AddEntry(moved, true);
        moved.LocationChanged = original.LocationChanged;
        moved.PreviousParentGroup = original.PreviousParentGroup;
        group.ParentGroup.Groups.Remove(group);
        after.RootGroup.AddGroup(group, true);
        CompareManagementLoaded(before, after, candidate, true);
    }

    static void CompareManagementLoaded(PwDatabase before, PwDatabase after, string candidate, bool sourceWireProtection)
    {
        var groups = after.RootGroup.Groups.Where(g => g.Name == "SYNTHETIC_RENAMED_GROUP").ToList();
        if (groups.Count != 1 || groups[0].Entries.UCount != 1 || groups[0].Groups.UCount != 0) throw new ManagementFailure(1);
        var entry = groups[0].Entries.GetAt(0);
        var expected = new Dictionary<string, string> { {"Title", "SYNTHETIC_CREATED_TITLE"}, {"UserName", "SYNTHETIC_CREATED_USERNAME"}, {"Password", "SYNTHETIC_CREATED_PASSWORD"}, {"URL", "https://synthetic.invalid/created"}, {"Notes", "合成新建\n第二行"}, {"Synthetic created custom", "SYNTHETIC_CREATED_CUSTOM"} };
        if (entry.Strings.UCount != expected.Count || entry.History.UCount != 0 || entry.Binaries.UCount != 0) throw new ManagementFailure(2);
        foreach (var item in expected) if (entry.Strings.ReadSafe(item.Key) != item.Value) throw new ManagementFailure(3);
        if (!entry.Strings.Get("Password").IsProtected || !entry.Strings.Get("Synthetic created custom").IsProtected || entry.Strings.Get("Title").IsProtected) throw new ManagementFailure(4);
        // The marker-restricted create-fields input explicitly sets these three
        // wire defaults true. KeePass Load resets MemoryProtection to defaults;
        // its later Save normalizes standard fields to those default flags. Do
        // not mistake the post-Load defaults for the original wire policy.
        bool expectedStandardProtection = sourceWireProtection && (candidate == "rust.kdbx");
        if (entry.Strings.Get("UserName").IsProtected != expectedStandardProtection) throw new ManagementFailure(51);
        if (entry.Strings.Get("URL").IsProtected != expectedStandardProtection) throw new ManagementFailure(52);
        if (entry.Strings.Get("Notes").IsProtected != expectedStandardProtection) throw new ManagementFailure(53);
        after.RootGroup.Groups.Remove(groups[0]);
        if (!XNode.DeepEquals(Canonical(before), Canonical(after))) { Console.Error.WriteLine("Management comparison failed: " + Difference(Canonical(before), Canonical(after))); throw new ManagementFailure(6); }
    }

    static void CompareEdited(string work, string mode, string candidate = "rust-edited.kdbx", bool fullFields = false)
    {
        var expected = Load(work, "input.kdbx", mode);
        var actual = Load(work, candidate, mode);
        // Match Rust UUID byte ordering, not titles, group traversal or histories.
        var entry = expected.RootGroup.GetEntries(true)
            .OrderBy(e => Convert.ToHexString(e.Uuid.UuidBytes), StringComparer.Ordinal).First();
        var edited = actual.RootGroup.FindEntry(entry.Uuid, true);
        if (edited == null || Math.Abs((DateTime.UtcNow - edited.LastModificationTime).TotalMinutes) > 10)
            throw new InvalidDataException();
        bool protection = entry.Strings.Get(PwDefs.TitleField).IsProtected;
        // Use the independent client's backup API to define chronological and
        // attachment/history semantics. Only the new modification time varies.
        entry.CreateBackup();
        entry.Strings.Set(PwDefs.TitleField, new ProtectedString(protection, "SYNTHETIC_EDITED_TITLE"));
        if (fullFields)
        {
            var changes = new Dictionary<string,string> {
                { "UserName", "SYNTHETIC_EDITED_USERNAME" }, { "Password", "SYNTHETIC_EDITED_PASSWORD" },
                { "URL", "https://synthetic.invalid/edited" }, { "Notes", "合成修改\n第二行" },
                { "Synthetic edit custom", "SYNTHETIC_EDITED_CUSTOM" }
            };
            foreach (var change in changes)
            {
                var previous = entry.Strings.Get(change.Key);
                bool databaseDefault = change.Key == "UserName" ? expected.MemoryProtection.ProtectUserName : change.Key == "URL" ? expected.MemoryProtection.ProtectUrl : change.Key == "Notes" && expected.MemoryProtection.ProtectNotes;
                bool protect = change.Key == "Password" || change.Key == "Synthetic edit custom" || (previous != null ? previous.IsProtected : databaseDefault);
                entry.Strings.Set(change.Key, new ProtectedString(protect, change.Value));
            }
        }
        entry.LastModificationTime = edited.LastModificationTime;
        var before = Canonical(expected);
        var after = Canonical(actual);
        if (!XNode.DeepEquals(before, after))
        {
            Console.Error.WriteLine("Independent edited comparison failed: " + Difference(before, after));
            throw new InvalidDataException();
        }
    }

    // Authenticated adversarial fixtures ONLY. This reuses an IV under fixed synthetic
    // credentials to mutate a known AES fixture; it must never become an application API.
    // Upstream crypto/format sources remain unchanged. Reflection accesses only pinned
    // upstream key derivation helpers; the mutated payload never leaves process memory.
    static void MutateUnknown(string work, string variant)
    {
        byte[] original = File.ReadAllBytes(Path.Combine(work, "input.kdbx"));
        if (original.Length > 32 * 1024 * 1024) throw new ArgumentException();
        var db = NewDb();
        var loader = new KdbxFile(db);
        loader.Load(new MemoryStream(original, false), KdbxFormat.Default, null);
        if (!db.DataCipherUuid.Equals(new StandardAesEngine().CipherUuid)) throw new ArgumentException();
        int offset = 12;
        byte[] iv = null;
        while (true)
        {
            byte kind = original[offset];
            int length = BitConverter.ToInt32(original, offset + 1);
            if (kind == 7) iv = original.Skip(offset + 5).Take(length).ToArray();
            offset += 5 + length;
            if (kind == 0) break;
        }
        byte[] header = original.Take(offset).ToArray();
        var flags = BindingFlags.Instance | BindingFlags.NonPublic;
        object[] derived = { null, 32, null };
        typeof(KdbxFile).GetMethod("ComputeKeys", flags).Invoke(loader, derived);
        byte[] cipherKey = (byte[])derived[0], hmacKey = (byte[])derived[2];
        var decoded = new MemoryStream();
        using (var blocks = new HmacBlockStream(new MemoryStream(original, offset + 64, original.Length - offset - 64), false, true, hmacKey))
        using (var clear = new StandardAesEngine().DecryptStream(blocks, cipherKey, iv))
        using (var gzip = new System.IO.Compression.GZipStream(clear, System.IO.Compression.CompressionMode.Decompress))
            gzip.CopyTo(decoded);
        byte[] payload = decoded.ToArray();
        int inner = 0;
        while (true)
        {
            byte kind = payload[inner];
            int length = BitConverter.ToInt32(payload, inner + 1);
            inner += 5 + length;
            if (kind == 0) break;
        }
        string xml = System.Text.Encoding.UTF8.GetString(payload, inner, payload.Length - inner);
        if (variant == "element") xml = xml.Replace("<Meta>", "<Meta><SyntheticFuture>opaque</SyntheticFuture>");
        else if (variant == "attribute") xml = xml.Replace("<DatabaseName>", "<DatabaseName SyntheticFuture=\"true\">");
        else if (variant == "comment") xml = xml.Replace("<Meta>", "<Meta><!--synthetic extension-->");
        else if (variant == "header-comment")
        {
            byte[] field = { 1, 4, 0, 0, 0, 7, 7, 7, 7 };
            header = header.Take(12).Concat(field).Concat(header.Skip(12)).ToArray();
        }
        else if (variant.StartsWith("reference-", StringComparison.Ordinal))
        {
            var document = XDocument.Parse(xml, LoadOptions.PreserveWhitespace);
            var entries = document.Descendants("Entry").Where(e => e.Parent.Name.LocalName != "History").ToArray();
            var entry = entries[0];
            string absent = Convert.ToBase64String(Enumerable.Repeat((byte)250, 16).ToArray());
            if (variant == "reference-duplicate-entry") entries[1].Element("UUID").Value = entry.Element("UUID").Value;
            else if (variant == "reference-duplicate-group") document.Descendants("Group").Skip(1).First().Element("UUID").Value = document.Descendants("Group").First().Element("UUID").Value;
            else if (variant == "reference-current-binary") entry.Elements("Binary").First().Element("Value").SetAttributeValue("Ref", "999999");
            else if (variant == "reference-history-binary") entry.Element("History").Elements("Entry").First().Elements("Binary").First().Element("Value").SetAttributeValue("Ref", "999999");
            else if (variant == "reference-history-uuid") entry.Element("History").Elements("Entry").First().Element("UUID").Value = absent;
            else if (variant == "reference-icon") entry.Element("CustomIconUUID").Value = absent;
            else if (variant == "reference-parent") entry.Element("PreviousParentGroup").Value = absent;
            else throw new ArgumentException();
            xml = document.ToString(SaveOptions.DisableFormatting);
        }
        else if (variant.StartsWith("duplicate-", StringComparison.Ordinal))
        {
            var document = XDocument.Parse(xml, LoadOptions.PreserveWhitespace);
            var entry = document.Descendants("Entry").First(e => e.Parent.Name.LocalName != "History");
            XElement item;
            if (variant == "duplicate-string" || variant == "duplicate-escaped-string")
                item = entry.Elements("String").First(e => (string)e.Element("Key") == PwDefs.TitleField);
            else if (variant == "duplicate-history-string")
                item = entry.Element("History").Elements("Entry").First().Elements("String").First(e => (string)e.Element("Key") == PwDefs.TitleField);
            else if (variant == "duplicate-binary") item = entry.Elements("Binary").First();
            else if (variant == "duplicate-custom") item = entry.Element("CustomData").Elements("Item").First();
            else if (variant == "duplicate-meta-custom") item = document.Root.Element("Meta").Element("CustomData").Elements("Item").First();
            else throw new ArgumentException();
            var duplicate = new XElement(item);
            if (duplicate.Name.LocalName != "Binary")
            {
                if (String.Equals((string)duplicate.Element("Value").Attribute("Protected"), "True", StringComparison.OrdinalIgnoreCase)) throw new ArgumentException();
                duplicate.Element("Value").Value = "synthetic duplicate value";
            }
            item.AddAfterSelf(duplicate);
            xml = document.ToString(SaveOptions.DisableFormatting);
            if (variant == "duplicate-escaped-string")
                xml = xml.Replace("<Key>Title</Key>", "<Key>&#84;itle</Key>");
        }
        else throw new ArgumentException();
        byte[] updated = payload.Take(inner).Concat(System.Text.Encoding.UTF8.GetBytes(xml)).ToArray();
        var packed = new MemoryStream();
        using (var gzip = new System.IO.Compression.GZipStream(packed, System.IO.Compression.CompressionMode.Compress, true))
            gzip.Write(updated);
        using (var output = new FileStream(Path.Combine(work, "mutated.kdbx"), FileMode.CreateNew, FileAccess.Write))
        {
            output.Write(header);
            output.Write(SHA256.HashData(header));
            output.Write((byte[])typeof(KdbxFile).GetMethod("ComputeHeaderHmac", flags).Invoke(loader, new object[] { header, hmacKey }));
            using (var blocks = new HmacBlockStream(output, true, true, hmacKey))
            using (var cipher = new StandardAesEngine().EncryptStream(blocks, cipherKey, iv))
                cipher.Write(packed.ToArray());
        }
        MemUtil.ZeroByteArray(cipherKey);
        MemUtil.ZeroByteArray(hmacKey);
    }

    static void SelfTest()
    {
        var db = NewDb();
        Configure(db, "aes-aes");
        Populate(db);
        var encoded = new MemoryStream();
        new KdbxFile(db).Save(encoded, null, KdbxFormat.Default, null);
        byte[] bytes = encoded.ToArray();
        if (BitConverter.ToUInt32(bytes, 8) != 0x00040001) throw new InvalidDataException();
        var read = NewDb();
        new KdbxFile(read).Load(new MemoryStream(bytes, false), KdbxFormat.Default, null);
        var expected = Canonical(db);
        if (!XNode.DeepEquals(expected, Canonical(read))) throw new InvalidDataException();
        Action<PwDatabase>[] mutations = {
            d => d.MasterKeyChangeForceOnce = false,
            d => d.RecycleBinUuid = PwUuid.Zero,
            d => d.PublicCustomData.SetBool("Synthetic.Bool", false),
            d => d.CustomData.Set("_LAST_MODIFIED", "synthetic-mutated", null),
            d => d.CustomData.Set("Keeplune.Synthetic", " 合成 metadata & <xml>\n", Stamp.AddDays(1)),
            d => d.CustomIcons[0].Name = "synthetic-mutated",
            d => d.RootGroup.Groups.GetAt(0).Entries.GetAt(0).History.GetAt(0).Binaries.Set("history-only.bin", new ProtectedBinary(false, new byte[] { 42 })),
            d => d.RootGroup.Groups.GetAt(0).Entries.GetAt(0).Strings.Set("Synthetic protected", new ProtectedString(false, " 合成 & <xml>\n")),
            d => {
                var e = d.RootGroup.Groups.GetAt(0).Entries.GetAt(0);
                var reversed = new PwObjectList<PwEntry>();
                reversed.Add(e.History.GetAt(1)); reversed.Add(e.History.GetAt(0));
                e.History = reversed;
            }
        };
        foreach (var mutate in mutations)
        {
            var changed = NewDb();
            new KdbxFile(changed).Load(new MemoryStream(bytes, false), KdbxFormat.Default, null);
            mutate(changed);
            if (XNode.DeepEquals(expected, Canonical(changed))) throw new InvalidDataException();
        }
    }

    static int Main(string[] args)
    {
        try
        {
            if (args.Length == 0)
            {
                SelfTest();
                Console.WriteLine("PASS: independent KeePass 2.61.1 engine synthetic in-memory KDBX 4.1 save/load");
                return 0;
            }
            if (args[0].StartsWith("structural-", StringComparison.Ordinal)) return StructuralMain(args);
            string work = args[1];
            if (File.ReadAllText(Path.Combine(work, ".keeplune-interop-fixture")) != "synthetic-only-v1\n") throw new ArgumentException();
            string mode = args.Length > 3 ? args[3] : "password";
            if (!new[] { "password", "combo", "keyfile", "empty-combo" }.Contains(mode)) throw new ArgumentException();
            if (args[0] == "create-history-attachments-gui" || args[0] == "create-totp-gui" || args[0] == "create" || args[0] == "create-fields" || args[0] == "create-standard-fields" || args[0] == "create-four-zero" || args[0] == "create-disabled-policy")
            {
                if (mode != "password")
                {
                    using (var key = new FileStream(Path.Combine(work, "synthetic.keyx"), FileMode.CreateNew)) key.Write(Enumerable.Repeat((byte)7, 32).ToArray());
                }
                var db = NewDb(work, mode);
                Configure(db, args[2]);
                Populate(db);
                if (args[0] == "create-disabled-policy") PopulateDisabledPolicy(db, args[4]);
                if (args[0] == "create-fields" || args[0] == "create-standard-fields")
                {
                    db.MemoryProtection.ProtectUserName = true;
                    db.MemoryProtection.ProtectUrl = true;
                    db.MemoryProtection.ProtectNotes = true;
                }
                if (args[0] == "create-standard-fields")
                {
                    foreach (PwEntry entry in db.RootGroup.GetEntries(true))
                    {
                        entry.Strings.Set(PwDefs.UserNameField, new ProtectedString(true, "Synthetic standard user"));
                        entry.Strings.Set(PwDefs.UrlField, new ProtectedString(true, "https://synthetic.invalid/standard"));
                        entry.Strings.Set(PwDefs.NotesField, new ProtectedString(true, "Synthetic standard notes"));
                    }
                }
                if (args[0] == "create-history-attachments-gui") {
                    if (mode != "password" || args[2] != "aes-aes") throw new ArgumentException();
                    PopulateHistoryAttachmentsGui(db, work);
                }
                if (args[0] == "create-totp-gui") {
                    if (mode != "password" || args[2] != "aes-aes") throw new ArgumentException();
                    PopulateTotpGui(db, work);
                }
                SaveNew(db, Path.Combine(work, "input.kdbx"), args[0] == "create-four-zero" ? 0x00040000U : 0U);
                if (args[0] == "create-history-attachments-gui") VerifyHistoryAttachmentsGui(work);
            }
            else if (args[0] == "compare-typed-recovery-copy") CompareTypedRecoveryCopy(work, args[4], args.Length > 5 && args[5] == "resaved");
            else if (args[0] == "resave-typed-recovery-copy") ResaveTypedRecoveryCopy(work, args[4]);
            else if (args[0] == "compare-typed-session-copy") CompareTypedSessionCopy(work, args[4], args.Length > 5 && args[5] == "resaved");
            else if (args[0] == "resave-typed-session-copy") ResaveTypedSessionCopy(work, args[4]);
            else if (args[0] == "compare-typed-manual-backup") CompareTypedManualBackup(work, args[4], args.Length > 5 && args[5] == "resaved");
            else if (args[0] == "resave-typed-manual-backup") ResaveTypedManualBackup(work, args[4]);
            else if (args[0] == "compare-typed-recovery-cleanup") CompareTypedRecoveryCleanup(work, args.Length > 4 && args[4] == "resaved");
            else if (args[0] == "resave-typed-recovery-cleanup") ResaveTypedRecoveryCleanup(work);
            else if (args[0] == "compare-typed-editing-authorization-initial") CompareEditingAuthorizationFile(work, "initial-saved.kdbx", "Authorized Baseline");
            else if (args[0] == "compare-typed-editing-authorization") CompareTypedEditingAuthorization(work, args.Length > 4 && args[4] == "resaved");
            else if (args[0] == "resave-typed-editing-authorization") ResaveTypedEditingAuthorization(work);
            else if (args[0] == "compare-typed-backup-restore") CompareTypedBackupRestore(work, args.Length > 4 && args[4] == "resaved");
            else if (args[0] == "resave-typed-backup-restore") ResaveTypedBackupRestore(work);
            else if (args[0] == "compare-typed-recovery") CompareTypedRecovery(work, args.Length > 4 && args[4] == "resaved");
            else if (args[0] == "resave-typed-recovery") ResaveTypedRecovery(work);
            else if (args[0] == "prepare-vault-settings-external") PrepareSettingsExternal(work);
            else if (args[0] == "compare-vault-settings-copy-initial") CompareVaultSettingsCopyInitial(work);
            else if (args[0] == "compare-vault-settings-faults") CompareVaultSettingsFaults(work, args[4], args.Length > 5 && args[5] == "resaved");
            else if (args[0] == "resave-vault-settings-faults") ResaveVaultSettingsFaults(work, args[4]);
            else if (args[0] == "workspace-targets") WorkspaceTargets(work);
            else if (args[0] == "compare-workspace") CompareWorkspace(work, args[4], args.Length > 5 && args[5] == "resaved");
            else if (args[0] == "resave-workspace") SaveNew(Load(work, "result.kdbx", "password"), Path.Combine(work, "independent-result.kdbx"));
            else if (args[0] == "compare-save-as") CompareSaveAs(work, mode, args[4], args.Length > 5 && args[5] == "resaved");
            else if (args[0] == "resave-save-as") { string file = args[4] == "detached" ? "detached-copy.kdbx" : args[4] == "recovery" ? "recovered-copy.kdbx" : args[4] == "continued" ? "continued.kdbx" : args[4] == "conflict" ? "conflict-kept.kdbx" : "saved-copy.kdbx"; SaveNew(Load(work, file, mode), Path.Combine(work, "independent-" + file)); }
            else if (args[0] == "compare-typed-save") CompareTypedSave(work, int.Parse(args[4]), args.Length > 5 && args[5] == "resaved");
            else if (args[0] == "resave-typed-save") {
                string file = args[4] == "1" ? "off.kdbx" : "on.kdbx";
                SaveNew(Load(work, file, "gui-password"), Path.Combine(work, "independent-" + file));
            }
            else if (args[0] == "compare-typed-metadata") CompareTypedMetadata(work, args.Length > 4 && args[4] == "resaved");
            else if (args[0] == "compare-saved-location-name") CompareTypedMetadata(work, args.Length > 5 && args[5] == "resaved", "password", args[4]);
            else if (args[0] == "resave-saved-location-name")
                SaveNew(Load(work, "renamed.kdbx", "password"), Path.Combine(work, "independent-renamed.kdbx"));
            else if (args[0] == "resave-typed-metadata")
                SaveNew(Load(work, "renamed.kdbx", "gui-password"), Path.Combine(work, "independent-renamed.kdbx"));
            else if (args[0] == "export-history-source") ExportHistorySource(work, args.Length > 4 && args[4] == "size");
            else if (args[0] == "compare-history-import") CompareHistoryImport(work);
            else if (args[0] == "compare-delete-history") CompareDeleteHistory(work, args.Length > 4 && args[4] == "resaved");
            else if (args[0] == "resave-delete-history")
                SaveNew(Load(work, "deleted.kdbx", "gui-password"), Path.Combine(work, "independent-deleted.kdbx"));
            else if (args[0] == "compare-size-only-history") CompareSizeOnlyHistory(work, args.Length > 4 && args[4] == "resaved");
            else if (args[0] == "resave-size-only-history")
                SaveNew(Load(work, "pruned.kdbx", "gui-password"), Path.Combine(work, "independent-pruned.kdbx"));
            else if (args[0] == "compare-password-reset-direct") CompareDirectPasswordReset(work, args.Length > 4 && args[4] == "resaved");
            else if (args[0] == "resave-password-reset-direct") SaveNew(Load(work, "rekeyed.kdbx", "gui-password"), Path.Combine(work, "independent-rekeyed.kdbx"));
            else if (args[0] == "compare-credentials") CompareCredentials(work, mode, args[4], int.Parse(args[5]), args.Length > 6 && args[6] == "resaved");
            else if (args[0] == "resave-credentials") {
                string file = args[5] == "1" ? "changed.kdbx" : args[5] == "2" ? "edited.kdbx" : "reverted.kdbx";
                SaveNew(Load(work, file, args[5] == "3" ? mode : "changed-" + args[4]), Path.Combine(work, "independent-" + file));
            }
            else if (args[0] == "compare-attachments") CompareAttachments(work, mode, int.Parse(args[4]), args.Length > 5 && args[5] == "resaved");
            else if (args[0] == "resave-attachments") { string file = args[4] == "1" ? "added.kdbx" : args[4] == "2" ? "removed.kdbx" : "restored.kdbx"; var database = Load(work, file, mode); SaveNew(database, Path.Combine(work, "independent-" + file)); }
            else if (args[0] == "compare-large-attachment") CompareLargeAttachment(work, mode, args.Length > 4 && args[4] == "resaved");
            else if (args[0] == "resave-large-attachment") SaveNew(Load(work, "rust.kdbx", mode), Path.Combine(work, "independent-rust.kdbx"));
            else if (args[0] == "compare-standard-fields") CompareStandardFields(work, mode, args.Length > 4 ? args[4] : null);
            else if (args[0] == "compare-removed-fields") CompareRemovedFields(work, mode, int.Parse(args[4]), args.Length > 5 && args[5] == "resaved");
            else if (args[0] == "resave-removed-fields") {
                string file = args[4] == "1" ? "removed-protected.kdbx" : args[4] == "2" ? "removed-both.kdbx" : "restored-fields.kdbx";
                SaveNew(Load(work, file, mode), Path.Combine(work, "independent-" + file));
            }
            else if (args[0] == "compare-history-direct") CompareDirectHistory(work, mode, args.Length > 4 && args[4] == "resaved");
            else if (args[0] == "compare-history") CompareHistory(work, mode, args[4] == "undo", args.Length > 5 && args[5] == "resaved");
            else if (args[0] == "resave-history") {
                string file = args[4] == "undo" ? "undone.kdbx" : "restored.kdbx";
                SaveNew(Load(work, file, mode), Path.Combine(work, "independent-" + file));
            }
            else if (args[0] == "compare-disabled-policy") CompareDisabledPolicy(work, mode, args[4], int.Parse(args[5]), args.Length > 6 && args[6] == "resaved");
            else if (args[0] == "resave-disabled-policy") SaveNew(Load(work, "disabled-" + int.Parse(args[5]) + ".kdbx", mode), Path.Combine(work, "independent-disabled-" + int.Parse(args[5]) + ".kdbx"));
            else if (args[0] == "compare-recycle") CompareRecycle(work, mode, int.Parse(args[4]), args.Length > 5 && args[5] == "resaved");
            else if (args[0] == "resave-recycle") SaveNew(Load(work, "recycle-" + int.Parse(args[4]) + ".kdbx", mode), Path.Combine(work, "independent-recycle-" + int.Parse(args[4]) + ".kdbx"));
            else if (args[0] == "inspect-new") InspectNew(work, mode);
            else if (args[0] == "inspect-typed-creation") InspectTypedCreation(work, mode, args.Length > 4 ? args[4] : "Synthetic Typed Creation", args.Length > 5 ? args[5] : null);
            else if (args[0] == "compare-new-management") CompareManagement(work, mode, "rust.kdbx", false);
            else if (args[0] == "compare-new-management-resaved") CompareManagement(work, mode, "independent.kdbx", false);
            else if (args[0] == "compare-movement") CompareMovement(work, mode);
            else if (args[0] == "compare-movement-resaved") CompareMovement(work, mode, "independent.kdbx");
            else if (args[0] == "compare-management") CompareManagement(work, mode);
            else if (args[0] == "compare-management-resaved") CompareManagement(work, mode, "independent.kdbx");
            else if (args[0] == "compare") Compare(work, mode);
            else if (args[0] == "compare-unmodified-gui") Compare(work, "gui-password");
            else if (args[0] == "resave-unmodified-gui") SaveNew(Load(work, "rust.kdbx", "gui-password"), Path.Combine(work, "independent.kdbx"));
            else if (args[0] == "compare-unmodified-gui-resaved") Compare(work, "gui-password", "independent.kdbx");
            else if (args[0] == "resave") SaveNew(Load(work, "rust.kdbx", mode), Path.Combine(work, "independent.kdbx"));
            else if (args[0] == "compare-resaved") Compare(work, mode, "independent.kdbx");
            else if (args[0] == "compare-edit") CompareEdited(work, mode);
            else if (args[0] == "compare-fields") CompareEdited(work, mode, "rust-edited.kdbx", true);
            else if (args[0] == "compare-fields-resaved") CompareEdited(work, mode, "independent-edited.kdbx", true);
            else if (args[0] == "resave-edit") SaveNew(Load(work, "rust-edited.kdbx", mode), Path.Combine(work, "independent-edited.kdbx"));
            else if (args[0] == "compare-edited-resaved") CompareEdited(work, mode, "independent-edited.kdbx");
            else if (args[0] == "mutate") MutateUnknown(work, args[2]);
            else if (args[0] == "inspect") Load(work, "input.kdbx", mode);
            else throw new ArgumentException();
            Console.WriteLine("PASS: independent synthetic KeePass engine operation");
            return 0;
        }
        catch (ManagementFailure e) { Console.Error.WriteLine("MANAGEMENT_FAILURE_" + e.Code); return 1; }
        catch (Exception e)
        {
            Console.Error.WriteLine("Independent engine probe failed: " + e.GetType().Name);
            return 1;
        }
    }
}
