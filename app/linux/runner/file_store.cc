#include "file_store.h"

#include <fcntl.h>
#include <gio/gio.h>
#include <gtk/gtk.h>
#include <linux/stat.h>
#include <stdio.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <cerrno>
#include <cstdio>
#include <cstring>
#include <utility>

namespace keeva::linux_host {

namespace {

std::atomic<uint64_t> g_temp_counter{1};

struct UniqueFd {
  int fd = -1;
  UniqueFd() = default;
  explicit UniqueFd(int f) : fd(f) {}
  ~UniqueFd() { Reset(); }
  UniqueFd(const UniqueFd&) = delete;
  UniqueFd& operator=(const UniqueFd&) = delete;
  UniqueFd(UniqueFd&& other) noexcept : fd(other.Release()) {}
  UniqueFd& operator=(UniqueFd&& other) noexcept {
    if (this != &other) {
      Reset(other.Release());
    }
    return *this;
  }
  bool valid() const { return fd >= 0; }
  void Reset(int next = -1) {
    if (fd >= 0) {
      ::close(fd);
    }
    fd = next;
  }
  int Release() {
    int out = fd;
    fd = -1;
    return out;
  }
};

FileOpError MapPosixFileError(int err) {
  switch (err) {
    case ENOENT:
      return FileOpError{"notFound", PosixError(err)};
    case EACCES:
    case EPERM:
    case EROFS:
    case ELOOP:
      return FileOpError{"permissionDenied", PosixError(err)};
    case EEXIST:
      return FileOpError{"alreadyExists", PosixError(err)};
    case ENAMETOOLONG:
    case EINVAL:
    case EISDIR:
    case ENOTDIR:
      return FileOpError{"invalidReference", PosixError(err)};
    default:
      return FileOpError{"io", PosixError(err)};
  }
}

std::string ParentDirectory(std::string_view path) {
  while (path.size() > 1 && path.back() == '/') {
    path.remove_suffix(1);
  }
  const size_t slash = path.find_last_of('/');
  if (slash == std::string_view::npos) {
    return "";
  }
  if (slash == 0) {
    return "/";
  }
  return std::string(path.substr(0, slash));
}

std::string BaseNamePart(std::string_view path) {
  while (path.size() > 1 && path.back() == '/') {
    path.remove_suffix(1);
  }
  const size_t slash = path.find_last_of('/');
  if (slash == std::string_view::npos) {
    return std::string(path);
  }
  return std::string(path.substr(slash + 1));
}

bool HasValidPathChars(std::string_view path) {
  return !path.empty() && path.front() == '/' && path.find('\0') == std::string_view::npos;
}

bool HasValidFileName(std::string_view name) {
  return !name.empty() && name != "." && name != ".." &&
         name.find('/') == std::string_view::npos &&
         name.find('\0') == std::string_view::npos;
}

struct StatxIdentity {
  uint32_t dev_major = 0;
  uint32_t dev_minor = 0;
  uint64_t ino = 0;
  bool has_btime = false;
  int64_t btime_sec = 0;
  uint32_t btime_nsec = 0;

  FileIdentity ToFileIdentity() const {
    std::array<char, 160> buf{};
    if (has_btime) {
      std::snprintf(buf.data(), buf.size(), "%u:%u:%llu:%lld.%09u",
                    dev_major, dev_minor,
                    static_cast<unsigned long long>(ino),
                    static_cast<long long>(btime_sec),
                    btime_nsec);
    } else {
      std::snprintf(buf.data(), buf.size(), "%u:%u:%llu",
                    dev_major, dev_minor,
                    static_cast<unsigned long long>(ino));
    }
    return FileIdentity{"linux-inode", std::string(buf.data())};
  }

