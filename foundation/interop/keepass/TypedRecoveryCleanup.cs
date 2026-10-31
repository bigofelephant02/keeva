using System;
using System.IO;
using System.Xml.Linq;

// Exact before/after cleanup preservation, fixed internal synthetic workspace.
partial class Program
{
    static void TypedRecoveryCleanupPath(string work)
    {
        string root=Path.GetFullPath(Path.Combine(Environment.CurrentDirectory,"target/ui-acceptance/typed-cleanup57"));
        if(Path.GetFullPath(work)!=root || File.ReadAllText(Path.Combine(root,".marker"))!="KEEPLUNE_SYNTHETIC_TYPED_CLEANUP_V1\n")
            throw new ManagementFailure(295);
        StructuralNoLinks(root);
    }
    static void CompareTypedRecoveryCleanup(string work,bool resaved)
    {
        TypedRecoveryCleanupPath(work);
        var expected=Load(work,"before-cleanup.kdbx","gui-password");
        var actual=Load(work,(resaved?"independent-":"")+"saved.kdbx","gui-password");
        if(!XNode.DeepEquals(Canonical(expected),Canonical(actual)))
            throw new ManagementFailure(296);
    }
    static void ResaveTypedRecoveryCleanup(string work)
    {
        TypedRecoveryCleanupPath(work);
        SaveNew(Load(work,"saved.kdbx","gui-password"),Path.Combine(work,"independent-saved.kdbx"));
    }
}
