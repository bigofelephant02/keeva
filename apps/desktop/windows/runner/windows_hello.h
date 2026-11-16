#ifndef KEELUNE_WINDOWS_HELLO_H_
#define KEELUNE_WINDOWS_HELLO_H_

#include <windows.h>
#include "../../../../crates/vault_native/include/keeplune.h"

bool WindowsHelloAvailable();
// Takes one initial context reference. The caller releases it after registration.
bool CreateWindowsHelloCallbacks(HWND owner, KlProtectedKeychainCallbacks* callbacks);

#endif