  bool Matches(const StatxIdentity& other) const {
    if (dev_major != other.dev_major || dev_minor != other.dev_minor || ino != other.ino) {
      return false;
    }
    if (has_btime && other.has_btime) {
      return btime_sec == other.btime_sec && btime_nsec == other.btime_nsec;
    }
    return true;
  }
};

std::optional<StatxIdentity> QueryStatx(int dirfd, const char* pathname, int flags) {
  struct statx sx{};
  if (::statx(dirfd, pathname, flags, STATX_INO | STATX_BTIME | STATX_MODE, &sx) != 0) {
    return std::nullopt;
  }
  StatxIdentity out;
  out.dev_major = sx.stx_dev_major;
  out.dev_minor = sx.stx_dev_minor;
  out.ino = sx.stx_ino;
  if ((sx.stx_mask & STATX_BTIME) != 0) {
    out.has_btime = true;
    out.btime_sec = sx.stx_btime.tv_sec;
    out.btime_nsec = sx.stx_btime.tv_nsec;
  }
  return out;
}

std::optional<StatxIdentity> QueryFdIdentity(int fd) {
  return QueryStatx(fd, "", AT_EMPTY_PATH | AT_SYMLINK_NOFOLLOW);
}

std::optional<bool> ProbeWritable(int dirfd, const char* name) {
  if (::faccessat(dirfd, name, W_OK, AT_SYMLINK_NOFOLLOW) == 0) {
    return true;
  }
  const int err = errno;
  if (err == EACCES || err == EPERM || err == EROFS) {
    return false;
  }
  return std::nullopt;
}

bool WriteAllFd(int fd, const std::vector<uint8_t>& bytes, int* out_errno) {
  size_t offset = 0;
  while (offset < bytes.size()) {
    const ssize_t n = ::write(fd, bytes.data() + offset, bytes.size() - offset);
    if (n < 0) {
      if (errno == EINTR) {
        continue;
      }
      if (out_errno != nullptr) {
        *out_errno = errno;
      }
      return false;
    }
    if (n == 0) {
      if (out_errno != nullptr) {
        *out_errno = EIO;
      }
      return false;
    }
    offset += static_cast<size_t>(n);
  }
  return true;
}

int FsyncFd(int fd) {
  while (::fsync(fd) != 0) {
    if (errno == EINTR) {
      continue;
    }
    return errno;
  }
  return 0;
}

FileResult<UniqueFd> OpenParentDirectory(const std::string& parent_path) {
  if (!HasValidPathChars(parent_path)) {
    return FileResult<UniqueFd>::Err("invalidReference");
  }
  int fd = ::open(parent_path.c_str(), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
  if (fd < 0) {
    const int err = errno;
    if (err == ENOTDIR || err == ELOOP || err == EACCES || err == EPERM) {
      return FileResult<UniqueFd>::Err("permissionDenied", PosixError(err));
    }
    auto mapped = MapPosixFileError(err);
    return FileResult<UniqueFd>{std::nullopt, std::move(mapped)};
  }
  return FileResult<UniqueFd>::Ok(UniqueFd(fd));
}

FileResult<std::pair<std::string, FileIdentity>> PublishFile(
    const std::string& destination,
    const std::vector<uint8_t>& bytes,
    bool exclusive) {
  if (!HasValidPathChars(destination)) {
    return FileResult<std::pair<std::string, FileIdentity>>::Err("invalidReference");
  }
  const std::string parent_path = ParentDirectory(destination);
  const std::string name = BaseNamePart(destination);
  if (!HasValidFileName(name)) {
    return FileResult<std::pair<std::string, FileIdentity>>::Err("invalidReference");
  }

  auto parent_res = OpenParentDirectory(parent_path);
  if (!parent_res.ok()) {
    return FileResult<std::pair<std::string, FileIdentity>>{std::nullopt, parent_res.error};
  }
  int parent_fd = parent_res.value->fd;

  mode_t target_mode = 0600;
  if (!exclusive) {
    UniqueFd existing(::openat(parent_fd, name.c_str(), O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW));
    if (!existing.valid()) {
      auto mapped = MapPosixFileError(errno);
      return FileResult<std::pair<std::string, FileIdentity>>{std::nullopt, std::move(mapped)};
    }
    struct stat existing_st{};
    if (::fstat(existing.fd, &existing_st) != 0) {
      auto mapped = MapPosixFileError(errno);
      return FileResult<std::pair<std::string, FileIdentity>>{std::nullopt, std::move(mapped)};
    }
    if (!S_ISREG(existing_st.st_mode)) {
      return FileResult<std::pair<std::string, FileIdentity>>::Err("invalidReference");
    }
    target_mode = existing_st.st_mode & 07777;
  } else {
    struct stat existing_st{};
    if (::fstatat(parent_fd, name.c_str(), &existing_st, AT_SYMLINK_NOFOLLOW) == 0) {
      return FileResult<std::pair<std::string, FileIdentity>>::Err("alreadyExists", PosixError(EEXIST));
    }
    if (errno != ENOENT) {
      auto mapped = MapPosixFileError(errno);
      return FileResult<std::pair<std::string, FileIdentity>>{std::nullopt, std::move(mapped)};
    }
  }

  std::string temp_name;
  UniqueFd temp_fd;
  for (int attempt = 0; attempt < 32; ++attempt) {
    const uint64_t seq = g_temp_counter.fetch_add(1);
    temp_name = ".keeva.tmp." + std::to_string(::getpid()) + "." + std::to_string(seq);
    const int fd = ::openat(
        parent_fd, temp_name.c_str(),
        O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd >= 0) {
      temp_fd.Reset(fd);
      break;
    }
    if (errno != EEXIST) {
      auto mapped = MapPosixFileError(errno);
      return FileResult<std::pair<std::string, FileIdentity>>{std::nullopt, std::move(mapped)};
    }
  }
  if (!temp_fd.valid()) {
    return FileResult<std::pair<std::string, FileIdentity>>::Err("io", PosixError(EEXIST));
  }

  bool published = false;
  auto cleanup_temp = [&]() {
    temp_fd.Reset();
    if (!published && !temp_name.empty()) {
      ::unlinkat(parent_fd, temp_name.c_str(), 0);
    }
  };

  int write_err = 0;
  if (!WriteAllFd(temp_fd.fd, bytes, &write_err)) {
    cleanup_temp();
    auto mapped = MapPosixFileError(write_err);
    return FileResult<std::pair<std::string, FileIdentity>>{std::nullopt, std::move(mapped)};
  }
  if (::fchmod(temp_fd.fd, target_mode) != 0) {
    const int err = errno;
    cleanup_temp();
    return FileResult<std::pair<std::string, FileIdentity>>::Err("permissionDenied", PosixError(err));
  }
  const int sync_err = FsyncFd(temp_fd.fd);
  if (sync_err != 0) {
    cleanup_temp();
    auto mapped = MapPosixFileError(sync_err);
    return FileResult<std::pair<std::string, FileIdentity>>{std::nullopt, std::move(mapped)};
  }
  const auto candidate_id = QueryFdIdentity(temp_fd.fd);
  temp_fd.Reset();

  if (exclusive) {
    if (::renameat2(parent_fd, temp_name.c_str(), parent_fd, name.c_str(), RENAME_NOREPLACE) != 0) {
      const int err = errno;
      if (err == EINVAL || err == ENOSYS) {
        if (::linkat(parent_fd, temp_name.c_str(), parent_fd, name.c_str(), 0) != 0) {
          const int link_err = errno;
          ::unlinkat(parent_fd, temp_name.c_str(), 0);
          auto mapped = MapPosixFileError(link_err);
          return FileResult<std::pair<std::string, FileIdentity>>{std::nullopt, std::move(mapped)};
        }
        published = true;
        if (::unlinkat(parent_fd, temp_name.c_str(), 0) != 0) {
          return FileResult<std::pair<std::string, FileIdentity>>::Err(
              "outcomeUncertain", PosixError(errno));
        }
      } else {
        ::unlinkat(parent_fd, temp_name.c_str(), 0);
        auto mapped = MapPosixFileError(err);
        return FileResult<std::pair<std::string, FileIdentity>>{std::nullopt, std::move(mapped)};
      }
    } else {
      published = true;
    }
  } else {
    if (::renameat(parent_fd, temp_name.c_str(), parent_fd, name.c_str()) != 0) {
      const int err = errno;
      ::unlinkat(parent_fd, temp_name.c_str(), 0);
      auto mapped = MapPosixFileError(err);
      return FileResult<std::pair<std::string, FileIdentity>>{std::nullopt, std::move(mapped)};
    }
    published = true;
  }

  const int parent_sync_err = FsyncFd(parent_fd);
  if (parent_sync_err != 0) {
    return FileResult<std::pair<std::string, FileIdentity>>::Err(
        "outcomeUncertain", PosixError(parent_sync_err));
  }

  const auto verified_id = QueryStatx(parent_fd, name.c_str(), AT_SYMLINK_NOFOLLOW);
  if (!candidate_id.has_value() || !verified_id.has_value() || !candidate_id->Matches(*verified_id)) {
    return FileResult<std::pair<std::string, FileIdentity>>::Err("outcomeUncertain");
  }
  return FileResult<std::pair<std::string, FileIdentity>>::Ok(
      std::make_pair(destination, verified_id->ToFileIdentity()));
}

void ApplyExtensionFilters(GtkFileChooser* chooser, const std::vector<std::string>& extensions) {
  if (extensions.empty()) {
    return;
  }
  GtkFileFilter* filter = gtk_file_filter_new();
  gtk_file_filter_set_name(filter, "Supported files");
  for (const auto& ext : extensions) {
    std::string cleaned = ext;
    if (!cleaned.empty() && cleaned.front() == '.') {
      cleaned.erase(cleaned.begin());
    }
    if (cleaned.empty()) {
      continue;
    }
    std::string pattern = "*." + cleaned;
    gtk_file_filter_add_pattern(filter, pattern.c_str());
  }
  gtk_file_chooser_add_filter(chooser, filter);
  GtkFileFilter* all_filter = gtk_file_filter_new();
  gtk_file_filter_set_name(all_filter, "All files");
  gtk_file_filter_add_pattern(all_filter, "*");
  gtk_file_chooser_add_filter(chooser, all_filter);
}

std::optional<std::string> FilePathToUri(const std::string& path) {
  GError* err = nullptr;
  gchar* uri = g_filename_to_uri(path.c_str(), nullptr, &err);
  if (err != nullptr) {
    g_error_free(err);
  }
  if (uri == nullptr) {
    return std::nullopt;
  }
  std::string out(uri);
  g_free(uri);
  return out;
}

bool RevealViaFileManager1(const std::string& file_uri) {
  GError* err = nullptr;
  GDBusConnection* bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &err);
  if (err != nullptr) {
    g_error_free(err);
    return false;
  }
  if (bus == nullptr) {
    return false;
  }
  const gchar* uris[] = {file_uri.c_str(), nullptr};
  GVariant* params = g_variant_new("(^ass)", uris, "");
  GVariant* reply = g_dbus_connection_call_sync(
      bus,
      "org.freedesktop.FileManager1",
      "/org/freedesktop/FileManager1",
      "org.freedesktop.FileManager1",
      "ShowItems",
      params,
      nullptr,
      G_DBUS_CALL_FLAGS_NONE,
      3000,
      nullptr,
      &err);
  const bool ok = (reply != nullptr && err == nullptr);
  if (reply != nullptr) {
    g_variant_unref(reply);
  }
  if (err != nullptr) {
    g_error_free(err);
  }
  g_object_unref(bus);
  return ok;
}

}  // namespace

FileResult<std::string> DroppedFileHandles::RegisterDrop(std::string path) {
  if (!HasValidPathChars(path)) {
    return FileResult<std::string>::Err("invalidReference");
  }
  struct stat st{};
  if (::lstat(path.c_str(), &st) != 0) {
    auto mapped = MapPosixFileError(errno);
    return FileResult<std::string>{std::nullopt, std::move(mapped)};
  }
  if (!S_ISREG(st.st_mode)) {
    return FileResult<std::string>::Err("invalidReference");
  }
  std::lock_guard<std::mutex> lock(mutex_);
  const std::string id = "drop-" + std::to_string(next_id_++);
  pending_.emplace(id, std::move(path));
  return FileResult<std::string>::Ok(id);
}

FileResult<std::string> DroppedFileHandles::TakeDrop(std::string_view handle) {
  std::lock_guard<std::mutex> lock(mutex_);
  auto it = pending_.find(std::string(handle));
  if (it == pending_.end()) {
    return FileResult<std::string>::Err("notFound");
  }
  std::string path = std::move(it->second);
  pending_.erase(it);
  return FileResult<std::string>::Ok(std::move(path));
}

void DroppedFileHandles::DiscardDrop(std::string_view handle) {
  std::lock_guard<std::mutex> lock(mutex_);
  pending_.erase(std::string(handle));
}

FileResult<SaveGrantInfo> SaveGrantStore::CreateGrant(std::string target_path) {
  if (!HasValidPathChars(target_path)) {
    return FileResult<SaveGrantInfo>::Err("invalidReference");
  }
  struct stat st{};
  if (::lstat(target_path.c_str(), &st) == 0) {
    return FileResult<SaveGrantInfo>::Err("alreadyExists", PosixError(EEXIST));
  }
  if (errno != ENOENT) {
    auto mapped = MapPosixFileError(errno);
    return FileResult<SaveGrantInfo>{std::nullopt, std::move(mapped)};
  }
  std::string parent = ParentDirectory(target_path);
  std::string name = BaseNamePart(target_path);
  std::optional<FileIdentity> dest_identity;
  if (auto sx = QueryStatx(AT_FDCWD, target_path.c_str(), AT_SYMLINK_NOFOLLOW)) {
    dest_identity = sx->ToFileIdentity();
  }
  std::lock_guard<std::mutex> lock(mutex_);
  const std::string token = "save-" + std::to_string(next_id_++);
  grants_.emplace(token, std::move(target_path));
  return FileResult<SaveGrantInfo>::Ok(SaveGrantInfo{
      token, std::move(name), std::move(parent), std::move(dest_identity)});
}

FileResult<std::string> SaveGrantStore::TakeGrant(std::string_view token) {
  std::lock_guard<std::mutex> lock(mutex_);
  auto it = grants_.find(std::string(token));
  if (it == grants_.end()) {
    return FileResult<std::string>::Err("notFound");
  }
  std::string path = std::move(it->second);
  grants_.erase(it);
  return FileResult<std::string>::Ok(std::move(path));
}

void SaveGrantStore::DiscardGrant(std::string_view token) {
  std::lock_guard<std::mutex> lock(mutex_);
  grants_.erase(std::string(token));
}

FileResult<std::string> ApplicationSupportDirectory() {
  std::string base;
  const char* xdg = ::getenv("XDG_DATA_HOME");
  if (xdg != nullptr && xdg[0] == '/') {
    base = xdg;
  } else {
    auto home = QueryHomeDirectory();
    if (!home.has_value()) {
      return FileResult<std::string>::Err("unavailable");
    }
    base = *home + "/.local/share";
  }
  while (base.size() > 1 && base.back() == '/') {
    base.pop_back();
  }
  return EnsurePrivateDirectory(base + "/keeva");
}

FileResult<std::string> EncodePathReference(std::string_view path) {
  if (!HasValidPathChars(path)) {
    return FileResult<std::string>::Err("invalidReference");
  }
  return FileResult<std::string>::Ok(std::string(path));
}

FileResult<std::string> DecodePathReference(std::string_view reference) {
  if (!HasValidPathChars(reference)) {
    return FileResult<std::string>::Err("invalidReference");
  }
  return FileResult<std::string>::Ok(std::string(reference));
}

FileResult<FileReferenceInfo> DescribePathReference(std::string_view path) {
  if (!HasValidPathChars(path)) {
    return FileResult<FileReferenceInfo>::Err("invalidReference");
  }
  std::string parent = ParentDirectory(path);
  std::string name = BaseNamePart(path);
  std::optional<bool> writable;
  auto parent_fd = OpenParentDirectory(parent);
  if (parent_fd.ok() && HasValidFileName(name)) {
    writable = ProbeWritable(parent_fd.value->fd, name.c_str());
  }
  return FileResult<FileReferenceInfo>::Ok(FileReferenceInfo{
      std::string(path), std::move(name), std::move(parent), writable});
}

FileResult<FileReadInfo> ReadBoundedFile(std::string_view reference, int64_t max_bytes) {
  if (max_bytes < 0) {
    return FileResult<FileReadInfo>::Err("io");
  }
  auto decoded = DecodePathReference(reference);
  if (!decoded.ok()) {
    return FileResult<FileReadInfo>{std::nullopt, decoded.error};
  }
  const std::string& path = *decoded.value;
  UniqueFd fd(::open(path.c_str(), O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW));
  if (!fd.valid()) {
    auto mapped = MapPosixFileError(errno);
    return FileResult<FileReadInfo>{std::nullopt, std::move(mapped)};
  }
  struct stat st{};
  if (::fstat(fd.fd, &st) != 0) {
    auto mapped = MapPosixFileError(errno);
    return FileResult<FileReadInfo>{std::nullopt, std::move(mapped)};
  }
  if (!S_ISREG(st.st_mode)) {
    return FileResult<FileReadInfo>::Err("invalidReference");
  }
  if (st.st_size < 0 || st.st_size > max_bytes) {
    return FileResult<FileReadInfo>::Err("tooLarge");
  }
  const auto id = QueryFdIdentity(fd.fd);
  std::optional<bool> writable;
  auto parent_fd = OpenParentDirectory(ParentDirectory(path));
  const std::string name = BaseNamePart(path);
  if (parent_fd.ok() && HasValidFileName(name)) {
    writable = ProbeWritable(parent_fd.value->fd, name.c_str());
  }

  std::vector<uint8_t> bytes;
  bytes.reserve(static_cast<size_t>(st.st_size));
  std::array<uint8_t, 64 * 1024> chunk{};
  auto wipe_chunk = [&]() { SecureWipeBytes(chunk.data(), chunk.size()); };

  while (true) {
    const int64_t remaining = max_bytes - static_cast<int64_t>(bytes.size());
    const size_t to_read = static_cast<size_t>(
        std::min<int64_t>(remaining + 1, static_cast<int64_t>(chunk.size())));
    const ssize_t n = ::read(fd.fd, chunk.data(), to_read);
    if (n < 0) {
      if (errno == EINTR) {
        continue;
      }
      const int err = errno;
      wipe_chunk();
      SecureWipe(bytes);
      auto mapped = MapPosixFileError(err);
      return FileResult<FileReadInfo>{std::nullopt, std::move(mapped)};
    }
    if (n == 0) {
      break;
    }
    if (n > remaining) {
      wipe_chunk();
      SecureWipe(bytes);
      return FileResult<FileReadInfo>::Err("tooLarge");
    }
    bytes.insert(bytes.end(), chunk.begin(), chunk.begin() + n);
  }
  wipe_chunk();
  return FileResult<FileReadInfo>::Ok(FileReadInfo{
      std::move(bytes),
      id.has_value() ? std::optional<FileIdentity>(id->ToFileIdentity()) : std::nullopt,
      writable});
}

FileResult<FileIdentity> AtomicReplaceFile(
    std::string_view reference, const std::vector<uint8_t>& bytes) {
  auto decoded = DecodePathReference(reference);
  if (!decoded.ok()) {
    return FileResult<FileIdentity>{std::nullopt, decoded.error};
  }
  auto res = PublishFile(*decoded.value, bytes, false);
  if (!res.ok()) {
    return FileResult<FileIdentity>{std::nullopt, res.error};
  }
  return FileResult<FileIdentity>::Ok(std::move(res.value->second));
}

FileResult<CreatedFileInfo> WriteExclusiveNewFile(
    SaveGrantStore& grants, std::string_view token, const std::vector<uint8_t>& bytes) {
  auto taken = grants.TakeGrant(token);
  if (!taken.ok()) {
    return FileResult<CreatedFileInfo>{std::nullopt, taken.error};
  }
  auto res = PublishFile(*taken.value, bytes, true);
  if (!res.ok()) {
    return FileResult<CreatedFileInfo>{std::nullopt, res.error};
  }
  auto ref = DescribePathReference(res.value->first);
  if (!ref.ok()) {
    return FileResult<CreatedFileInfo>::Err("outcomeUncertain");
  }
  return FileResult<CreatedFileInfo>::Ok(
      CreatedFileInfo{std::move(*ref.value), std::move(res.value->second)});
}

FileResult<std::optional<FileReferenceInfo>> PickOpenFileDialog(
    GtkWindow* owner, const std::vector<std::string>& allowed_extensions) {
  GtkFileChooserNative* native = gtk_file_chooser_native_new(
      "Open File", owner, GTK_FILE_CHOOSER_ACTION_OPEN, "_Open", "_Cancel");
  if (native == nullptr) {
    return FileResult<std::optional<FileReferenceInfo>>::Err("unavailable");
  }
  ApplyExtensionFilters(GTK_FILE_CHOOSER(native), allowed_extensions);
  const gint response = gtk_native_dialog_run(GTK_NATIVE_DIALOG(native));
  std::optional<std::string> selected_path;
  if (response == GTK_RESPONSE_ACCEPT) {
    char* filename = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(native));
    if (filename != nullptr) {
      selected_path = filename;
      g_free(filename);
    }
  }
  g_object_unref(native);
  if (!selected_path.has_value()) {
    return FileResult<std::optional<FileReferenceInfo>>::Ok(std::nullopt);
  }
  auto desc = DescribePathReference(*selected_path);
  if (!desc.ok()) {
    return FileResult<std::optional<FileReferenceInfo>>{std::nullopt, desc.error};
  }
  return FileResult<std::optional<FileReferenceInfo>>::Ok(std::move(*desc.value));
}

