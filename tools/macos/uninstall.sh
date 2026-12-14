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
/bin/rm -f "$manifest"
/bin/rm -rf "$app"
if /usr/sbin/pkgutil --pkg-info "$receipt" >/dev/null 2>&1; then
    /usr/sbin/pkgutil --forget "$receipt"
fi
