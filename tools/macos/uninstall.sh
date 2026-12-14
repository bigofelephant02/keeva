#!/bin/sh
# Remove only the system installation. The user's vaults and settings stay in place.
set -eu
if [ "$(id -u)" != 0 ]; then
    echo 'System uninstall requires administrator privileges.' >&2
    exit 1
fi
app='/Applications/Keeva.app'
manifest='/Library/Google/Chrome/NativeMessagingHosts/tech.taicheng.keeva.json'
receipt='tech.taicheng.keeva.installer'
if [ -L "$app" ]; then
    echo 'Refusing to remove an application symlink.' >&2
    exit 1
fi
if [ -e "$app" ]; then
    identifier=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")
    if [ "$identifier" != 'tech.taicheng.keeva' ]; then
        echo 'Another application occupies /Applications/Keeva.app.' >&2
        exit 1
    fi
fi
manifest_parent=${manifest%/*}
while [ -n "$manifest_parent" ] && [ "$manifest_parent" != / ]; do
    if [ -L "$manifest_parent" ]; then
        echo 'Refusing to remove a manifest through a directory symlink.' >&2
        exit 1
    fi
    manifest_parent=${manifest_parent%/*}
done
if [ -f "$manifest" ] && [ ! -L "$manifest" ]; then
    name=$(/usr/bin/plutil -extract name raw -expect string -o - "$manifest" 2>/dev/null) || name=''
    helper=$(/usr/bin/plutil -extract path raw -expect string -o - "$manifest" 2>/dev/null) || helper=''
    if [ "$name" = 'tech.taicheng.keeva' ] && [ "$helper" = "$app/Contents/Helpers/KeevaNativeMessagingHost" ]; then
        /bin/rm -f "$manifest"
    fi
fi
/bin/rm -rf "$app"
if /usr/sbin/pkgutil --pkg-info "$receipt" >/dev/null 2>&1; then
    /usr/sbin/pkgutil --forget "$receipt"
fi
