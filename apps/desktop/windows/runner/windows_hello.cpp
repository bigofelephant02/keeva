// Windows Hello and Credential Manager transport. Rust owns enrollment policy.
#include "windows_hello.h"

#include <bcrypt.h>
#include <webauthn.h>
#include <wincred.h>
#include <array>
#include <atomic>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <memory>
#include <mutex>
#include <new>
#include <string>

namespace {
constexpr wchar_t kRp[] = L"quick-unlock.keelune.invalid";
constexpr size_t kLocator = 64;
constexpr size_t kOwner = 32;
constexpr ULONG kPayload = 144;
constexpr DWORD kCredentialLimit = 1024;
constexpr int32_t kUnavailable = -25291;
constexpr int32_t kMissing = -25300;
constexpr int32_t kDuplicate = -25299;
constexpr int32_t kCancelled = -128;
constexpr int32_t kFailure = -1;

template <size_t Size>
struct Secret {
  std::array<BYTE, Size> bytes{};
  ~Secret() { SecureZeroMemory(bytes.data(), bytes.size()); }
};

struct WebAuthn {
  HMODULE library = LoadLibraryExW(L"webauthn.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);

  template <typename Fn>
  Fn Get(const char* name) const {
    return library ? reinterpret_cast<Fn>(GetProcAddress(library, name)) : nullptr;
  }

#define KEELUNE_HELLO_API(Name) decltype(&::Name) Name = Get<decltype(&::Name)>(#Name)
  KEELUNE_HELLO_API(WebAuthNGetApiVersionNumber);
  KEELUNE_HELLO_API(WebAuthNIsUserVerifyingPlatformAuthenticatorAvailable);
  KEELUNE_HELLO_API(WebAuthNAuthenticatorMakeCredential);
  KEELUNE_HELLO_API(WebAuthNAuthenticatorGetAssertion);
  KEELUNE_HELLO_API(WebAuthNFreeCredentialAttestation);
  KEELUNE_HELLO_API(WebAuthNFreeAssertion);
  KEELUNE_HELLO_API(WebAuthNGetPlatformCredentialList);
  KEELUNE_HELLO_API(WebAuthNFreePlatformCredentialList);
  KEELUNE_HELLO_API(WebAuthNDeletePlatformCredential);
  KEELUNE_HELLO_API(WebAuthNGetCancellationId);
  KEELUNE_HELLO_API(WebAuthNCancelCurrentOperation);
#undef KEELUNE_HELLO_API

  bool Ready() const {
    return WebAuthNGetApiVersionNumber && WebAuthNGetApiVersionNumber() >= WEBAUTHN_API_VERSION_6 &&
        WebAuthNIsUserVerifyingPlatformAuthenticatorAvailable &&
        WebAuthNAuthenticatorMakeCredential && WebAuthNAuthenticatorGetAssertion &&
        WebAuthNFreeCredentialAttestation && WebAuthNFreeAssertion &&
        WebAuthNGetPlatformCredentialList && WebAuthNFreePlatformCredentialList &&
        WebAuthNDeletePlatformCredential && WebAuthNGetCancellationId &&
        WebAuthNCancelCurrentOperation;
  }
};

const WebAuthn& Api() {
  // Worker callbacks can still be retiring when the window exits. The OS
  // releases this system DLL with the process.
  static const WebAuthn api;
  return api;
}

struct Context {
  explicit Context(HWND parent) : window(parent) {}
  HWND window;
  std::atomic_uint references{1};
};

struct Operation {
  std::mutex mutex;
  GUID active{};
  bool prompting = false;
  std::atomic_bool cancelled{false};
};

class Prompt {
 public:
  explicit Prompt(Operation& operation) : operation_(operation) {
    std::lock_guard<std::mutex> lock(operation_.mutex);
    if (operation_.cancelled.load() || operation_.prompting ||
        Api().WebAuthNGetCancellationId(&id_) != S_OK) return;
    operation_.active = id_;
    operation_.prompting = true;
    armed_ = true;
  }
  ~Prompt() {
    if (!armed_) return;
    std::lock_guard<std::mutex> lock(operation_.mutex);
    operation_.prompting = false;
  }
  GUID* id() { return armed_ ? &id_ : nullptr; }
 private:
  Operation& operation_;
  GUID id_{};
  bool armed_ = false;
};

using Digest = std::array<BYTE, kOwner>;
struct Packet {
  std::array<BYTE, 8> magic{'K', 'L', 'H', 'E', 'L', 'L', 'O', '1'};
  std::array<BYTE, 12> nonce{};
  std::array<BYTE, 16> tag{};
  std::array<BYTE, kPayload> ciphertext{};
};
static_assert(sizeof(Packet) == 8 + 12 + 16 + kPayload);

bool Random(BYTE* bytes, ULONG size) {
  return BCryptGenRandom(nullptr, bytes, size, BCRYPT_USE_SYSTEM_PREFERRED_RNG) == 0;
}

bool Hash(const BYTE* bytes, ULONG size, Digest& hash) {
  BCRYPT_ALG_HANDLE algorithm = nullptr;
  if (BCryptOpenAlgorithmProvider(&algorithm, BCRYPT_SHA256_ALGORITHM, nullptr, 0) != 0)
    return false;
  const auto result = BCryptHash(algorithm, nullptr, 0, const_cast<BYTE*>(bytes), size,
                                 hash.data(), static_cast<ULONG>(hash.size()));
  BCryptCloseAlgorithmProvider(algorithm, 0);
  return result == 0;
}

struct Item {
  std::array<BYTE, kLocator + kOwner> binding{};
  Digest id{};
  std::wstring name;

