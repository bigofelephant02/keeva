using System;
using System.IO;
using System.Security.Cryptography;
using System.Xml.Linq;

// Fixed synthetic recovered-draft copies only. Canonical is unchanged.
partial class Program
{
    static string TypedRecoveryCopyFile(string work, string phase, bool resaved)
    {
        string root = Path.GetFullPath(work);
        bool allowed = false;
        foreach (string candidate in new[] { "65", "66", "67" })
            allowed |= root == Path.GetFullPath(Path.Combine(Environment.CurrentDirectory, "target/ui-acceptance/typed-recovery-copy" + candidate));
        if (!allowed || (phase != "source" && phase != "detached" && phase != "backup") ||
            File.ReadAllText(Path.Combine(root, ".marker")) != "KEEPLUNE_SYNTHETIC_TYPED_RECOVERY_COPY_V1\n")
            throw new ManagementFailure(330);
        StructuralNoLinks(root);
        if (File.ReadAllText(Path.Combine(root, ".keeplune-interop-fixture")) != "synthetic-only-v1\n" ||
            Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(Path.Combine(root, "input.kdbx")))).ToLowerInvariant() !=
                "bf4fdf728f382ce9a5690231034f609221c45b29d67522205e30fcf7c5a6f06c")
            throw new ManagementFailure(330);
        return resaved ? "independent-" + phase + ".kdbx" :
            (phase == "backup" ? "output/single-dialog-backup.kdbx" : "output/" + phase + "-copy.kdbx");
    }
    static void CompareTypedRecoveryCopy(string work, string phase, bool resaved)
    {
        string file = TypedRecoveryCopyFile(work, phase, resaved);
        var expected = Load(work, phase == "backup" ? "output/backup-source-witness.kdbx" : "input.kdbx", "gui-password");
        var actual = Load(work, file, "gui-password");
        if (phase != "backup")
        {
        if (expected.Name == "Recovered Synthetic" || actual.Name != "Recovered Synthetic" ||
            actual.NameChanged < expected.NameChanged || actual.NameChanged > DateTime.UtcNow.AddMinutes(1) ||
            actual.SettingsChanged < expected.SettingsChanged || actual.SettingsChanged != actual.NameChanged)
            throw new ManagementFailure(331);
        expected.Name = "Recovered Synthetic";
        expected.NameChanged = actual.NameChanged;
        expected.SettingsChanged = actual.SettingsChanged;
        }
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual)))
        {
            Console.Error.WriteLine("Typed recovery copy comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(332);
        }
    }
    static void ResaveTypedRecoveryCopy(string work, string phase)
    {
        string file = TypedRecoveryCopyFile(work, phase, false);
        SaveNew(Load(work, file, "gui-password"), Path.Combine(work, "independent-" + phase + ".kdbx"));
    }
}
