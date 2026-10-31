using System;
using System.IO;
using System.Xml.Linq;

// Fixed synthetic verified-backup restoration; no Canonical exclusions added.
partial class Program
{
    static void TypedBackupRestorePath(string work)
    {
        string root=Path.GetFullPath(Path.Combine(Environment.CurrentDirectory,"target/ui-acceptance/typed-backup-restore56"));
        if(Path.GetFullPath(work)!=root || File.ReadAllText(Path.Combine(root,".marker"))!="KEEPLUNE_SYNTHETIC_TYPED_BACKUP_RESTORE_V1\n")
            throw new ManagementFailure(293);
        StructuralNoLinks(root);
    }
    static void CompareTypedBackupRestore(string work,bool resaved)
    {
        TypedBackupRestorePath(work);
        var expected=Load(work,"input.kdbx","gui-password");
        var actual=Load(work,(resaved?"independent-":"")+"saved.kdbx","gui-password");
        if(!XNode.DeepEquals(Canonical(expected),Canonical(actual)))
        {
            Console.Error.WriteLine("Typed backup restore comparison failed: "+Difference(Canonical(expected),Canonical(actual)));
            throw new ManagementFailure(294);
        }
    }
    static void ResaveTypedBackupRestore(string work)
    {
        TypedBackupRestorePath(work);
        SaveNew(Load(work,"saved.kdbx","gui-password"),Path.Combine(work,"independent-saved.kdbx"));
    }
}
