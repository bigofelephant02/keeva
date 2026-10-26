// Internal synthetic verification only. Never emit fields, credentials or XML.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Security.Cryptography;
using System.Xml.Linq;
using KeePassLib;
using KeePassLib.Keys;
using KeePassLib.Security;
using KeePassLib.Serialization;

class GuiRoundtrip
{
    sealed class Failed : Exception
    {
        internal Failed(string code) : base(code) { }
    }

    sealed class Report
    {
        internal int Entries, PreviousHistory, CurrentBinaries, HistoricalBinaries;
        internal int AddedEmptyStandardFields, XcBinaryProtectionStrengthenings;
    }

    static readonly HashSet<string> Standard = new() { "Title", "UserName", "Password", "URL", "Notes" };
    static void Require(bool condition, string code)
    {
        if (!condition) throw new Failed(code);
    }

    static PwDatabase Load(string path)
    {
        Require(File.ReadAllText(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(path)),
            ".keeplune-interop-fixture")) == "synthetic-only-v1\n", "marker");
        var key = new CompositeKey();
        key.AddUserKey(new KcpPassword("fixture-only"));
        var db = new PwDatabase();
        db.New(new IOConnectionInfo(), key);
        using var input = File.OpenRead(path);
        new KdbxFile(db).Load(input, KdbxFormat.Default, null);
        return db;
    }

    static PwEntry Target(PwDatabase db) => db.RootGroup.GetEntries(true)
        .Single(e => e.ParentGroup.Name == "Nested 合成");

    static void Fields(PwEntry before, PwEntry after, Report report,
        string changedName = null, string expected = null)
    {
        var a = before.Strings.ToDictionary(p => p.Key, p => p.Value);
        var b = after.Strings.ToDictionary(p => p.Key, p => p.Value);
        foreach (var name in a.Keys.Union(b.Keys))
        {
            if (name == changedName)
            {
                Require(b.ContainsKey(name) && b[name].ReadString() == expected, "target_value");
                if (a.ContainsKey(name)) Require(a[name].IsProtected == b[name].IsProtected, "target_protection");
                continue;
            }
            if (!a.ContainsKey(name))
            {
                // XC materializes missing empty standard fields, including in history.
                // Existing fields and all custom field keys remain strict below.
                Require(Standard.Contains(name) && b[name].ReadString() == "", "unexpected_added_field");
                report.AddedEmptyStandardFields++;
                continue;
            }
            Require(b.ContainsKey(name), "missing_field");
            Require(a[name].ReadString() == b[name].ReadString(), "field_value");
            Require(a[name].IsProtected == b[name].IsProtected, "field_protection");
        }
        if (changedName != null) Require(b.ContainsKey(changedName), "target_missing");
    }

    static void Binaries(PwEntry before, PwEntry after, bool xc, Report report)
    {
        var a = before.Binaries.ToDictionary(p => p.Key, p => p.Value);
        var b = after.Binaries.ToDictionary(p => p.Key, p => p.Value);
        Require(a.Keys.Order().SequenceEqual(b.Keys.Order()), "binary_names");
        foreach (var name in a.Keys)
        {
            var av = a[name].ReadData();
            var bv = b[name].ReadData();
            try
            {
                Require(av.SequenceEqual(bv), "binary_bytes");
                if (a[name].IsProtected != b[name].IsProtected)
                {
                    // Observed XC normalization is allowed only in its own stage.
                    // Keeplune must preserve the exact flags it received from XC.
                    Require(xc && !a[name].IsProtected && b[name].IsProtected, "binary_protection");
                    report.XcBinaryProtectionStrengthenings++;
                }
            }
            finally
            {
                CryptographicOperations.ZeroMemory(av);
                CryptographicOperations.ZeroMemory(bv);
            }
        }
    }

    static XElement Header(PwDatabase db)
    {
        var method = Assembly.Load("EngineProbe").GetType("Program")
            .GetMethod("Canonical", BindingFlags.Static | BindingFlags.NonPublic);
        return ((XElement)method.Invoke(null, new object[] { db })).Element("PublicCustomData");
    }

    static Report Compare(PwDatabase before, PwDatabase after, bool xc)
    {
        var report = new Report();
        var a = before.RootGroup.GetEntries(true).ToDictionary(e => e.Uuid.ToHexString());
        var b = after.RootGroup.GetEntries(true).ToDictionary(e => e.Uuid.ToHexString());
        Require(a.Keys.Order().SequenceEqual(b.Keys.Order()), "entries");
        int targets = 0;
        foreach (var id in a.Keys)
        {
            var old = a[id];
            var current = b[id];
            bool target = old.ParentGroup.Name == "Nested 合成";
            Require(old.ParentGroup.Uuid.Equals(current.ParentGroup.Uuid), "parent_group");
            Fields(old, current, report, target ? (xc ? "Title" : "Notes") : null,
                target ? (xc ? "Independent XC edit" : "interopnotes") : null);
            Binaries(old, current, xc, report);
            report.CurrentBinaries += (int)old.Binaries.UCount;
            Require(current.History.UCount == old.History.UCount + (target ? 1U : 0U), "history_count");
            for (uint i = 0; i < old.History.UCount; i++)
            {
                Fields(old.History.GetAt(i), current.History.GetAt(i), report);
                Binaries(old.History.GetAt(i), current.History.GetAt(i), xc, report);
                report.PreviousHistory++;
                report.HistoricalBinaries += (int)old.History.GetAt(i).Binaries.UCount;
            }
            if (target)
            {
                targets++;
                Fields(old, current.History.GetAt(old.History.UCount), report);
                Binaries(old, current.History.GetAt(old.History.UCount), xc, report);
            }
        }
        Require(targets == 1, "target_count");
        Require(XNode.DeepEquals(Header(before), Header(after)), "public_custom_header");
        var ap = before.MemoryProtection;
        var bp = after.MemoryProtection;
        Require(ap.ProtectTitle == bp.ProtectTitle && ap.ProtectUserName == bp.ProtectUserName
            && ap.ProtectPassword == bp.ProtectPassword && ap.ProtectUrl == bp.ProtectUrl
            && ap.ProtectNotes == bp.ProtectNotes, "protection_defaults");
        report.Entries = a.Count;
        return report;
    }

    static void Refuses(PwDatabase before, string afterPath, bool xc, string expected,
        Action<PwDatabase> mutate)
    {
        var candidate = Load(afterPath);
        mutate(candidate);
        try { Compare(before, candidate, xc); }
        catch (Failed failure) when (failure.Message == expected) { return; }
        throw new Failed("negative_probe");
    }

    static int Main(string[] args)
    {
        try
        {
            if (args.Length == 3 && args[2] == "credentials") return CredentialRoundtrip.Run(args[0],args[1]);
            Require(args.Length == 3 && (args[2] == "xc" || args[2] == "keeplune"), "args");
            bool xc = args[2] == "xc";
            var before = Load(args[0]);
            var report = Compare(before, Load(args[1]), xc);
            Refuses(before, args[1], xc, "field_protection", db => {
                var entry = Target(db);
                var value = entry.Strings.Get("Synthetic protected");
                entry.Strings.Set("Synthetic protected", new ProtectedString(!value.IsProtected, value.ReadString()));
            });
            Refuses(before, args[1], xc, "binary_bytes", db => {
                var entry = Target(db).History.GetAt(0);
                var value = entry.Binaries.Get("history-only.bin");
                var bytes = value.ReadData();
                try { bytes[0] ^= 1; entry.Binaries.Set("history-only.bin", new ProtectedBinary(value.IsProtected, bytes)); }
                finally { CryptographicOperations.ZeroMemory(bytes); }
            });
            Refuses(before, args[1], xc, "missing_field", db => Target(db).Strings.Remove("Synthetic empty"));
            if (!xc)
                Refuses(before, args[1], xc, "binary_protection", db => {
                    var entry = Target(db);
                    var value = entry.Binaries.Get("shared.bin");
                    var bytes = value.ReadData();
                    try { entry.Binaries.Set("shared.bin", new ProtectedBinary(!value.IsProtected, bytes)); }
                    finally { CryptographicOperations.ZeroMemory(bytes); }
                });
            Console.WriteLine("PASS: GUI roundtrip fields/protection/parents/history/attachment bytes/header"
                + "; entries=" + report.Entries + "; previousHistory=" + report.PreviousHistory
                + "; currentBinaries=" + report.CurrentBinaries + "; historicalBinaries=" + report.HistoricalBinaries
                + "; newEmptyStandardFields=" + report.AddedEmptyStandardFields
                + "; xcBinaryProtectionStrengthenings=" + report.XcBinaryProtectionStrengthenings
                + "; negativeProbes=" + (xc ? 3 : 4));
            return 0;
        }
        catch (Failed failure) { Console.Error.WriteLine("GUI_INTEROP_" + failure.Message); return 1; }
        catch (Exception) { Console.Error.WriteLine("GUI_INTEROP_INVARIANT"); return 1; }
    }
}
