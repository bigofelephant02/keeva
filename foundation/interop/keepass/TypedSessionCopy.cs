using System;
using System.IO;
using System.Security.Cryptography;
using System.Xml.Linq;

partial class Program
{
    static string TypedSessionCopyFile(string work, string phase, bool resaved)
    {
        string root = Path.GetFullPath(Path.Combine(Environment.CurrentDirectory, "target/ui-acceptance/typed-session-copy64"));
        if (Path.GetFullPath(work) != root || (phase != "success" && phase != "retry") ||
            File.ReadAllText(Path.Combine(root, ".marker")) != "KEEPLUNE_SYNTHETIC_TYPED_SESSION_COPY_V1\n")
            throw new ManagementFailure(320);
        StructuralNoLinks(root);
        if (File.ReadAllText(Path.Combine(root, ".keeplune-interop-fixture")) != "synthetic-only-v1\n" ||
            Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(Path.Combine(root, "input.kdbx")))).ToLowerInvariant() !=
                "bf4fdf728f382ce9a5690231034f609221c45b29d67522205e30fcf7c5a6f06c")
            throw new ManagementFailure(320);
        return resaved ? "independent-" + phase + ".kdbx" : "output/copy-" + phase + ".kdbx";
    }
    static void CompareTypedSessionCopy(string work, string phase, bool resaved)
    {
        string file = TypedSessionCopyFile(work, phase, resaved);
        var expected = Load(work, "input.kdbx", "gui-password");
        var actual = Load(work, file, "gui-password");
        if (!XNode.DeepEquals(Canonical(expected), Canonical(actual)))
        {
            Console.Error.WriteLine("Typed session copy comparison failed: " + Difference(Canonical(expected), Canonical(actual)));
            throw new ManagementFailure(321);
        }
    }
    static void ResaveTypedSessionCopy(string work, string phase)
    {
        string file = TypedSessionCopyFile(work, phase, false);
        SaveNew(Load(work, file, "gui-password"), Path.Combine(work, "independent-" + phase + ".kdbx"));
    }
}
