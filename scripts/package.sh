#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
identity="$(security find-identity -v -p codesigning |
  awk -F '"' '$2 == "MenuBar Local Dev" && !found { split($1, fields, " "); print fields[2]; found=1 }')"
if [[ -z "$identity" ]]; then
  printf 'No valid MenuBar Local Dev signing identity. Existing bundle left untouched.\n' >&2
  exit 1
fi
case "${CODESIGN_IDENTITY:-}" in
  ""|"MenuBar Local Dev"|"$identity") ;;
  *) printf 'This build requires the MenuBar Local Dev identity.\n' >&2; exit 1 ;;
esac
swift build -c release
bin="$(swift build -c release --show-bin-path)/MenuBar"
# Keep both staged artifacts on the destination filesystem for atomic renames.
mkdir -p "$PWD/dist"
stage="$(mktemp -d "$PWD/dist/.package.XXXXXXXX")"
mountpoint="$stage/mount"
cleanup() {
  local status=$?
  trap '' HUP INT TERM
  # An interrupted attach can leave a live volume even if the command failed.
  if [[ -d "$mountpoint" && "$(stat -f %d "$mountpoint")" != "$(stat -f %d "$stage")" ]]; then
    hdiutil detach -quiet "$mountpoint" || hdiutil detach -quiet -force "$mountpoint" || {
      printf 'Could not detach %s. Leaving staging directory intact.\n' "$mountpoint" >&2
      exit 1
    }
  fi
  rm -rf "$stage"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

app="$stage/MenuBar.app"
plist="$app/Contents/Info.plist"
mkdir -p "$app/Contents/"{MacOS,Resources}
install -m 755 "$bin" "$app/Contents/MacOS/MenuBar"
install -m 644 Resources/Info.plist "$plist"
install -m 644 Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"

plutil -lint "$plist"
test "$(plutil -extract CFBundleExecutable raw "$plist")" = MenuBar
test "$(plutil -extract LSUIElement raw "$plist")" = true
test "$(plutil -extract CFBundleIconFile raw "$plist")" = AppIcon.icns
cmp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
test -x "$app/Contents/MacOS/MenuBar"
codesign --force --sign "$identity" --timestamp=none "$app"
verify_app() {
  codesign --verify --deep --strict --verbose=2 "$1"
  codesign -dvv "$1" 2>&1 | grep -Fx 'Authority=MenuBar Local Dev'
}
verify_app "$app"

payload="$stage/payload"
image="$stage/MenuBar.dmg"
destination="$PWD/dist/MenuBar.dmg"
test ! -d "$destination"
mkdir "$payload" "$mountpoint"
ditto "$app" "$payload/MenuBar.app"
ln -s /Applications "$payload/Applications"
hdiutil create -quiet -srcfolder "$payload" -volname MenuBar -fs HFS+ -format UDZO "$image"
hdiutil verify -quiet "$image"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$mountpoint" "$image"
verify_app "$mountpoint/MenuBar.app"
cmp "$app/Contents/MacOS/MenuBar" "$mountpoint/MenuBar.app/Contents/MacOS/MenuBar"
test -L "$mountpoint/Applications"
test "$(readlink "$mountpoint/Applications")" = /Applications
hdiutil detach -quiet "$mountpoint"

# Publish only after the image and its mounted contents have passed verification.
target="$PWD/dist/MenuBar.app"
if [[ -e "$target" ]]; then
  # A single filesystem operation replaces the complete, verified bundle.
  swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" -e '
    import Darwin
    let paths = CommandLine.arguments
    guard renamex_np(paths[1], paths[2], UInt32(RENAME_SWAP)) == 0 else {
      perror("Cannot exchange application bundles")
      exit(1)
    }
  ' "$app" "$target"
else
  mv "$app" "$target"
fi
mv -f "$image" "$destination"
app="$target"
touch "$app"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
if test -x "$lsregister"; then
  "$lsregister" -f "$app" || printf 'LaunchServices could not refresh the app registration.\n' >&2
fi
printf 'Packaged %s\n' "$app" "$destination"