  bool Set(const BYTE* locator, uint64_t l, const BYTE* owner, uint64_t o) {
    if (!locator || !owner || l != kLocator || o != kOwner) return false;
    std::memcpy(binding.data(), locator, kLocator);
    std::memcpy(binding.data() + kLocator, owner, kOwner);
    if (!Hash(binding.data(), static_cast<ULONG>(binding.size()), id)) return false;
    name = L"Keelune.QuickUnlock.";
    constexpr wchar_t alphabet[] = L"0123456789abcdef";
    for (BYTE byte : id) {
      name.push_back(alphabet[byte >> 4]);
      name.push_back(alphabet[byte & 15]);
    }
    return true;
  }
};

class ItemLock {
 public:
  explicit ItemLock(const Item& item) {
    const std::wstring name = L"Global\\" + item.name;
    handle_ = CreateMutexW(nullptr, FALSE, name.c_str());
    if (handle_) {
      const auto acquired = WaitForSingleObject(handle_, 0);
      locked_ = acquired == WAIT_OBJECT_0 || acquired == WAIT_ABANDONED;
    }
  }
  ~ItemLock() {
    if (locked_) ReleaseMutex(handle_);
    if (handle_) CloseHandle(handle_);
  }
  explicit operator bool() const { return locked_; }
 private:
  HANDLE handle_ = nullptr;
  bool locked_ = false;
};

struct Credential {
  std::array<BYTE, kCredentialLimit> id{};
  DWORD length = 0;
};

bool Same(const BYTE* a, DWORD length, const Credential& exact) {
  return a && length && length == exact.length &&
      std::memcmp(a, exact.id.data(), length) == 0;
}

int32_t FindCredential(const Item& item, Credential& exact) {
  const auto& api = Api();
  if (!api.Ready()) return kUnavailable;
  WEBAUTHN_GET_CREDENTIALS_OPTIONS options{};
  options.dwVersion = WEBAUTHN_GET_CREDENTIALS_OPTIONS_VERSION_1;
  options.pwszRpId = kRp;
  PWEBAUTHN_CREDENTIAL_DETAILS_LIST raw = nullptr;
  const auto status = api.WebAuthNGetPlatformCredentialList(&options, &raw);
  std::unique_ptr<WEBAUTHN_CREDENTIAL_DETAILS_LIST, decltype(&WebAuthNFreePlatformCredentialList)>
      rows(raw, api.WebAuthNFreePlatformCredentialList);
  if (status == NTE_NOT_FOUND) return kMissing;
  if (status != S_OK || !rows || (rows->cCredentialDetails && !rows->ppCredentialDetails))
    return kFailure;
  for (DWORD index = 0; index < rows->cCredentialDetails; ++index) {
    const auto* row = rows->ppCredentialDetails[index];
    if (!row || !row->pUserInformation) continue;
    const auto& user = *row->pUserInformation;
    if (user.cbId != item.id.size() || !user.pbId ||
        std::memcmp(user.pbId, item.id.data(), user.cbId) != 0) continue;
    if (exact.length || row->cbCredentialID == 0 ||
        row->cbCredentialID > exact.id.size() || !row->pbCredentialID ||
        !row->pRpInformation || !row->pRpInformation->pwszId ||
        std::wcscmp(row->pRpInformation->pwszId, kRp) != 0) return kFailure;
    exact.length = row->cbCredentialID;
    std::memcpy(exact.id.data(), row->pbCredentialID, exact.length);
  }
  return exact.length ? 0 : kMissing;
}

bool ClientData(const char* type, char (&wire)[256], WEBAUTHN_CLIENT_DATA& client) {
  Digest challenge{};
  if (!Random(challenge.data(), static_cast<ULONG>(challenge.size()))) return false;
  char nonce[65]{};
  constexpr char alphabet[] = "0123456789abcdef";
  for (size_t index = 0; index < challenge.size(); ++index) {
    nonce[index * 2] = alphabet[challenge[index] >> 4];
    nonce[index * 2 + 1] = alphabet[challenge[index] & 15];
  }
  const int length = std::snprintf(wire, sizeof(wire),
      "{\"type\":\"%s\",\"challenge\":\"%s\",\"origin\":\"https://quick-unlock.keelune.invalid\"}",
      type, nonce);
  if (length <= 0 || length >= static_cast<int>(sizeof(wire))) return false;
  client = {WEBAUTHN_CLIENT_DATA_CURRENT_VERSION, static_cast<DWORD>(length),
            reinterpret_cast<BYTE*>(wire), WEBAUTHN_HASH_ALGORITHM_SHA_256};
  return true;
}

int32_t Status(HRESULT status, const Operation& operation) {
  if (operation.cancelled.load() || status == HRESULT_FROM_WIN32(ERROR_CANCELLED) ||
      status == NTE_USER_CANCELLED) return kCancelled;
  return kFailure;
}

int32_t Create(Context& context, Operation& operation, Item& item, Credential& exact) {
  const auto& api = Api();
  if (!IsWindow(context.window) || !WindowsHelloAvailable()) return kUnavailable;
  if (operation.cancelled.load()) return kCancelled;
  char wire[256]{};
  WEBAUTHN_CLIENT_DATA client{};
  if (!ClientData("webauthn.create", wire, client)) return kFailure;
  WEBAUTHN_RP_ENTITY_INFORMATION rp{WEBAUTHN_RP_ENTITY_INFORMATION_CURRENT_VERSION,
      kRp, L"Keelune", nullptr};
  WEBAUTHN_USER_ENTITY_INFORMATION user{WEBAUTHN_USER_ENTITY_INFORMATION_CURRENT_VERSION,
      static_cast<DWORD>(item.id.size()), item.id.data(), L"Local vault", nullptr, L"Keelune"};
  WEBAUTHN_COSE_CREDENTIAL_PARAMETER algorithm{WEBAUTHN_COSE_CREDENTIAL_PARAMETER_CURRENT_VERSION,
      WEBAUTHN_CREDENTIAL_TYPE_PUBLIC_KEY, WEBAUTHN_COSE_ALGORITHM_ECDSA_P256_WITH_SHA256};
  WEBAUTHN_COSE_CREDENTIAL_PARAMETERS algorithms{1, &algorithm};
  WEBAUTHN_AUTHENTICATOR_MAKE_CREDENTIAL_OPTIONS options{};
  options.dwVersion = WEBAUTHN_AUTHENTICATOR_MAKE_CREDENTIAL_OPTIONS_VERSION_6;
  options.dwTimeoutMilliseconds = 60'000;
  options.dwAuthenticatorAttachment = WEBAUTHN_AUTHENTICATOR_ATTACHMENT_PLATFORM;
  options.bRequireResidentKey = TRUE;
  options.dwUserVerificationRequirement = WEBAUTHN_USER_VERIFICATION_REQUIREMENT_REQUIRED;
  options.dwAttestationConveyancePreference = WEBAUTHN_ATTESTATION_CONVEYANCE_PREFERENCE_NONE;
  Prompt prompt(operation);
  options.pCancellationId = prompt.id();
  if (!options.pCancellationId) return operation.cancelled.load() ? kCancelled : kFailure;
  options.bEnablePrf = TRUE;
  PWEBAUTHN_CREDENTIAL_ATTESTATION raw = nullptr;
  const auto status = api.WebAuthNAuthenticatorMakeCredential(
      context.window, &rp, &user, &algorithms, &client, &options, &raw);
  std::unique_ptr<WEBAUTHN_CREDENTIAL_ATTESTATION, decltype(&WebAuthNFreeCredentialAttestation)>
      created(raw, api.WebAuthNFreeCredentialAttestation);
  if (status != S_OK) return Status(status, operation);
  const auto observed = FindCredential(item, exact);
  if (observed != 0 || !created || !Same(created->pbCredentialId, created->cbCredentialId, exact) ||
      created->dwVersion < WEBAUTHN_CREDENTIAL_ATTESTATION_VERSION_5 || !created->bPrfEnabled)
    return kFailure;
  return operation.cancelled.load() ? kCancelled : 0;
}

int32_t Derive(Context& context, Operation& operation, Item& item,
              Credential& exact, Secret<32>& key) {
  const auto& api = Api();
  if (!IsWindow(context.window) || !WindowsHelloAvailable()) return kUnavailable;
  if (operation.cancelled.load()) return kCancelled;
  char wire[256]{};
  WEBAUTHN_CLIENT_DATA client{};
  if (!ClientData("webauthn.get", wire, client)) return kFailure;
  // The authenticator scopes its PRF to this credential. The stable owner hash
  // additionally gives each enrollment an independent domain-specific salt.
  WEBAUTHN_HMAC_SECRET_SALT salt{static_cast<DWORD>(item.id.size()), item.id.data(), 0, nullptr};
  WEBAUTHN_HMAC_SECRET_SALT_VALUES salts{&salt, 0, nullptr};
  WEBAUTHN_CREDENTIAL allowed{WEBAUTHN_CREDENTIAL_CURRENT_VERSION, exact.length,
      exact.id.data(), WEBAUTHN_CREDENTIAL_TYPE_PUBLIC_KEY};
  WEBAUTHN_AUTHENTICATOR_GET_ASSERTION_OPTIONS options{};
  options.dwVersion = WEBAUTHN_AUTHENTICATOR_GET_ASSERTION_OPTIONS_VERSION_6;
  options.dwTimeoutMilliseconds = 60'000;
  options.CredentialList = {1, &allowed};
  options.dwAuthenticatorAttachment = WEBAUTHN_AUTHENTICATOR_ATTACHMENT_PLATFORM;
  options.dwUserVerificationRequirement = WEBAUTHN_USER_VERIFICATION_REQUIREMENT_REQUIRED;
  Prompt prompt(operation);
  options.pCancellationId = prompt.id();
  if (!options.pCancellationId) return operation.cancelled.load() ? kCancelled : kFailure;
  options.pHmacSecretSaltValues = &salts;
  PWEBAUTHN_ASSERTION raw = nullptr;
  const auto status = api.WebAuthNAuthenticatorGetAssertion(
      context.window, kRp, &client, &options, &raw);
  std::unique_ptr<WEBAUTHN_ASSERTION, decltype(&WebAuthNFreeAssertion)>
      assertion(raw, api.WebAuthNFreeAssertion);
  if (status != S_OK) return Status(status, operation);
  if (!assertion || assertion->dwVersion < WEBAUTHN_ASSERTION_VERSION_4 ||
      !assertion->pHmacSecret) return kFailure;
  auto& secret = *assertion->pHmacSecret;
  if (secret.cbFirst != key.bytes.size() || !secret.pbFirst) return kFailure;
  if (secret.cbSecond || secret.pbSecond) {
    SecureZeroMemory(secret.pbFirst, secret.cbFirst);
    return kFailure;
  }
  const auto flags = assertion->pbAuthenticatorData && assertion->cbAuthenticatorData >= 33
      ? assertion->pbAuthenticatorData[32] : 0;
  // Require user verification and a device-local, non-backup credential.
  Digest rp_hash{};
  constexpr char rp_ascii[] = "quick-unlock.keelune.invalid";
  const bool accepted = (flags & 0x1d) == 0x05 &&
      assertion->dwUsedTransport == WEBAUTHN_CTAP_TRANSPORT_INTERNAL &&
      Hash(reinterpret_cast<const BYTE*>(rp_ascii), static_cast<ULONG>(sizeof(rp_ascii) - 1), rp_hash) &&
      std::memcmp(assertion->pbAuthenticatorData, rp_hash.data(), rp_hash.size()) == 0 &&
      Same(assertion->Credential.pbId, assertion->Credential.cbId, exact);
  if (accepted) std::memcpy(key.bytes.data(), secret.pbFirst, key.bytes.size());
  SecureZeroMemory(secret.pbFirst, secret.cbFirst);
  if (operation.cancelled.load()) return kCancelled;
  return accepted && key.bytes != Digest{} ? 0 : kFailure;
}

bool Crypt(bool encrypt, Secret<32>& secret, Item& item, Packet& packet, BYTE* payload) {
  BCRYPT_ALG_HANDLE algorithm = nullptr;
  if (BCryptOpenAlgorithmProvider(&algorithm, BCRYPT_AES_ALGORITHM, nullptr, 0) != 0)
    return false;
  BCRYPT_KEY_HANDLE key = nullptr;
  const auto mode = reinterpret_cast<const BYTE*>(BCRYPT_CHAIN_MODE_GCM);
  if (BCryptSetProperty(algorithm, BCRYPT_CHAINING_MODE, const_cast<BYTE*>(mode),
                        static_cast<ULONG>(sizeof(BCRYPT_CHAIN_MODE_GCM)), 0) != 0 ||
      BCryptGenerateSymmetricKey(algorithm, &key, nullptr, 0, secret.bytes.data(),
                                 static_cast<ULONG>(secret.bytes.size()), 0) != 0) {
    BCryptCloseAlgorithmProvider(algorithm, 0);
    return false;
  }
  BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO auth;
  BCRYPT_INIT_AUTH_MODE_INFO(auth);
  auth.pbNonce = packet.nonce.data();
  auth.cbNonce = static_cast<ULONG>(packet.nonce.size());
  auth.pbTag = packet.tag.data();
  auth.cbTag = static_cast<ULONG>(packet.tag.size());
  auth.pbAuthData = item.binding.data();
  auth.cbAuthData = static_cast<ULONG>(item.binding.size());
  ULONG written = 0;
  const auto status = encrypt
      ? BCryptEncrypt(key, payload, kPayload, &auth, nullptr, 0, packet.ciphertext.data(),
                      kPayload, &written, 0)
      : BCryptDecrypt(key, packet.ciphertext.data(), kPayload, &auth, nullptr, 0, payload,
                      kPayload, &written, 0);
  BCryptDestroyKey(key);
  BCryptCloseAlgorithmProvider(algorithm, 0);
  return status == 0 && written == kPayload;
}

int32_t LoadPacket(const Item& item, Packet& packet) {
  PCREDENTIALW raw = nullptr;
  if (!CredReadW(item.name.c_str(), CRED_TYPE_GENERIC, 0, &raw))
    return GetLastError() == ERROR_NOT_FOUND ? kMissing : kFailure;
  std::unique_ptr<CREDENTIALW, decltype(&CredFree)> row(raw, CredFree);
  if (row->CredentialBlobSize != sizeof(Packet) || !row->CredentialBlob) return kFailure;
  const Packet expected{};
  std::memcpy(&packet, row->CredentialBlob, sizeof(packet));
  return packet.magic == expected.magic ? 0 : kFailure;
}

void Retain(void* raw) { static_cast<Context*>(raw)->references.fetch_add(1); }
void Release(void* raw) {
  auto* context = static_cast<Context*>(raw);
  if (context->references.fetch_sub(1) == 1) delete context;
}
void* Start(void*) {
  return new (std::nothrow) Operation;
}
void Cancel(void*, void* raw) {
  auto& operation = *static_cast<Operation*>(raw);
  GUID pending{};
  {
    std::lock_guard<std::mutex> lock(operation.mutex);
    operation.cancelled.store(true);
    if (!operation.prompting) return;
    pending = operation.active;
  }
  Api().WebAuthNCancelCurrentOperation(&pending);
}
void End(void*, void* raw) { delete static_cast<Operation*>(raw); }

int32_t Add(void* context, void* operation, const BYTE* locator, uint64_t l,
            const BYTE* owner, uint64_t o, const BYTE* data, uint64_t size) {
  Item item;
  if (!data || size != kPayload || !item.Set(locator, l, owner, o)) return kFailure;
  const ItemLock lock(item);
  if (!lock) return kUnavailable;
  Packet packet;
  const auto existing = LoadPacket(item, packet);
  if (existing == 0) return kDuplicate;
  if (existing != kMissing) return existing;
  Credential credential;
  const auto lookup = FindCredential(item, credential);
  if (lookup == 0) return kDuplicate;
  if (lookup != kMissing) return lookup;
  auto& op = *static_cast<Operation*>(operation);
  auto& ctx = *static_cast<Context*>(context);
  const auto created = Create(ctx, op, item, credential);
  if (created != 0) return created;
  Secret<32> key;
  const auto derived = Derive(ctx, op, item, credential, key);
  if (derived != 0) return derived;
  if (!Random(packet.nonce.data(), static_cast<ULONG>(packet.nonce.size())) ||
      !Crypt(true, key, item, packet, const_cast<BYTE*>(data))) return kFailure;
  if (op.cancelled.load()) return kCancelled;
  CREDENTIALW row{};
  row.Type = CRED_TYPE_GENERIC;
  row.TargetName = item.name.data();
  row.CredentialBlobSize = static_cast<DWORD>(sizeof(packet));
  row.CredentialBlob = reinterpret_cast<BYTE*>(&packet);
  row.Persist = CRED_PERSIST_LOCAL_MACHINE;
  return CredWriteW(&row, 0) ? 0 : kFailure;
}

int32_t Read(void* context, void* operation, const BYTE* locator, uint64_t l,
             const BYTE* owner, uint64_t o, void* delivery, KlQuickBorrowVisitor visit) {
  Item item;
  if (!visit || !item.Set(locator, l, owner, o)) return kFailure;
  const ItemLock lock(item);
  if (!lock) return kUnavailable;
  Packet packet;
  const auto loaded = LoadPacket(item, packet);
  if (loaded != 0) return loaded;
  Credential credential;
  const auto lookup = FindCredential(item, credential);
  if (lookup != 0) return lookup;
  auto& op = *static_cast<Operation*>(operation);
  Secret<32> key;
  const auto result = Derive(*static_cast<Context*>(context), op, item, credential, key);
  if (result != 0) return result;
  Secret<kPayload> value;
  if (!Crypt(false, key, item, packet, value.bytes.data())) return kFailure;
  if (op.cancelled.load()) return kCancelled;
  visit(delivery, value.bytes.data(), value.bytes.size());
  return 0;
}

int32_t DeleteOwned(void*, const BYTE* locator, uint64_t l, const BYTE* owner, uint64_t o) {
  Item item;
  if (!item.Set(locator, l, owner, o)) return kFailure;
  const ItemLock lock(item);
  if (!lock) return kUnavailable;
  Credential credential;
  const auto lookup = FindCredential(item, credential);
  if (lookup != 0 && lookup != kMissing) return lookup;
  // Both objects are addressed by immutable owner-specific identities.
  // WebAuthn deletes that OS-generated credential ID, even if a new enrollment
  // appears after enumeration. Credential Manager deletes the name that commits
  // the full locator and ownership hash, never a locator-only slot.
  if (lookup == 0) {
    const auto deleted = Api().WebAuthNDeletePlatformCredential(credential.length, credential.id.data());
    if (deleted != S_OK && deleted != NTE_NOT_FOUND) return kFailure;
  }
  if (!CredDeleteW(item.name.c_str(), CRED_TYPE_GENERIC, 0))
    return GetLastError() == ERROR_NOT_FOUND ? (lookup == 0 ? 0 : kMissing) : kFailure;
  return 0;
}
}  // namespace

bool WindowsHelloAvailable() {
  const auto& api = Api();
  BOOL available = FALSE;
  return api.Ready() &&
      api.WebAuthNIsUserVerifyingPlatformAuthenticatorAvailable(&available) == S_OK &&
      available;
}

bool CreateWindowsHelloCallbacks(HWND owner, KlProtectedKeychainCallbacks* callbacks) {
  if (!callbacks) return false;
  auto* context = new (std::nothrow) Context(owner);
  if (!context) return false;
  *callbacks = {1, 0, context, Retain, Release, Start, Cancel, End, Add, Read, DeleteOwned};
  return true;
}
