using System;
using System.IO;
using System.Linq;
using System.Xml.Linq;
using KeePassLib;

// Internal synthetic fixed-path evidence only; Canonical remains unchanged.
partial class Program
{
    const string SettingsFaultMarker = "KEEPLUNE_SYNTHETIC_VAULT_SETTINGS_FAULTS_V1\n";
    static string SettingsFaultCase(string work, string mode)
    {
        string root = Path.GetFullPath(Path.Combine(Environment.CurrentDirectory, "target/ui-acceptance/vault-settings-faults"));
        string branch = mode == "limits" ? "prebackup" : mode == "name-only" ? "retry" : mode == "copy-limits" ? "ux-copy" : mode;
        if (!new[] {"cancel", "prebackup", "retry", "conflict", "ux-copy"}.Contains(branch) ||
            Path.GetFullPath(work) != Path.Combine(root, branch) ||
            File.ReadAllText(Path.Combine(root, ".marker")) != SettingsFaultMarker)
            throw new ManagementFailure(280);
        if (branch == "ux-copy" && (mode != "copy-limits" ||
            File.ReadAllText(Path.Combine(work, ".copy-marker")) != "KEEPLUNE_SYNTHETIC_VAULT_SETTINGS_COPY_GUI_V1\n"))
            throw new ManagementFailure(285);
        StructuralNoLinks(root);
        return branch;
    }
    static void PrepareSettingsExternal(string work)
    {
        SettingsFaultCase(work, "conflict");
        SaveNew(Load(work, "input.kdbx", "gui-password"), Path.Combine(work, "external.kdbx"));
        if (!XNode.DeepEquals(Canonical(Load(work, "input.kdbx", "gui-password")),
                              Canonical(Load(work, "external.kdbx", "gui-password"))))
            throw new ManagementFailure(281);
    }
    static void CompareVaultSettingsFaults(string work, string mode, bool resaved)
    {
        string branch = SettingsFaultCase(work, mode);
        var expected = Load(work, branch == "conflict" ? "external.kdbx" : "input.kdbx", "gui-password");
        string file = branch == "cancel" ? "working.kdbx" : branch == "conflict" ? "conflict-kept.kdbx" : "saved.kdbx";
        var actual = Load(work, (resaved ? "independent-" : "") + file, "gui-password");
        if (mode == "limits" || mode == "copy-limits" || mode == "name-only")
        {
            string target = mode != "name-only" ? "Synthetic Settings Limits" : "Synthetic Settings Retry";
            if (expected.Name == target || actual.Name != target ||
                actual.NameChanged < expected.NameChanged || actual.NameChanged > DateTime.UtcNow.AddMinutes(1) ||
                actual.SettingsChanged < expected.SettingsChanged || actual.SettingsChanged != actual.NameChanged)
                throw new ManagementFailure(282);
            expected.Name = target;
            expected.NameChanged = actual.NameChanged;
            expected.SettingsChanged = actual.SettingsChanged;
            if (mode == "limits" || mode == "copy-limits")
            {
                if (expected.HistoryMaxItems == 4 || expected.HistoryMaxSize == 1048576 ||
                    actual.HistoryMaxItems != 4 || actual.HistoryMaxSize != 1048576)
                    throw new ManagementFailure(283);
                expected.HistoryMaxItems = 4;
                expected.HistoryMaxSize = 1048576;
            }
        }
        // No historical rows, fields, protections, binaries, icons, extensions,
        // UUIDs, times or other metadata are removed from the comparison.
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual)))
        {
            Console.Error.WriteLine("Vault settings comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(284);
        }
    }
    static void CompareVaultSettingsCopyInitial(string work)
    {
        SettingsFaultCase(work, "copy-limits");
        var expected = Load(work, "input.kdbx", "gui-password");
        var actual = Load(work, "copy-initial.kdbx", "gui-password");
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual)))
        {
            Console.Error.WriteLine("Initial settings copy comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(286);
        }
    }
    static void ResaveVaultSettingsFaults(string work, string mode)
    {
        string branch = SettingsFaultCase(work, mode);
        string file = branch == "cancel" ? "working.kdbx" : branch == "conflict" ? "conflict-kept.kdbx" : "saved.kdbx";
        SaveNew(Load(work, file, "gui-password"), Path.Combine(work, "independent-" + file));
    }
}
