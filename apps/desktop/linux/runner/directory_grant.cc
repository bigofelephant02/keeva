#include "directory_grant.h"

#include <cerrno>
#include <cstdlib>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

namespace {

bool IsPrivate(const struct stat& info) {
  return info.st_uid == geteuid() && (info.st_mode & 0777) == 0700;
}

bool IsCanonical(const std::string& path) {
  char* resolved = realpath(path.c_str(), nullptr);
  const bool matches = resolved != nullptr && path == resolved;
  free(resolved);
  return matches;
}

}  // namespace

DirectoryGrant::DirectoryGrant(int descriptor, const char* path,
                               bool require_private, bool require_canonical)
    : descriptor_(descriptor), path_(path), require_private_(require_private),
      require_canonical_(require_canonical) {}

DirectoryGrant::~DirectoryGrant() { close(descriptor_); }

DirectoryGrant* DirectoryGrant::Open(const char* path) {
  if (path == nullptr) return nullptr;
  const int descriptor = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (descriptor < 0) return nullptr;
  return new DirectoryGrant(descriptor, path, false);
}

DirectoryGrant* DirectoryGrant::OpenCanonical(const char* path) {
  if (path == nullptr) return nullptr;
  const int descriptor = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
  if (descriptor < 0) return nullptr;
  auto* grant = new DirectoryGrant(descriptor, path, false, true);
  if (Check(grant) == KL_OK) return grant;
  Release(grant);
  return nullptr;
}

DirectoryGrant* DirectoryGrant::OpenPrivate(const char* path, bool* missing) {
  if (missing != nullptr) *missing = false;
  if (path == nullptr) return nullptr;
  const int descriptor = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
  if (descriptor < 0) {
    if (missing != nullptr) *missing = errno == ENOENT;
    return nullptr;
  }
  struct stat info {};
  if (fstat(descriptor, &info) != 0 || !IsPrivate(info)) {
    close(descriptor);
    return nullptr;
  }
  return new DirectoryGrant(descriptor, path, true);
}

void DirectoryGrant::Retain(void* context) {
  ++static_cast<DirectoryGrant*>(context)->references_;
}

void DirectoryGrant::Release(void* context) {
  auto* grant = static_cast<DirectoryGrant*>(context);
  if (--grant->references_ == 0) delete grant;
}

void DirectoryGrant::Revoke() {
  const std::lock_guard<std::mutex> lock(mutex_);
  revoked_ = true;
}

uint32_t DirectoryGrant::CheckIdentity() const {
  struct stat opened {}, selected {};
  if (revoked_ || fstat(descriptor_, &opened) != 0 ||
      (require_canonical_ && !IsCanonical(path_)) ||
      (require_private_ || require_canonical_
           ? lstat(path_.c_str(), &selected)
           : stat(path_.c_str(), &selected)) != 0 ||
      !S_ISDIR(selected.st_mode) ||
      (require_private_ && !IsPrivate(selected)) ||
      opened.st_dev != selected.st_dev || opened.st_ino != selected.st_ino) {
    return KL_STALE_EPOCH;
  }
  return KL_OK;
}

uint32_t DirectoryGrant::Check(void* context) {
  auto* grant = static_cast<DirectoryGrant*>(context);
  const std::lock_guard<std::mutex> lock(grant->mutex_);
  return grant->CheckIdentity();
}

uint32_t DirectoryGrant::Publish(void* context, KlLocalAction action,
                                 void* data) {
  auto* grant = static_cast<DirectoryGrant*>(context);
  const std::lock_guard<std::mutex> lock(grant->mutex_);
  const auto status = grant->CheckIdentity();
  return status == KL_OK ? action(data) : status;
}

uint32_t DirectoryGrant::BorrowOutput(void* context, KlOutputScopeAction action,
                                      void* data) {
  auto* grant = static_cast<DirectoryGrant*>(context);
  const auto status = Check(grant);
  if (status != KL_OK) return status;
  const auto result = action(data, grant->Scope());
  return result == KL_OK ? Check(grant) : result;
}

