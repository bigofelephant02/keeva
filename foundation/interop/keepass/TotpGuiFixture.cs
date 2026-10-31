// Internal public RFC6238 vector only. Never included in the product.
using System;
using System.IO;
using System.Linq;
using System.Text.Json;
using KeePassLib;
using KeePassLib.Security;

partial class Program
{
    static void PopulateTotpGui(PwDatabase db, string work) {
        if (File.ReadAllText(Path.Combine(work, ".marker")) != "KEEPLUNE_SYNTHETIC_TYPED_TOTP_GUI_V1\n")
            throw new ArgumentException();
        var entry = db.RootGroup.Groups.Single(g => g.Name == "Nested 合成").Entries.GetAt(0);
        entry.Strings.Set("Title", new ProtectedString(false, "synthetic TOTP entry"));
        // RFC6238 SHA1's published 20-byte test key, not a user's credential.
        entry.Strings.Set("otp", new ProtectedString(true,
            "otpauth://totp/Synthetic?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&algorithm=SHA1&digits=8&period=30"));
        using (var file = new FileStream(Path.Combine(work, "targets.json"), FileMode.CreateNew))
            JsonSerializer.Serialize(file, new { entry_id = StructuralId(entry.Uuid), digits = 8, period = 30, algorithm = "SHA1" });
    }
}
