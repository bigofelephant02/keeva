// Internal synthetic interoperability only. Never a product API or normalizer.
using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Text.Json;
using System.Xml.Linq;
using KeePassLib;
using KeePassLib.Security;
using KeePassLib.Collections;

partial class Program
{
    const string StructuralMarker = "KEEPLUNE_SYNTHETIC_STRUCTURAL_UNDO_V1\n";
    static readonly string[] StructuralCases = {
        "entry_move", "entry_tags_add", "entry_tags_remove", "entry_trash", "entry_restore", "entry_copy",
        "group_create", "group_rename", "group_move", "group_trash", "group_restore", "batch_move", "batch_tags",
        "batch_trash", "batch_copy", "disabled_bin_restore", "disabled_bin_group_restore", "first_bin", "multi_step"
    };
    static string StructuralId(PwUuid id) {
        string h = id.ToHexString().ToLowerInvariant();
        return h.Substring(0,8)+"-"+h.Substring(8,4)+"-"+h.Substring(12,4)+"-"+h.Substring(16,4)+"-"+h.Substring(20);
    }
    static PwUuid StructuralUuid(string id) { return new PwUuid(Convert.FromHexString(id.Replace("-", ""))); }
    static void StructuralCheck(bool value, int code) { if (!value) throw new ManagementFailure(code); }
    static void StructuralStamp(PwGroup group) {
        group.CreationTime = Stamp; group.LastModificationTime = Stamp; group.LastAccessTime = Stamp;
        group.LocationChanged = Stamp; group.ExpiryTime = Stamp; group.Expires = false; group.UsageCount = 0;
    }
    static PwEntry StructuralClone(PwEntry source, string title) {
        var copy = source.CloneDeep(); copy.SetUuid(new PwUuid(true), true);
        copy.Strings.Set(PwDefs.TitleField, new ProtectedString(false, title)); return copy;
    }
    static void StructuralSeed(string work, string profile) {
        var db = NewDb(work, "password"); Configure(db, profile); Populate(db);
        db.HistoryMaxItems = -1; db.HistoryMaxSize = -1;
        var source = db.RootGroup.Groups.Single(g => g.Name == "Nested 合成");
        var bin = db.RootGroup.FindGroup(db.RecycleBinUuid, true);
        var primary = source.Entries.GetAt(0);
        primary.Tags.Add("shared"); primary.Tags.Add("primary-only"); primary.IconId = (PwIcon)23;
        var secondary = StructuralClone(primary, "SYNTHETIC_UNDO_SECONDARY");
        secondary.Tags.Remove("primary-only"); secondary.Tags.Add("secondary-only"); source.AddEntry(secondary, true);
        var sentinel = StructuralClone(primary, "SYNTHETIC_UNDO_UNSELECTED"); source.AddEntry(sentinel, true);
        source.Entries.Remove(sentinel); source.Entries.Insert(1, sentinel);
        var destination = new PwGroup(true, true, "SYNTHETIC_UNDO_DESTINATION", PwIcon.Folder); StructuralStamp(destination); db.RootGroup.AddGroup(destination, true);
        destination.AddEntry(StructuralClone(primary, "SYNTHETIC_UNDO_DESTINATION_SENTINEL"), true);
        var subject = new PwGroup(true, true, "SYNTHETIC_UNDO_SUBJECT", (PwIcon)0); StructuralStamp(subject); subject.CustomIconUuid = primary.CustomIconUuid; source.AddGroup(subject, true);
        var descendant = new PwGroup(true, true, "SYNTHETIC_UNDO_DESCENDANT", PwIcon.Folder); StructuralStamp(descendant); subject.AddGroup(descendant, true);
        descendant.AddEntry(StructuralClone(primary, "SYNTHETIC_UNDO_DESCENDANT_ENTRY"), true);
        var recycled = bin.Entries.GetAt(0); recycled.PreviousParentGroup = source.Uuid;
        var recycledGroup = new PwGroup(true, true, "SYNTHETIC_UNDO_RECYCLED_GROUP", PwIcon.Folder); StructuralStamp(recycledGroup); recycledGroup.PreviousParentGroup = source.Uuid; bin.AddGroup(recycledGroup, true);
        recycledGroup.AddEntry(StructuralClone(primary, "SYNTHETIC_UNDO_RECYCLED_CHILD"), true);
        var targets = new Dictionary<string,string> {
            {"entry_primary", StructuralId(primary.Uuid)}, {"entry_secondary", StructuralId(secondary.Uuid)},
            {"entry_recycled", StructuralId(recycled.Uuid)}, {"entry_sentinel", StructuralId(sentinel.Uuid)},
            {"group_source", StructuralId(source.Uuid)}, {"group_destination", StructuralId(destination.Uuid)},
            {"group_subject", StructuralId(subject.Uuid)}, {"group_recycled", StructuralId(recycledGroup.Uuid)}
        };
        SaveNew(db, Path.Combine(work, "input.kdbx"));
        var disabled = Load(work, "input.kdbx", "password"); disabled.RecycleBinEnabled = false; SaveNew(disabled, Path.Combine(work, "disabled-bin.kdbx"));
        var first = Load(work, "input.kdbx", "password"); first.RecycleBinEnabled = true; first.RecycleBinUuid = PwUuid.Zero; SaveNew(first, Path.Combine(work, "first-bin.kdbx"));
        using (var output = new FileStream(Path.Combine(work, "targets.json"), FileMode.CreateNew, FileAccess.Write))
            JsonSerializer.Serialize(output, targets);
    }
    sealed class StructuralPlan {
        public readonly Dictionary<string,string> Targets;
        public readonly List<PwUuid> CreatedEntries, CreatedGroups;
        public readonly Dictionary<string,(PwUuid Parent, uint Slot)> Entries = new Dictionary<string,(PwUuid,uint)>();
        public readonly Dictionary<string,(PwUuid Parent, uint Slot)> Groups = new Dictionary<string,(PwUuid,uint)>();
        public readonly Dictionary<string,List<string>> Tags = new Dictionary<string,List<string>>();
        public readonly string GroupName; public readonly List<string> GroupTags;
        public readonly PwUuid EntryRestoreParent, GroupRestoreParent;
        public StructuralPlan(string work, string caseWork, PwDatabase before) {
            Targets = JsonSerializer.Deserialize<Dictionary<string,string>>(File.ReadAllText(Path.Combine(work,"targets.json")));
            using (var mapping = JsonDocument.Parse(File.ReadAllText(Path.Combine(caseWork,"mapping.json")))) {
                CreatedEntries = mapping.RootElement.GetProperty("created_entry_ids").EnumerateArray().Select(e => StructuralUuid(e.GetString())).ToList();
                CreatedGroups = mapping.RootElement.GetProperty("created_group_ids").EnumerateArray().Select(e => StructuralUuid(e.GetString())).ToList();
            }
            var all = new HashSet<string>(before.RootGroup.GetEntries(true).Select(e => StructuralId(e.Uuid)));
            foreach (var group in before.RootGroup.GetGroups(true)) all.Add(StructuralId(group.Uuid)); all.Add(StructuralId(before.RootGroup.Uuid));
            foreach (var deleted in before.DeletedObjects) all.Add(StructuralId(deleted.Uuid));
            var fresh = new HashSet<string>();
            foreach (var id in CreatedEntries.Concat(CreatedGroups)) StructuralCheck(!all.Contains(StructuralId(id)) && fresh.Add(StructuralId(id)), 201);
            foreach (string key in new[]{"entry_primary","entry_secondary","entry_recycled"}) {
                var e = before.RootGroup.FindEntry(Id(key),true); StructuralCheck(e != null,202);
                Entries[key] = (e.ParentGroup.Uuid, checked((uint)e.ParentGroup.Entries.IndexOf(e))); Tags[key] = e.Tags.ToList();
            }
            foreach (string key in new[]{"group_subject","group_recycled"}) {
                var g = before.RootGroup.FindGroup(Id(key),true); StructuralCheck(g != null,203);
                Groups[key] = (g.ParentGroup.Uuid, LogicalGroupSlot(before,g));
            }
            var subject = before.RootGroup.FindGroup(Id("group_subject"),true); GroupName=subject.Name; GroupTags=subject.Tags.ToList();
            var er = before.RootGroup.FindEntry(Id("entry_recycled"),true); var gr = before.RootGroup.FindGroup(Id("group_recycled"),true);
            EntryRestoreParent = (before.RootGroup.FindGroup(er.PreviousParentGroup,true) ?? before.RootGroup).Uuid;
            GroupRestoreParent = (before.RootGroup.FindGroup(gr.PreviousParentGroup,true) ?? before.RootGroup).Uuid;
        }
        public PwUuid Id(string key) { return StructuralUuid(Targets[key]); }
    }
    static uint LogicalGroupSlot(PwDatabase db, PwGroup group) {
        uint index=0; foreach (var sibling in group.ParentGroup.Groups) { if (sibling.Uuid.Equals(db.RecycleBinUuid)) continue; if (sibling.Uuid.Equals(group.Uuid)) return index; ++index; }
        throw new ManagementFailure(204);
    }
    static uint PhysicalGroupSlot(PwDatabase db, PwGroup parent, uint slot) {
        uint logical=0, physical=0; foreach (var sibling in parent.Groups) { if (!sibling.Uuid.Equals(db.RecycleBinUuid)) { if (logical==slot) return physical; ++logical; } ++physical; }
        StructuralCheck(logical==slot,205); return physical;
    }
    static DateTime StructuralClock(DateTime before, DateTime observed) {
        StructuralCheck(observed>=before && observed<=DateTime.UtcNow.AddMinutes(1),206); return observed;
    }
    static void StructuralMoveEntries(PwDatabase expected, PwDatabase actual, IEnumerable<(PwUuid Id,PwUuid Parent,uint Slot)> placements) {
        var moves=placements.Select(p => (Entry:expected.RootGroup.FindEntry(p.Id,true),Parent:expected.RootGroup.FindGroup(p.Parent,true),Slot:p.Slot)).ToList();
        StructuralCheck(moves.All(m=>m.Entry!=null && m.Parent!=null),207);
        foreach (var move in moves) { move.Entry.PreviousParentGroup=move.Entry.ParentGroup.Uuid; move.Entry.ParentGroup.Entries.Remove(move.Entry); }
        foreach (var move in moves.OrderBy(m=>StructuralId(m.Parent.Uuid)).ThenBy(m=>m.Slot)) {
            StructuralCheck(move.Slot<=move.Parent.Entries.UCount,208); move.Parent.AddEntry(move.Entry,true); move.Parent.Entries.Remove(move.Entry); move.Parent.Entries.Insert(move.Slot,move.Entry);
            var observed=actual.RootGroup.FindEntry(move.Entry.Uuid,true); StructuralCheck(observed!=null,209);
            move.Entry.LocationChanged=StructuralClock(move.Entry.LocationChanged,observed.LocationChanged);
        }
    }
    static void StructuralMoveGroup(PwDatabase expected,PwDatabase actual,PwUuid id,PwUuid parent,uint slot) {
        var group=expected.RootGroup.FindGroup(id,true); var target=expected.RootGroup.FindGroup(parent,true); StructuralCheck(group!=null&&target!=null,210);
        group.PreviousParentGroup=group.ParentGroup.Uuid; group.ParentGroup.Groups.Remove(group); target.AddGroup(group,true); target.Groups.Remove(group);
        target.Groups.Insert(PhysicalGroupSlot(expected,target,slot),group);
        var observed=actual.RootGroup.FindGroup(id,true); StructuralCheck(observed!=null,211); group.LocationChanged=StructuralClock(group.LocationChanged,observed.LocationChanged);
    }
    static void StructuralTags(PwDatabase expected,PwDatabase actual,PwUuid id,List<string> tags) {
        var entry=expected.RootGroup.FindEntry(id,true); var observed=actual.RootGroup.FindEntry(id,true); StructuralCheck(entry!=null&&observed!=null,212);
        if (!entry.Tags.SequenceEqual(tags)) { entry.CreateBackup(); entry.Tags=tags.ToList(); entry.LastModificationTime=StructuralClock(entry.LastModificationTime,observed.LastModificationTime); }
    }
    static void StructuralFreshTimes(PwEntry expected,PwEntry actual) {
        DateTime clock=StructuralClock(Stamp,actual.CreationTime);
        StructuralCheck(actual.LastModificationTime==clock&&actual.LastAccessTime==clock&&actual.LocationChanged==clock&&actual.UsageCount==0,213);
        expected.CreationTime=clock;expected.LastModificationTime=clock;expected.LastAccessTime=clock;expected.LocationChanged=clock;expected.UsageCount=0;
    }
    static void StructuralFreshTimes(PwGroup expected,PwGroup actual) {
        DateTime clock=StructuralClock(Stamp,actual.CreationTime);
        StructuralCheck(actual.LastModificationTime==clock&&actual.LastAccessTime==clock&&actual.LocationChanged==clock&&actual.ExpiryTime==clock&&!actual.Expires&&actual.UsageCount==0,214);
        expected.CreationTime=clock;expected.LastModificationTime=clock;expected.LastAccessTime=clock;expected.LocationChanged=clock;expected.ExpiryTime=clock;expected.Expires=false;expected.UsageCount=0;
    }
    static void StructuralTombstone(PwDatabase expected,PwDatabase actual,PwUuid id) {
        StructuralCheck(!expected.DeletedObjects.Any(o=>o.Uuid.Equals(id)),215);
        var observed=actual.DeletedObjects.SingleOrDefault(o=>o.Uuid.Equals(id));StructuralCheck(observed!=null,216);
        expected.DeletedObjects.Add(new PwDeletedObject(id,StructuralClock(Stamp,observed.DeletionTime)));
    }
    static void StructuralConsumeOwnTombstone(PwDatabase expected,PwUuid id) {
        var owned=expected.DeletedObjects.Where(o=>o.Uuid.Equals(id)).ToList();StructuralCheck(owned.Count==1,217);expected.DeletedObjects.Remove(owned[0]);
    }
    static void StructuralCopy(PwDatabase expected,PwDatabase actual,StructuralPlan plan,bool batch,bool redo) {
        string[] sources=batch?new[]{"entry_primary","entry_secondary"}:new[]{"entry_primary"};StructuralCheck(plan.CreatedEntries.Count==sources.Length,218);
        for(int i=0;i<sources.Length;++i) {
            var source=expected.RootGroup.FindEntry(plan.Id(sources[i]),true);var id=plan.CreatedEntries[i];StructuralCheck(expected.RootGroup.FindEntry(id,true)==null,219);
            if(redo)StructuralConsumeOwnTombstone(expected,id);
            var copy=source.CloneDeep();copy.SetUuid(id,true);copy.History=new PwObjectList<PwEntry>();copy.PreviousParentGroup=PwUuid.Zero;
            var observed=actual.RootGroup.FindEntry(id,true);StructuralCheck(observed!=null&&observed.History.UCount==0,220);StructuralFreshTimes(copy,observed);source.ParentGroup.AddEntry(copy,true);
        }
    }
    static void StructuralRemoveCopies(PwDatabase expected,PwDatabase actual,StructuralPlan plan) {
        foreach(var id in plan.CreatedEntries) { var entry=expected.RootGroup.FindEntry(id,true);StructuralCheck(entry!=null,221);entry.ParentGroup.Entries.Remove(entry);StructuralTombstone(expected,actual,id); }
    }
    static PwGroup StructuralCreateGroup(PwDatabase expected,PwDatabase actual,PwUuid id,PwGroup parent,string name) {
        StructuralCheck(expected.RootGroup.FindGroup(id,true)==null,222);
        var group=new PwGroup(true,true,name,PwIcon.Folder);group.Uuid=id;group.IsExpanded=true;group.PreviousParentGroup=PwUuid.Zero;
        var observed=actual.RootGroup.FindGroup(id,true);StructuralCheck(observed!=null,223);StructuralFreshTimes(group,observed);parent.AddGroup(group,true);return group;
    }
    static void StructuralApply(PwDatabase expected,PwDatabase actual,StructuralPlan plan,string action,bool undo,bool redo) {
        bool batch=action.StartsWith("batch_",StringComparison.Ordinal);
        string[] keys=batch?new[]{"entry_primary","entry_secondary"}:new[]{"entry_primary"};
        if(action=="entry_move"||action=="batch_move"||action=="entry_trash"||action=="batch_trash"||action=="entry_restore"||action=="disabled_bin_restore"||action=="first_bin") {
            if(action.EndsWith("restore",StringComparison.Ordinal))keys=new[]{"entry_recycled"};
            PwUuid target=plan.Id("group_destination");
            if(action.Contains("trash")||action=="first_bin") {
                if(action=="first_bin"&&expected.RecycleBinUuid.Equals(PwUuid.Zero)) {
                    StructuralCheck(plan.CreatedGroups.Count==1,224);target=plan.CreatedGroups[0];
                    StructuralCreateGroup(expected,actual,target,expected.RootGroup,"回收站");expected.RecycleBinUuid=target;expected.RecycleBinEnabled=true;
                    expected.RecycleBinChanged=StructuralClock(expected.RecycleBinChanged,actual.RecycleBinChanged);
                } else target=expected.RecycleBinUuid;
            }
            if(action.EndsWith("restore",StringComparison.Ordinal))target=plan.EntryRestoreParent;
            var moves=new List<(PwUuid,PwUuid,uint)>();uint next=0;
            if(!undo)next=expected.RootGroup.FindGroup(target,true).Entries.UCount;
            foreach(string key in keys) { var p=plan.Entries[key];moves.Add((plan.Id(key),undo?p.Parent:target,undo?p.Slot:next++)); }
            StructuralMoveEntries(expected,actual,moves);return;
        }
        if(action=="entry_tags_add"||action=="batch_tags"||action=="entry_tags_remove") {
            foreach(string key in keys) {
                var entry=expected.RootGroup.FindEntry(plan.Id(key),true);List<string> tags;
                if(undo)tags=plan.Tags[key].ToList();
                else if(action=="entry_tags_remove")tags=entry.Tags.Where(t=>t!="shared"&&t!="absent").ToList();
                else {tags=entry.Tags.ToList();foreach(string t in new[]{"shared","undo-added"})if(!tags.Contains(t))tags.Add(t);}
                StructuralTags(expected,actual,entry.Uuid,tags);
            }return;
        }
        if(action=="entry_copy"||action=="batch_copy") {if(undo)StructuralRemoveCopies(expected,actual,plan);else StructuralCopy(expected,actual,plan,batch,redo);return;}
        if(action=="group_create") {
            StructuralCheck(plan.CreatedGroups.Count==1,225);var id=plan.CreatedGroups[0];
            if(undo) {var group=expected.RootGroup.FindGroup(id,true);StructuralCheck(group!=null&&group.Entries.UCount==0&&group.Groups.UCount==0,226);group.ParentGroup.Groups.Remove(group);StructuralTombstone(expected,actual,id);}
            else {if(redo)StructuralConsumeOwnTombstone(expected,id);StructuralCreateGroup(expected,actual,id,expected.RootGroup.FindGroup(plan.Id("group_source"),true),"SYNTHETIC_UNDO_CREATED_GROUP");}return;
        }
        if(action=="group_rename") {
            var group=expected.RootGroup.FindGroup(plan.Id("group_subject"),true);var observed=actual.RootGroup.FindGroup(group.Uuid,true);
            group.Name=undo?plan.GroupName:"SYNTHETIC_UNDO_RENAMED_GROUP";group.Tags=undo?plan.GroupTags.ToList():new List<string>{"undo-group"};
            group.LastModificationTime=StructuralClock(group.LastModificationTime,observed.LastModificationTime);return;
        }
        if(action=="group_move"||action=="group_trash"||action=="group_restore"||action=="disabled_bin_group_restore") {
            string key=action.EndsWith("restore",StringComparison.Ordinal)?"group_recycled":"group_subject";var old=plan.Groups[key];
            PwUuid target=action=="group_move"?plan.Id("group_destination"):action=="group_trash"?expected.RecycleBinUuid:plan.GroupRestoreParent;
            var parent=expected.RootGroup.FindGroup(undo?old.Parent:target,true);uint slot=undo?old.Slot:(uint)parent.Groups.Count(g=>!g.Uuid.Equals(expected.RecycleBinUuid));
            StructuralMoveGroup(expected,actual,plan.Id(key),parent.Uuid,slot);return;
        }
        throw new ManagementFailure(227);
    }
    static void StructuralCompare(string work,string name,string phase,bool resaved) {
        StructuralCheck(StructuralCases.Contains(name),228);string directory=Path.Combine(work,name);
        var expected=Load(directory,"before.kdbx","password");var plan=new StructuralPlan(work,directory,expected);
        string[] phases=name=="multi_step"?new[]{"forward-1","forward-2","forward-3","undo-1","undo-2","undo-3","redo-1","redo-2","redo-3"}:new[]{"forward","undo","redo"};
        StructuralCheck(phases.Contains(phase),229);
        for(int i=0;i<phases.Length;++i) {
            string current=phases[i];bool final=current==phase;
            var actual=Load(directory,(final&&resaved?"independent-":"")+current+".kdbx","password");
            string action=name;bool undo=current.StartsWith("undo",StringComparison.Ordinal),redo=current.StartsWith("redo",StringComparison.Ordinal);
            if(name=="multi_step")action=new[]{"entry_move","entry_tags_add","entry_copy","entry_copy","entry_tags_add","entry_move","entry_move","entry_tags_add","entry_copy"}[i];
            StructuralApply(expected,actual,plan,action,undo,redo);
            if(!XNode.DeepEquals(Canonical(expected),Canonical(actual))) {Console.Error.WriteLine("Structural inverse comparison failed: "+name+"/"+current+" "+Difference(Canonical(expected),Canonical(actual)));throw new ManagementFailure(230);}
            if(final)return;
        }
    }
    static void StructuralNoLinks(string work) {
        // Check ancestors as well: a literal fixed path below a linked target
        // directory is not a second accepted workspace.
        for(string path=work;!String.IsNullOrEmpty(path);path=Path.GetDirectoryName(path)) {
            FileSystemInfo info=Directory.Exists(path)?(FileSystemInfo)new DirectoryInfo(path):new FileInfo(path);
            StructuralCheck(info.LinkTarget==null&&(!info.Exists||(info.Attributes&FileAttributes.ReparsePoint)==0),235);
        }
        var pending=new Stack<string>();pending.Push(work);
        while(pending.Count>0)foreach(string path in Directory.EnumerateFileSystemEntries(pending.Pop())) {
            FileSystemInfo info=Directory.Exists(path)?(FileSystemInfo)new DirectoryInfo(path):new FileInfo(path);
            StructuralCheck(info.LinkTarget==null&&(!info.Exists||(info.Attributes&FileAttributes.ReparsePoint)==0),235);
            if(info is DirectoryInfo)pending.Push(path);
        }
    }
    static int StructuralMain(string[] args) {
        StructuralCheck(args.Length>=4&&args[3]=="password",231);
        string work=Path.GetFullPath(args[1]);string allowed=Path.GetFullPath(Path.Combine(Environment.CurrentDirectory,"target/structural-undo-interop"));
        string gui=Path.GetFullPath(Path.Combine(Environment.CurrentDirectory,"target/ui-acceptance/structural-undo"));
        string shortcuts=Path.GetFullPath(Path.Combine(Environment.CurrentDirectory,"target/ui-acceptance/entry-shortcuts"));
        string retry=Path.GetFullPath(Path.Combine(Environment.CurrentDirectory,"target/ui-acceptance/mutation-save-retry"));
        StructuralCheck((work==allowed||work==gui||work==shortcuts||work==retry)&&Directory.Exists(work),232);
        if(work==retry) {
            StructuralCheck(args[2]=="aes-aes",239);
            if(args[0]!="structural-seed") StructuralCheck(args.Length>=6&&args[4]=="group_rename"&&args[5]=="forward",239);
        }
        if(work==shortcuts) {
            StructuralCheck(args[2]=="aes-aes",239);
            if(args[0]!="structural-seed") StructuralCheck(args.Length>=6&&args[4]=="entry_trash"&&new[]{"forward","undo"}.Contains(args[5]),239);
        }
        StructuralNoLinks(work);
        if(work==gui)StructuralCheck(args[0]!="structural-seed"&&args.Length>=6&&new[]{"entry_move","entry_tags_add","group_rename"}.Contains(args[4]),236);
        if(args[0]=="structural-compare"||args[0]=="structural-resave") {
            StructuralCheck(args.Length==6||(args[0]=="structural-compare"&&args.Length==7&&args[6]=="resaved"),237);
            StructuralCheck(new[]{"forward","undo","redo","forward-1","forward-2","forward-3","undo-1","undo-2","undo-3","redo-1","redo-2","redo-3"}.Contains(args[5]),238);
        }
        StructuralCheck(File.ReadAllText(Path.Combine(work,".marker"))==(work==retry?"KEEPLUNE_SYNTHETIC_MUTATION_SAVE_RETRY_GUI_V1\n":work==shortcuts?"KEEPLUNE_SYNTHETIC_ENTRY_SHORTCUTS_GUI_V1\n":StructuralMarker),233);
        switch(args[0]) {
            case "structural-seed":StructuralSeed(work,args[2]);break;
            case "structural-compare":StructuralCompare(work,args[4],args[5],args.Length>6&&args[6]=="resaved");break;
            case "structural-resave":StructuralCheck(StructuralCases.Contains(args[4]),234);SaveNew(Load(Path.Combine(work,args[4]),args[5]+".kdbx","password"),Path.Combine(work,args[4],"independent-"+args[5]+".kdbx"));break;
            default:throw new ArgumentException();
        }
        Console.WriteLine("PASS: independent synthetic structural operation");return 0;
    }
}
