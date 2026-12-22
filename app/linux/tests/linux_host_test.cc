#include <fcntl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

#include <atomic>
#include <cerrno>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "clipboard_store.h"
#include "file_store.h"
#include "held_windows.h"
#include "local_ipc.h"
#include "local_ipc_transport.h"
#include "screen_capture.h"
#include "secure_store.h"
#include "theme_policy.h"
#include "tray_icon.h"
#include "utils.h"
#include "web_auth.h"
#include "window_chrome_geometry.h"

namespace {

using namespace keeva::linux_host;

int g_failures = 0;

void Check(bool condition, const char* expr, int line) {
  if (!condition) {
    std::fprintf(stderr, "FAIL line %d: %s\n", line, expr);
    ++g_failures;
  }
}

#define CHECK(expr) Check((expr), #expr, __LINE__)

struct TempDir {
  std::string path;

  TempDir() {
    static std::atomic<uint64_t> counter{1};
    path = "/tmp/keeva_linux_test_" + std::to_string(::getpid()) + "_" +
           std::to_string(counter.fetch_add(1));
    CHECK(::mkdir(path.c_str(), 0700) == 0);
  }

  ~TempDir() {
    Cleanup(path);
  }

  std::string Child(const std::string& name) const {
    return path + "/" + name;
  }

 private:
  static void Cleanup(const std::string& target) {
    // Simple non-recursive cleanup for our flat test temp dirs.
    std::string cmd = "rm -rf '" + target + "'";
    const int rc = ::system(cmd.c_str());
    (void)rc;
  }
};

class MockSecretBackend final : public SecretStoreBackend {
 public:
  std::map<std::string, std::string> store;
  bool fail_unavailable = false;

  FileResult<bool> Put(std::string_view account, std::string_view encoded_secret) override {
    if (fail_unavailable) return FileResult<bool>::Err("unavailable");
    store[std::string(account)] = std::string(encoded_secret);
    return FileResult<bool>::Ok(true);
  }

  FileResult<std::string> Get(std::string_view account) override {
    if (fail_unavailable) return FileResult<std::string>::Err("unavailable");
    auto it = store.find(std::string(account));
    if (it == store.end()) return FileResult<std::string>::Err("notFound");
    return FileResult<std::string>::Ok(it->second);
  }

  FileResult<bool> Delete(std::string_view account) override {
    if (fail_unavailable) return FileResult<bool>::Err("unavailable");
    if (store.erase(std::string(account)) == 0) {
      return FileResult<bool>::Err("notFound");
    }
    return FileResult<bool>::Ok(true);
  }

