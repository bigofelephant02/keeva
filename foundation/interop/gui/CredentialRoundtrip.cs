// Internal marked synthetic snapshots only. No decrypted output.
using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Security.Cryptography;
using System.Xml.Linq;
using KeePassLib;
using KeePassLib.Keys;
using KeePassLib.Security;
using KeePassLib.Serialization;

static class CredentialRoundtrip
{
    sealed class Failed : Exception { internal Failed(string code) : base(code) {} }
    static void Require(bool value, string code) { if (!value) throw new Failed(code); }
    static PwDatabase Load(string path, string password)
    {
        Require(File.ReadAllText(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(path)), ".keeplune-interop-fixture")) == "synthetic-only-v1\n", "marker");
        var key = new CompositeKey(); key.AddUserKey(new KcpPassword(password));
        var db = new PwDatabase(); db.New(new IOConnectionInfo(), key);
        using var stream = File.OpenRead(path);
        new KdbxFile(db).Load(stream, KdbxFormat.Default, null);
        return db;
    }
    static XElement Canonical(PwDatabase db) => (XElement)Assembly.Load("EngineProbe")
        .GetType("Program").GetMethod("Canonical", BindingFlags.Static | BindingFlags.NonPublic)
        .Invoke(null, new object[] { db });
    static void Binaries(PwEntry a, PwEntry b)
    {
        var left = a.Binaries.ToDictionary(x => x.Key, x => x.Value);
        var right = b.Binaries.ToDictionary(x => x.Key, x => x.Value);
        Require(left.Keys.Order().SequenceEqual(right.Keys.Order()), "binaries");
        foreach (var name in left.Keys) {
            Require(left[name].IsProtected == right[name].IsProtected, "binary_protection");
            var av = left[name].ReadData(); var bv = right[name].ReadData();
            try { Require(av.SequenceEqual(bv), "binary_bytes"); }
            finally { CryptographicOperations.ZeroMemory(av); CryptographicOperations.ZeroMemory(bv); }
        }
    }
    static void Compare(PwDatabase before, PwDatabase after, bool changed)
    {
        Require(before.DataCipherUuid.Equals(after.DataCipherUuid) && before.Compression == after.Compression, "codec");
        Require(changed ? after.MasterKeyChanged > before.MasterKeyChanged && after.MasterKeyChanged <= DateTime.UtcNow.AddMinutes(1)
                        : after.MasterKeyChanged == before.MasterKeyChanged, "key_change_time");
        var entries = after.RootGroup.GetEntries(true).ToDictionary(e => e.Uuid.ToHexString());
        Require(entries.Count == before.RootGroup.GetEntries(true).Count(), "entries");
        foreach (var old in before.RootGroup.GetEntries(true)) {
            Require(entries.TryGetValue(old.Uuid.ToHexString(), out var current), "entry_identity");
            Binaries(old, current);
            Require(old.History.UCount == current.History.UCount, "history");
            for (uint i=0; i<old.History.UCount; i++) Binaries(old.History.GetAt(i), current.History.GetAt(i));
        }
        var expected = Canonical(before); var actual = Canonical(after);
        // Credential rotation changes only this semantic metadata timestamp.
        expected.Element("Meta").Element("MasterKeyChanged").Value = actual.Element("Meta").Element("MasterKeyChanged").Value;
        Require(XNode.DeepEquals(expected, actual), "preservation");
    }
    static PwEntry Target(PwDatabase db) => db.RootGroup.GetEntries(true).Single(e => e.ParentGroup.Name == "Nested 合成");
    static void Refuses(PwDatabase before, string path, string password, string expected, Action<PwDatabase> mutate)
    {
        var candidate = Load(path, password); mutate(candidate);
        try { Compare(before, candidate, true); }
        catch (Failed e) when (e.Message == expected) { return; }
        throw new Failed("negative_probe");
    }
    internal static int Run(string beforePath, string afterPath)
    {
        try {
            var password = Console.ReadLine();
            Require(password != null && password.Length <= 4096, "input");
            var before = Load(beforePath, "fixture-only"); var after = Load(afterPath, password);
            Compare(before, after, true);
            Refuses(before, afterPath, password, "preservation", db => { var e=Target(db); var v=e.Strings.Get("Synthetic protected"); e.Strings.Set("Synthetic protected", new ProtectedString(!v.IsProtected,v.ReadString())); });
            Refuses(before, afterPath, password, "binary_bytes", db => { var e=Target(db).History.GetAt(0); var v=e.Binaries.Get("history-only.bin"); var b=v.ReadData(); try { b[0]^=1; e.Binaries.Set("history-only.bin",new ProtectedBinary(v.IsProtected,b)); } finally { CryptographicOperations.ZeroMemory(b); } });
            Refuses(before, afterPath, password, "binary_protection", db => { var e=Target(db); var v=e.Binaries.Get("shared.bin"); var b=v.ReadData(); try { e.Binaries.Set("shared.bin",new ProtectedBinary(!v.IsProtected,b)); } finally { CryptographicOperations.ZeroMemory(b); } });
            Refuses(before, afterPath, password, "history", db => Target(db).History.RemoveAt(0));
            Refuses(before, afterPath, password, "preservation", db => db.PublicCustomData.SetString("Synthetic negative header", "synthetic mutation"));
            string resaved = Path.Combine(Path.GetDirectoryName(Path.GetFullPath(afterPath)), "independent-credential-roundtrip-" + Guid.NewGuid().ToString("N") + ".kdbx");
            using (var output = new FileStream(resaved, FileMode.CreateNew, FileAccess.Write)) {
                var writer = new KdbxFile(after);
                typeof(KdbxFile).GetProperty("ForceVersion", BindingFlags.Instance | BindingFlags.NonPublic).SetValue(writer, (uint)0x00040001);
                writer.Save(output,null,KdbxFormat.Default,null);
            }
            Compare(Load(afterPath,password), Load(resaved,password),false);
            Console.WriteLine("PASS: credential GUI full canonical preservation, binary protection, 5 negative probes, independent resave");
            return 0;
        }
        catch (Failed e) { Console.Error.WriteLine("CREDENTIAL_INTEROP_"+e.Message); return 1; }
        catch (Exception) { Console.Error.WriteLine("CREDENTIAL_INTEROP_INVARIANT"); return 1; }
    }
}
