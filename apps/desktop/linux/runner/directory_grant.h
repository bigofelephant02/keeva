#ifndef KEELUNE_DIRECTORY_GRANT_H_
#define KEELUNE_DIRECTORY_GRANT_H_

#include <atomic>
#include <mutex>
#include <string>

#include "keeplune.h"

// Owns an OS directory descriptor. Rust owns the corresponding registration
// and may borrow the descriptor only within its synchronous scope callback.
class DirectoryGrant {
 public:
  static DirectoryGrant* Open(const char* path);
  static DirectoryGrant* OpenCanonical(const char* path);
  static DirectoryGrant* OpenPrivate(const char* path, bool* missing = nullptr);
  static void Retain(void* context);
  static void Release(void* context);

  KlOutputScopePort OutputPort();
  uint32_t WithRestoreScope(DirectoryGrant& recovery,
                            KlRestoreScopeAction action, void* data);
  void Revoke();

 private:
  DirectoryGrant(int descriptor, const char* path, bool require_private,
                 bool require_canonical = false);
  ~DirectoryGrant();

  KlLocalScope Scope();
  uint32_t CheckIdentity() const;
  static uint32_t Check(void* context);
  static uint32_t Publish(void* context, KlLocalAction action, void* data);
  static uint32_t BorrowOutput(void* context, KlOutputScopeAction action,
                               void* data);

  const int descriptor_;
  const std::string path_;
  const bool require_private_;
  const bool require_canonical_;
  std::atomic_uint references_{1};
  std::mutex mutex_;
  bool revoked_ = false;
};

// Owns one reference to each directory, transferred by the caller.
struct DocumentDirectoryScopes {
  DirectoryGrant* vault;
  DirectoryGrant* recovery;
  DirectoryGrant* backup = nullptr;
  DirectoryGrant* (*open_backup)() = nullptr;
  std::once_flag backup_opened;
  std::atomic_uint references{1};

  ~DocumentDirectoryScopes();
  static void Retain(void* context);
  static void Release(void* context);
  KlRestoreScopePort Port();
  KlSaveScopePort SavePort();
};

#endif  // KEELUNE_DIRECTORY_GRANT_H_