  FileResult<std::vector<std::string>> List() override {
    if (fail_unavailable) return FileResult<std::vector<std::string>>::Err("unavailable");
    std::vector<std::string> keys;
    for (const auto& [k, _] : store) {
      keys.push_back(k);
    }
    return FileResult<std::vector<std::string>>::Ok(std::move(keys));
  }
};

void TestUtilsAndBase64() {
  std::string secret = "synthetic-secret-value";
  SecureWipe(secret);
  CHECK(secret.empty());

  const std::vector<uint8_t> raw = {0x00, 0x01, 0x7F, 0x80, 0xFE, 0xFF, 0x42};
  const std::string encoded = Base64Encode(raw);
  auto decoded = Base64Decode(encoded);
  CHECK(decoded.has_value());
  CHECK(*decoded == raw);
  CHECK(!Base64Decode("bad!").has_value());
  CHECK(!Base64Decode("abc").has_value());
  CHECK(Base64Decode("")->empty());

  TempDir tmp;
  const std::string priv = tmp.Child("private_dir");
  auto ensured = EnsurePrivateDirectory(priv);
  CHECK(ensured.ok());
  struct stat st{};
  CHECK(::lstat(priv.c_str(), &st) == 0);
  CHECK((st.st_mode & 0777) == 0700);

  // Symlink directory must be rejected (Linux returns ENOTDIR for O_DIRECTORY|O_NOFOLLOW).
  const std::string sym = tmp.Child("sym_dir");
  CHECK(::symlink(priv.c_str(), sym.c_str()) == 0);
  auto sym_res = EnsurePrivateDirectory(sym);
  CHECK(!sym_res.ok());
  CHECK(sym_res.error->code == "permissionDenied");
}

void TestFileStore() {
  TempDir tmp;
  SaveGrantStore grants;
  const std::string target = tmp.Child("sample.bin");

  auto grant = grants.CreateGrant(target);
  CHECK(grant.ok());
  CHECK(grant.value->display_name == "sample.bin");
  CHECK(grant.value->directory == tmp.path);

  const std::vector<uint8_t> v1 = {'v', '1', '-', 'd', 'a', 't', 'a'};
  auto created = WriteExclusiveNewFile(grants, grant.value->token, v1);
  CHECK(created.ok());
  CHECK(created.value->identity.has_value());
  CHECK(created.value->identity->scope == "linux-inode");

  // Reusing consumed grant must fail with notFound.
  auto reused = WriteExclusiveNewFile(grants, grant.value->token, v1);
  CHECK(!reused.ok());
  CHECK(reused.error->code == "notFound");

  // Creating grant for existing path must fail with alreadyExists.
  auto dup_grant = grants.CreateGrant(target);
  CHECK(!dup_grant.ok());
  CHECK(dup_grant.error->code == "alreadyExists");

  // Bounded read success and tooLarge rejection.
  auto read_ok = ReadBoundedFile(target, 64);
  CHECK(read_ok.ok());
  CHECK(read_ok.value->bytes == v1);
  CHECK(read_ok.value->identity.has_value());
  auto read_small = ReadBoundedFile(target, 3);
  CHECK(!read_small.ok());
  CHECK(read_small.error->code == "tooLarge");

  // Symlink read rejection.
  const std::string sym_file = tmp.Child("sym.bin");
  CHECK(::symlink(target.c_str(), sym_file.c_str()) == 0);
  auto read_sym = ReadBoundedFile(sym_file, 64);
  CHECK(!read_sym.ok());
  CHECK(read_sym.error->code == "permissionDenied");

  // Atomic replace changes inode identity and updates bytes.
  const std::vector<uint8_t> v2 = {'v', '2', '-', 'r', 'e', 'p', 'l', 'a', 'c', 'e', 'd'};
  auto replaced = AtomicReplaceFile(target, v2);
  CHECK(replaced.ok());
  CHECK(replaced.value->scope == "linux-inode");
  CHECK(replaced.value->value != created.value->identity->value);
  auto read_v2 = ReadBoundedFile(target, 64);
  CHECK(read_v2.ok());
  CHECK(read_v2.value->bytes == v2);

  // Dropped file handles reject symlinks and are single-use.
  DroppedFileHandles drops;
  CHECK(!drops.RegisterDrop(sym_file).ok());
  auto drop_h = drops.RegisterDrop(target);
  CHECK(drop_h.ok());
  auto taken = drops.TakeDrop(*drop_h.value);
  CHECK(taken.ok() && *taken.value == target);
  CHECK(!drops.TakeDrop(*drop_h.value).ok());

  // FirstDroppedRegularFile skips symlink and returns regular file.
  auto first = FirstDroppedRegularFile({sym_file, target});
  CHECK(first.has_value() && *first == target);
}

void TestSecureStore() {
  auto mock = std::make_unique<MockSecretBackend>();
  auto* raw_mock = mock.get();
  LinuxSecureStore store(std::move(mock));

  CHECK(store.BiometricCapability() == "unavailable");

  const std::vector<uint8_t> secret = {1, 2, 3, 4, 5, 250, 255};
  // Unsupported policies must fail closed as unavailable.
  CHECK(store.Put("acct1", secret, "biometryCurrentSet").error->code == "unavailable");
  CHECK(store.Put("acct1", secret, "windowsHello").error->code == "unavailable");

  CHECK(store.Put("acct1", secret, "whenUnlockedThisDeviceOnly").ok());
  auto got = store.Get("acct1");
  CHECK(got.ok() && *got.value == secret);

  auto list = store.List();
  CHECK(list.ok() && list.value->size() == 1 && (*list.value)[0] == "acct1");

  CHECK(store.Delete("acct1").ok());
  CHECK(store.Delete("acct1").error->code == "notFound");
  CHECK(store.Get("acct1").error->code == "notFound");

  raw_mock->fail_unavailable = true;
  CHECK(store.Put("acct2", secret, "whenUnlockedThisDeviceOnly").error->code == "unavailable");
  CHECK(store.List().error->code == "unavailable");

  // Real LibsecretBackend returns unavailable (never crashes or silently leaks) without D-Bus.
  auto real_store = LinuxSecureStore::CreateDefault();
  CHECK(real_store->BiometricCapability() == "unavailable");
  auto real_list = real_store->List();
  CHECK(!real_list.ok() || real_list.value.has_value());
}

void TestClipboardAndScreenPng() {
  ClipboardOwnershipTracker tracker;
  const std::string t1 = tracker.RecordWrite("synthetic-secret-1", true);
  CHECK(!t1.empty());
  CHECK(tracker.IsOwnedConcealed(1));
  CHECK(tracker.ReadOwnedText(1).value_or("") == "synthetic-secret-1");

  bool clear_os = false;
  CHECK(tracker.CheckAndClearToken("not-a-number", &clear_os) == ClipboardClearStatus::kFailed);
  CHECK(!clear_os);
  CHECK(tracker.CheckAndClearToken("999", &clear_os) == ClipboardClearStatus::kOwnerChanged);
  CHECK(!clear_os);
  CHECK(tracker.CheckAndClearToken(t1, &clear_os) == ClipboardClearStatus::kCleared);
  CHECK(clear_os);
  CHECK(tracker.CheckAndClearToken(t1, &clear_os) == ClipboardClearStatus::kOwnerChanged);
  CHECK(!clear_os);

  const std::string t2 = tracker.RecordWrite("synthetic-secret-2", false);
  CHECK(!tracker.IsOwnedConcealed(2));
  tracker.OnExternalClear(2);
  CHECK(tracker.CheckAndClearToken(t2, &clear_os) == ClipboardClearStatus::kOwnerChanged);
  CHECK(!clear_os);

  // PNG encoding (RGBA & grayscale) + overflow guard.
  std::vector<uint8_t> rgba(4 * 4 * 4, 180);
  auto png = EncodeBoundedPng(rgba.data(), 4, 4, 16, true, false, 64, 4096);
  CHECK(png.ok());
  CHECK(png.value->size() > 8 && (*png.value)[0] == 137 && (*png.value)[1] == 'P');
  auto gray = EncodeBoundedGrayscalePng(rgba.data(), 4, 4, 16, true, 64, 4096);
  CHECK(gray.ok());
  CHECK(gray.value->size() > 8 && (*gray.value)[0] == 137 && (*gray.value)[1] == 'P');
  auto tiny = EncodeBoundedGrayscalePng(rgba.data(), 4, 4, 16, true, 64, 10);
  CHECK(!tiny.ok() && tiny.error->code == "tooLarge");

  auto roundtrip = ProcessClipboardImageBytes(*png.value, 64, 4096);
  CHECK(roundtrip.ok() && roundtrip.value->size() > 8);

  auto dims = ComputeBoundedDimensions(2000, 1000, 500);
  CHECK(dims.has_value() && dims->first == 500 && dims->second == 250);
  CHECK(!ComputeBoundedDimensions(0, 100, 500).has_value());
}

void TestWebAuthAndTrayAndHeldWindows() {
  CHECK(IsValidCustomCallbackScheme("keeva"));
  CHECK(!IsValidCustomCallbackScheme("https"));
  CHECK(!IsValidCustomCallbackScheme("javascript"));
  CHECK(IsValidHttpsAuthUrl("https://auth.synthetic.invalid/oauth"));
  CHECK(!IsValidHttpsAuthUrl("http://auth.synthetic.invalid/oauth"));

  const std::vector<std::string> args = {"--flag", "keeva://auth/dropbox?code=123"};
  CHECK(ExtractCallbackUriFromArgs(args).value_or("") == "keeva://auth/dropbox?code=123");
  const auto filtered = FilterOutCallbackUriArgs(args);
  CHECK(filtered.size() == 1 && filtered[0] == "--flag");

  WebAuthOutcome last_outcome;
  bool timer_started = false;
  bool timer_stopped = false;
  WebAuthController ctrl([](std::string_view) { return true; });
  ctrl.AttachTimers(
      [&](uint32_t) { timer_started = true; },
      [&]() { timer_stopped = true; });
  ctrl.Start("https://auth.synthetic.invalid/start", "keeva",
             [&](WebAuthOutcome o) { last_outcome = std::move(o); });
  CHECK(timer_started && ctrl.has_active());
  CHECK(!ctrl.HandleCallbackUri("other://callback"));
  CHECK(ctrl.HandleCallbackUri("keeva://auth/dropbox?code=ok"));
  CHECK(timer_stopped && !ctrl.has_active());
  CHECK(last_outcome.ok && last_outcome.callback_uri == "keeva://auth/dropbox?code=ok");

  CHECK(EscapeGtkMenuMnemonic("Save_As") == "Save__As");
  CHECK(FormatTrayLabel("") == "Keeva");
  TrayItemPresentation pres;
  pres.actions.push_back(TrayAction{"a1", "Open", true, "ref-1", false});
  CHECK(pres.IsValid());
  CHECK(pres.EnabledReferenceForIndex(0).value_or("") == "ref-1");
  pres.actions.push_back(TrayAction{"a2", "Bad", true, "", false});
  CHECK(!pres.IsValid());
  // Calling IsAppIndicatorAvailable must not crash regardless of desktop environment.
  (void)TrayIconController::IsAppIndicatorAvailable();

  HeldSecondaryWindows held;
  const auto ordered = HeldSecondaryWindows::OrderedIds({"b", "a", "c"}, {"c", "x"});
  CHECK(ordered.size() == 3 && ordered[0] == "c" && ordered[1] == "a" && ordered[2] == "b");
  held.BeginPrompt("r1", "settings", 42, {true, false});
  held.MarkHidden("settings", 42, {false, false});
  auto restored = held.TakeRestoreState("settings", 42);
  CHECK(restored.has_value() && restored->visible && !restored->minimized);
  CHECK(!held.TakeRestoreState("settings", 42).has_value());
}

void TestLocalIpc() {
  CHECK(ValidateLocalIpcEndpoint("ipc.sock"));
  CHECK(!ValidateLocalIpcEndpoint("../escape"));
  CHECK(!ValidateLocalIpcEndpoint("a/b"));

  CHECK(IsHostLaunchCommand(
      std::vector<uint8_t>{'{', '"', 'v', '"', ':', '1', ',', '"', 'k', 'i', 'n', 'd', '"', ':',
                           '"', 'l', 'a', 'u', 'n', 'c', 'h', '"', '}'}));
  CHECK(!IsHostLaunchCommand(std::vector<uint8_t>{'{', '}'}));
  const auto status = EncodeHostStatusFrame("ready");
  CHECK(std::string(status.begin(), status.end()) ==
        "{\"v\":1,\"kind\":\"hostStatus\",\"reason\":\"ready\"}");

  CHECK(VerifyPeerIdentityFields(
      "/opt/keeva/keeva", "/opt/keeva/KeevaNativeMessagingHost",
      LocalIpcPeerRole::kHelper, 1000, 1000));
  CHECK(!VerifyPeerIdentityFields(
      "/opt/keeva/keeva", "/tmp/KeevaNativeMessagingHost",
      LocalIpcPeerRole::kHelper, 1000, 1000));
  CHECK(!VerifyPeerIdentityFields(
      "/opt/keeva/keeva", "/opt/keeva/KeevaNativeMessagingHost (deleted)",
      LocalIpcPeerRole::kHelper, 1000, 1000));
  CHECK(!VerifyPeerIdentityFields(
      "/opt/keeva/keeva", "/opt/keeva/KeevaNativeMessagingHost",
      LocalIpcPeerRole::kHelper, 1000, 1001));

  TempDir tmp;
  const auto sock_res = ResolveSocketPathInDir(tmp.path, "test.sock");
  CHECK(sock_res.ok());

  std::mutex mu;
  std::condition_variable cv;
  bool got_connected = false;
  bool got_message = false;
  bool got_disconnected = false;
  std::string conn_id;
  std::vector<uint8_t> received;

  LocalIpcServer server(
      [&](LocalIpcEventPayload ev) {
        std::lock_guard<std::mutex> lock(mu);
        if (ev.kind == LocalIpcEventKind::kConnected) {
          got_connected = true;
          conn_id = ev.connection_id;
        } else if (ev.kind == LocalIpcEventKind::kMessage) {
          got_message = true;
          received = std::move(ev.bytes);
        } else if (ev.kind == LocalIpcEventKind::kDisconnected) {
          got_disconnected = true;
        }
        cv.notify_all();
      },
      [&](std::string_view ep) { return ResolveSocketPathInDir(tmp.path, ep); },
      [](int fd, std::string* peer) {
        struct ucred cred{};
        socklen_t len = sizeof(cred);
        if (::getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &cred, &len) != 0) return false;
        if (cred.uid != ::geteuid()) return false;
        *peer = kLocalIpcPeerHelper;
        return true;
      });

