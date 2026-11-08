#include "directory_grant.h"

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

DirectoryGrant::DirectoryGrant(int descriptor, const char* path)
    : descriptor_(descriptor), path_(path) {}

DirectoryGrant::~DirectoryGrant() { close(descriptor_); }

DirectoryGrant* DirectoryGrant::Open(const char* path) {
  if (path == nullptr) return nullptr;
  const int descriptor = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (descriptor < 0) return nullptr;
  return new DirectoryGrant(descriptor, path);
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
      stat(path_.c_str(), &selected) != 0 || !S_ISDIR(selected.st_mode) ||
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
