using System;
using System.IO;
using System.Xml.Linq;

partial class Program
{
    static string TypedManualBackupFile(string work, string phase, bool resaved)
    {
        string root = Path.GetFullPath(Path.Combine(Environment.CurrentDirectory, "target/ui-acceptance/typed-manual-backup62"));
        if (Path.GetFullPath(work) != root || (phase != "success" && phase != "retry") ||
            File.ReadAllText(Path.Combine(root, ".marker")) != "KEEPLUNE_SYNTHETIC_TYPED_MANUAL_BACKUP_V1\n")
            throw new ManagementFailure(298);
        StructuralNoLinks(root);
        return resaved ? "independent-" + phase + ".kdbx" : "output/backup-" + phase + ".kdbx";
    }
    static void CompareTypedManualBackup(string work, string phase, bool resaved)
    {
        string file = TypedManualBackupFile(work, phase, resaved);
        var expected = Load(work, "input.kdbx", "gui-password");
        var actual = Load(work, file, "gui-password");
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual)))
        {
            Console.Error.WriteLine("Typed manual backup comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(299);
        }
    }
    static void ResaveTypedManualBackup(string work, string phase)
    {
        string file = TypedManualBackupFile(work, phase, false);
        SaveNew(Load(work, file, "gui-password"), Path.Combine(work, "independent-" + phase + ".kdbx"));
    }
}
