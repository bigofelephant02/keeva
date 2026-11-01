using System;
using System.IO;
using System.Xml.Linq;

// Fixed synthetic typed-editing-authorization acceptance only; Canonical is unchanged.
partial class Program
{
    static void TypedEditingAuthorizationPath(string work)
    {
        string root = Path.GetFullPath(Path.Combine(Environment.CurrentDirectory, "target/ui-acceptance/typed-editing-authorization60"));
        if (Path.GetFullPath(work) != root ||
            File.ReadAllText(Path.Combine(root, ".marker")) != "KEEPLUNE_SYNTHETIC_TYPED_EDITING_AUTHORIZATION_V1\n")
            throw new ManagementFailure(295);
        StructuralNoLinks(root);
    }
    static void CompareTypedEditingAuthorization(string work, bool resaved)
    {
        CompareEditingAuthorizationFile(work, (resaved ? "independent-" : "") + "saved.kdbx", "Reauthorized Synthetic");
    }
    static void CompareEditingAuthorizationFile(string work, string file, string target)
    {
        TypedEditingAuthorizationPath(work);
        var expected = Load(work, "input.kdbx", "gui-password");
        var actual = Load(work, file, "gui-password");
        if (expected.Name == target || actual.Name != target ||
            actual.NameChanged < expected.NameChanged || actual.NameChanged > DateTime.UtcNow.AddMinutes(1) ||
            actual.SettingsChanged < expected.SettingsChanged || actual.SettingsChanged != actual.NameChanged)
            throw new ManagementFailure(296);
        expected.Name = target;
        expected.NameChanged = actual.NameChanged;
        expected.SettingsChanged = actual.SettingsChanged;
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual)))
        {
            Console.Error.WriteLine("Typed editing authorization comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(297);
        }
    }
    static void ResaveTypedEditingAuthorization(string work)
    {
        TypedEditingAuthorizationPath(work);
        SaveNew(Load(work, "saved.kdbx", "gui-password"), Path.Combine(work, "independent-saved.kdbx"));
    }
}