FileResult<std::optional<SaveGrantInfo>> PickSaveFileDialog(
    GtkWindow* owner, SaveGrantStore& grants, std::string_view suggested_name,
    const std::vector<std::string>& allowed_extensions) {
  GtkFileChooserNative* native = gtk_file_chooser_native_new(
      "Save File", owner, GTK_FILE_CHOOSER_ACTION_SAVE, "_Save", "_Cancel");
  if (native == nullptr) {
    return FileResult<std::optional<SaveGrantInfo>>::Err("unavailable");
  }
  gtk_file_chooser_set_do_overwrite_confirmation(GTK_FILE_CHOOSER(native), FALSE);
  if (!suggested_name.empty()) {
    std::string name(suggested_name);
    gtk_file_chooser_set_current_name(GTK_FILE_CHOOSER(native), name.c_str());
  }
  ApplyExtensionFilters(GTK_FILE_CHOOSER(native), allowed_extensions);
  const gint response = gtk_native_dialog_run(GTK_NATIVE_DIALOG(native));
  std::optional<std::string> selected_path;
  if (response == GTK_RESPONSE_ACCEPT) {
    char* filename = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(native));
    if (filename != nullptr) {
      selected_path = filename;
      g_free(filename);
    }
  }
  g_object_unref(native);
  if (!selected_path.has_value()) {
    return FileResult<std::optional<SaveGrantInfo>>::Ok(std::nullopt);
  }
  auto grant = grants.CreateGrant(std::move(*selected_path));
  if (!grant.ok()) {
    return FileResult<std::optional<SaveGrantInfo>>{std::nullopt, grant.error};
  }
  return FileResult<std::optional<SaveGrantInfo>>::Ok(std::move(*grant.value));
}

