using System;
using System.IO;
using System.Xml.Linq;

// Fixed synthetic typed-draft-recovery acceptance only; Canonical is unchanged.
partial class Program
{
    static void TypedRecoveryPath(string work)
    {
        string root = Path.GetFullPath(work);
        string original = Path.GetFullPath(Path.Combine(Environment.CurrentDirectory, "target/ui-acceptance/typed-recovery54"));
        string readState = Path.GetFullPath(Path.Combine(Environment.CurrentDirectory, "target/ui-acceptance/typed-recovery-read61"));
        if ((root != original && root != readState) ||
            File.ReadAllText(Path.Combine(root, ".marker")) != "KEEPLUNE_SYNTHETIC_TYPED_RECOVERY_V1\n")
            throw new ManagementFailure(290);
        StructuralNoLinks(root);
    }
    static void CompareTypedRecovery(string work, bool resaved)
    {
        TypedRecoveryPath(work);
        var expected = Load(work, "input.kdbx", "gui-password");
        var actual = Load(work, (resaved ? "independent-" : "") + "saved.kdbx", "gui-password");
        if (expected.Name == "Recovered Synthetic" || actual.Name != "Recovered Synthetic" ||
            actual.NameChanged < expected.NameChanged || actual.NameChanged > DateTime.UtcNow.AddMinutes(1) ||
            actual.SettingsChanged < expected.SettingsChanged || actual.SettingsChanged != actual.NameChanged)
            throw new ManagementFailure(291);
        expected.Name = "Recovered Synthetic";
        expected.NameChanged = actual.NameChanged;
        expected.SettingsChanged = actual.SettingsChanged;
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual)))
        {
            Console.Error.WriteLine("Typed recovery comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(292);
        }
    }
    static void ResaveTypedRecovery(string work)
    {
        TypedRecoveryPath(work);
        SaveNew(Load(work, "saved.kdbx", "gui-password"), Path.Combine(work, "independent-saved.kdbx"));
    }
}