  CHECK(server.Listen("test.sock").ok());
  CHECK(server.Listen("test.sock").error->code == "alreadyExists");

  const int client_fd = ConnectUnixSocket(*sock_res.value);
  CHECK(client_fd >= 0);
  const std::vector<uint8_t> ping = {'p', 'i', 'n', 'g'};
  CHECK(WriteFrame(client_fd, ping, 2000).ok());

  {
    std::unique_lock<std::mutex> lock(mu);
    CHECK(cv.wait_for(lock, std::chrono::seconds(3),
                      [&]() { return got_connected && got_message; }));
    CHECK(received == ping);
  }

  const std::vector<uint8_t> pong = {'p', 'o', 'n', 'g'};
  CHECK(server.Send(conn_id, pong).ok());
  std::vector<uint8_t> reply;
  CHECK(ReadFrame(client_fd, &reply) == FrameReadStatus::kOk);
  CHECK(reply == pong);

  ::close(client_fd);
  {
    std::unique_lock<std::mutex> lock(mu);
    CHECK(cv.wait_for(lock, std::chrono::seconds(3), [&]() { return got_disconnected; }));
  }
  CHECK(server.Stop("test.sock").ok());
  server.Shutdown();

  // Regression test: kConnected must strictly precede kMessage and kDisconnected.
  std::unordered_map<std::string, std::vector<LocalIpcEventKind>> order_by_conn;
  std::mutex order_mu;
  std::condition_variable order_cv;
  int disconnected_count = 0;
  LocalIpcServer order_server(
      [&](LocalIpcEventPayload ev) {
        std::lock_guard<std::mutex> lock(order_mu);
        order_by_conn[ev.connection_id].push_back(ev.kind);
        if (ev.kind == LocalIpcEventKind::kDisconnected) {
          ++disconnected_count;
        }
        order_cv.notify_all();
      },
      [&](std::string_view ep) { return ResolveSocketPathInDir(tmp.path, ep); },
      [](int fd, std::string* peer) {
        struct ucred cred{};
        socklen_t len = sizeof(cred);
        if (::getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &cred, &len) != 0) return false;
        if (cred.uid != ::geteuid()) return false;
        *peer = kLocalIpcPeerHelper;
        return true;
      });
  CHECK(order_server.Listen("order.sock").ok());
  const auto order_sock = ResolveSocketPathInDir(tmp.path, "order.sock");
  CHECK(order_sock.ok());
  constexpr int kOrderIterations = 20;
  const std::vector<uint8_t> burst = {'h', 'e', 'l', 'l', 'o'};
  for (int i = 0; i < kOrderIterations; ++i) {
    const int fd = ConnectUnixSocket(*order_sock.value);
    CHECK(fd >= 0);
    CHECK(WriteFrame(fd, burst, 2000).ok());
    ::close(fd);
  }
  {
    std::unique_lock<std::mutex> lock(order_mu);
    CHECK(order_cv.wait_for(lock, std::chrono::seconds(5),
                            [&]() { return disconnected_count == kOrderIterations; }));
    CHECK(order_by_conn.size() == kOrderIterations);
    for (const auto& [_, kinds] : order_by_conn) {
      CHECK(kinds.size() == 3);
      if (kinds.size() == 3) {
        CHECK(kinds[0] == LocalIpcEventKind::kConnected);
        CHECK(kinds[1] == LocalIpcEventKind::kMessage);
        CHECK(kinds[2] == LocalIpcEventKind::kDisconnected);
      }
    }
  }
  CHECK(order_server.Stop("order.sock").ok());
  order_server.Shutdown();
}

