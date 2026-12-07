#!/bin/bash
# Install one signed, drag-and-drop app from its verified Workbrew disk image.
set -eu
brew_cmd=$1
token=$2
app=$3
case "$app" in
  */*|.*|'') echo "Invalid app bundle name: $app" >&2; exit 1 ;;
  *.app) ;;
  *) echo "Expected an .app bundle name: $app" >&2; exit 1 ;;
esac
apps="$HOME/Applications"
for existing in "/Applications/$app" "$apps/$app"; do
  if [ -f "$existing/Contents/Info.plist" ]; then
    echo "Using installed $existing"
    exit 0
  fi
done
"$brew_cmd" fetch --cask "$token"
dmg="$("$brew_cmd" --cache --cask "$token")"
[ -f "$dmg" ] && [[ "$dmg" == *.dmg ]] || { echo "Missing disk image for $token" >&2; exit 1; }
mkdir -p "$apps"
stage="$(mktemp -d "$apps/.mac-setup.XXXXXX")"
mount="$stage/image"
mounted=0
cleanup() {
  if [ "$mounted" = 1 ]; then hdiutil detach "$mount" -quiet || return; fi
  rm -rf "$stage"
}
trap cleanup EXIT
mkdir "$mount"
hdiutil attach "$dmg" -readonly -nobrowse -quiet -mountpoint "$mount"
mounted=1
ditto "$mount/$app" "$stage/$app"
codesign --verify --deep --strict "$stage/$app"
spctl --assess --type execute "$stage/$app"
# rename(2) fails if an existing non-empty app bundle appeared during the copy.
python3 -c 'import os, sys; os.rename(sys.argv[1], sys.argv[2])' "$stage/$app" "$apps/$app"
echo "Installed $apps/$app"