KlOutputScopePort DirectoryGrant::OutputPort() {
  return {1, 0, this, Retain, Release, BorrowOutput};
}


KlLocalScope DirectoryGrant::Scope() {
  return {descriptor_, 0, {this, Check, Publish, nullptr}};
}

uint32_t DirectoryGrant::WithRestoreScope(DirectoryGrant& recovery,
                                          KlRestoreScopeAction action,
                                          void* data) {
  if (Check(this) != KL_OK || Check(&recovery) != KL_OK) return KL_STALE_EPOCH;
  const auto result = action(data, Scope(), recovery.Scope());
  if (result != KL_OK) return result;
  return Check(this) == KL_OK && Check(&recovery) == KL_OK
      ? KL_OK : KL_STALE_EPOCH;
}

DocumentDirectoryScopes::~DocumentDirectoryScopes() {
  DirectoryGrant::Release(vault);
  DirectoryGrant::Release(recovery);
  if (backup != nullptr) DirectoryGrant::Release(backup);
}

void DocumentDirectoryScopes::Retain(void* raw) {
  ++static_cast<DocumentDirectoryScopes*>(raw)->references;
}

void DocumentDirectoryScopes::Release(void* raw) {
  auto* scopes = static_cast<DocumentDirectoryScopes*>(raw);
  if (--scopes->references == 0) delete scopes;
}

KlRestoreScopePort DocumentDirectoryScopes::Port() {
  return {1, 0, this, Retain, Release,
    [](void* raw, KlRestoreScopeAction action, void* data) {
      auto* scopes = static_cast<DocumentDirectoryScopes*>(raw);
      return scopes->vault->WithRestoreScope(*scopes->recovery, action, data);
    }};
}

KlSaveScopePort DocumentDirectoryScopes::SavePort() {
  return {2, 0, this, Retain, Release,
    [](void* raw, uint32_t requested, KlSaveScopeAction action, void* data) -> uint32_t {
      constexpr uint32_t required = KL_SAVE_SCOPE_VAULT | KL_SAVE_SCOPE_RECOVERY;
      constexpr uint32_t all = required | KL_SAVE_SCOPE_BACKUP;
      if (requested != required && requested != all) return KL_INVALID_ARGUMENT;
      auto* scopes = static_cast<DocumentDirectoryScopes*>(raw);
      const bool use_backup = requested == all;
      if (use_backup) {
        std::call_once(scopes->backup_opened, [scopes] {
          if (scopes->open_backup != nullptr) {
            scopes->backup = scopes->open_backup();
          }
        });
        if (scopes->backup == nullptr) return KL_BACKUP_FAILED;
      }

      struct Call {
        KlSaveScopeAction action;
        void* data;
        DirectoryGrant* backup;
      } call{action, data, use_backup ? scopes->backup : nullptr};
      return scopes->vault->WithRestoreScope(*scopes->recovery,
        [](void* raw_call, KlLocalScope vault, KlLocalScope recovery) -> uint32_t {
          auto* call = static_cast<Call*>(raw_call);
          if (call->backup == nullptr) {
            return call->action(call->data, vault, recovery, {-1, 0, {}});
          }
          struct BackupCall {
            Call* save;
            KlLocalScope vault;
            KlLocalScope recovery;
            bool entered = false;
          } backup_call{call, vault, recovery};
          const auto port = call->backup->OutputPort();
          const auto status = port.with_scope(port.context,
            [](void* raw_backup, KlLocalScope backup) {
              auto* call = static_cast<BackupCall*>(raw_backup);
              call->entered = true;
              return call->save->action(call->save->data, call->vault,
                                        call->recovery, backup);
            }, &backup_call);
          return backup_call.entered ? status : static_cast<uint32_t>(KL_BACKUP_FAILED);
        }, &call);
    }};
}