void TestChromeGeometryAndThemePolicy() {
  const auto normal = ComputeImmersiveInsets(1120.0, false);
  CHECK(normal.extends_into_titlebar);
  CHECK(!normal.is_maximized);
  CHECK(normal.top_inset == 38.0);
  CHECK(normal.control_width == 118.0);
  CHECK(normal.control_height == 38.0);
  CHECK(normal.control_x == 1002.0);
  CHECK(normal.control_y == 0.0);

  const auto narrow = ComputeImmersiveInsets(80.0, false);
  CHECK(narrow.control_width == 80.0);
  CHECK(narrow.control_x == 0.0);

  // Caption control rect is excluded from resize edges.
  CHECK(!HitTestResizeEdge(1119.0, 0.0, 1120.0, 760.0, false, normal).has_value());
  CHECK(!HitTestResizeEdge(1010.0, 1.0, 1120.0, 760.0, false, normal).has_value());
  // Corners and borders hit expected edges.
  CHECK(HitTestResizeEdge(1.0, 1.0, 1120.0, 760.0, false, normal) == ResizeEdge::kNorthWest);
  CHECK(HitTestResizeEdge(500.0, 1.0, 1120.0, 760.0, false, normal) == ResizeEdge::kNorth);
  CHECK(HitTestResizeEdge(2.0, 300.0, 1120.0, 760.0, false, normal) == ResizeEdge::kWest);
  CHECK(HitTestResizeEdge(1118.0, 300.0, 1120.0, 760.0, false, normal) == ResizeEdge::kEast);
  CHECK(HitTestResizeEdge(2.0, 758.0, 1120.0, 760.0, false, normal) == ResizeEdge::kSouthWest);
  CHECK(HitTestResizeEdge(1118.0, 758.0, 1120.0, 760.0, false, normal) == ResizeEdge::kSouthEast);
  CHECK(HitTestResizeEdge(500.0, 758.0, 1120.0, 760.0, false, normal) == ResizeEdge::kSouth);
  // Interior and maximized window never resize.
  CHECK(!HitTestResizeEdge(500.0, 300.0, 1120.0, 760.0, false, normal).has_value());
  CHECK(!HitTestResizeEdge(1.0, 1.0, 1120.0, 760.0, true, normal).has_value());

  // Portal color-scheme takes precedence over theme suffix.
  CHECK(ResolveLinuxDarkPreference(1u, "prefer-light", false, "Breeze"));
  CHECK(!ResolveLinuxDarkPreference(2u, "prefer-dark", true, "Breeze-Dark"));
  // KDE Plasma dark mode with non-suffixed "Breeze" GTK theme.
  CHECK(ResolveLinuxDarkPreference(std::nullopt, "prefer-dark", true, "Breeze"));
  CHECK(ResolveLinuxDarkPreference(0u, std::nullopt, true, "Breeze"));
  CHECK(ResolveLinuxDarkPreference(std::nullopt, std::nullopt, std::nullopt, "Adwaita-dark"));
  CHECK(!ResolveLinuxDarkPreference(std::nullopt, std::nullopt, false, "Breeze"));

  const std::string dark_json = BuildFlutterSettingsJson(1.25, true, true);
  CHECK(dark_json ==
        "{\"textScaleFactor\":1.25,\"alwaysUse24HourFormat\":true,\"platformBrightness\":\"dark\"}");
  const std::string light_json = BuildFlutterSettingsJson(0.0, false, false);
  CHECK(light_json ==
        "{\"textScaleFactor\":0.5,\"alwaysUse24HourFormat\":false,\"platformBrightness\":\"light\"}");
}

}  // namespace

int main() {
  TestUtilsAndBase64();
  TestFileStore();
  TestSecureStore();
  TestClipboardAndScreenPng();
  TestWebAuthAndTrayAndHeldWindows();
  TestLocalIpc();
  TestChromeGeometryAndThemePolicy();
  if (g_failures != 0) {
    std::fprintf(stderr, "Linux host tests failed: %d failure(s)\n", g_failures);
    return 1;
  }
  std::printf("Linux host tests passed.\n");
  return 0;
}
