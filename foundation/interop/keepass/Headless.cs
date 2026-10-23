namespace KeePassLib.Utility {
 public static class MonoWorkarounds { public static bool IsRequired() => false; public static bool IsRequired(uint id) => false; }
 public static class MessageService {
 public static string NewLine => "\n"; public static string NewParagraph => "\n\n";
 public static void ShowWarning(params object[] args) { throw new System.NotSupportedException("Headless UI invocation"); }
 public static void ShowInfo(params object[] args) { throw new System.NotSupportedException("Headless UI invocation"); }
 }
}
namespace System.Windows.Forms {
 public enum CheckState { Unchecked, Checked, Indeterminate }
 public class Form { public System.IntPtr Handle => throw new System.NotSupportedException(); public bool Enabled { get => throw new System.NotSupportedException(); set => throw new System.NotSupportedException(); } }
 public static class Application { public static Form[] OpenForms => throw new System.NotSupportedException(); public static void DoEvents() => throw new System.NotSupportedException(); }
 public static class Cursor { public static System.Drawing.Point Position => throw new System.NotSupportedException(); }
}

namespace System.Security.Cryptography {
 public enum MemoryProtectionScope { SameProcess }
 public static class ProtectedMemory { public static void Protect(byte[] data, MemoryProtectionScope scope) => throw new System.PlatformNotSupportedException(); public static void Unprotect(byte[] data, MemoryProtectionScope scope) => throw new System.PlatformNotSupportedException(); }
}
namespace KeePassLib.Serialization {
 public sealed class FileTransactionEx : System.IDisposable {
 public FileTransactionEx(IOConnectionInfo info) { throw new System.NotSupportedException("Stream harness only"); }
 public FileTransactionEx(IOConnectionInfo info, bool transaction) { throw new System.NotSupportedException("Stream harness only"); }
 public void Dispose() {} public System.IO.Stream OpenWrite() => throw new System.NotSupportedException(); public void CommitWrite() => throw new System.NotSupportedException(); public static void Configure(string prefix, bool? transaction) => throw new System.NotSupportedException();
 }
}