FileResult<bool> RevealReferenceInFileManager(std::string_view reference) {
  auto decoded = DecodePathReference(reference);
  if (!decoded.ok()) {
    return FileResult<bool>{std::nullopt, decoded.error};
  }
  auto file_uri = FilePathToUri(*decoded.value);
  if (file_uri.has_value() && RevealViaFileManager1(*file_uri)) {
    return FileResult<bool>::Ok(true);
  }
  const std::string parent = ParentDirectory(*decoded.value);
  auto parent_uri = FilePathToUri(parent);
  if (!parent_uri.has_value()) {
    return FileResult<bool>::Err("failed");
  }
  GError* err = nullptr;
  const gboolean ok = g_app_info_launch_default_for_uri(parent_uri->c_str(), nullptr, &err);
  if (err != nullptr) {
    g_error_free(err);
  }
  return ok == TRUE ? FileResult<bool>::Ok(true) : FileResult<bool>::Err("failed");
}

bool OpenHttpOrHttpsUrl(std::string_view url) {
  if (url.empty() || url.size() > 16 * 1024) {
    return false;
  }
  for (unsigned char ch : url) {
    if (ch <= 0x20 || ch == 0x7F) {
      return false;
    }
  }
  auto has_prefix = [&](std::string_view prefix) {
    if (url.size() <= prefix.size()) return false;
    for (size_t i = 0; i < prefix.size(); ++i) {
      char c = url[i];
      if (c >= 'A' && c <= 'Z') c = static_cast<char>(c + ('a' - 'A'));
      if (c != prefix[i]) return false;
    }
    return true;
  };
  if (!has_prefix("http://") && !has_prefix("https://")) {
    return false;
  }
  std::string owned(url);
  GError* err = nullptr;
  const gboolean ok = g_app_info_launch_default_for_uri(owned.c_str(), nullptr, &err);
  SecureWipe(owned);
  if (err != nullptr) {
    g_error_free(err);
  }
  return ok == TRUE;
}

std::vector<std::string> DroppedRegularFiles(const std::vector<std::string>& paths) {
  std::vector<std::string> out;
  for (const auto& path : paths) {
    if (!HasValidPathChars(path)) {
      continue;
    }
    struct stat st{};
    if (::lstat(path.c_str(), &st) == 0 && S_ISREG(st.st_mode)) {
      out.push_back(path);
    }
  }
  return out;
}

}  // namespace keeva::linux_host
