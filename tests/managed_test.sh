#!/bin/bash
# Managed setup checks the developer tools before installing any packages.
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/home"
printf '%s\n' 'enterprise settings' > "$tmp/home/.zshenv"
printf '%s\n' '#!/bin/sh' 'exit 1' > "$tmp/xcode-select"
for cmd in brew sudo; do
  printf '%s\n' '#!/bin/sh' 'touch "$HOME/unexpected-call"; exit 1' > "$tmp/$cmd"
done
chmod +x "$tmp/xcode-select" "$tmp/brew" "$tmp/sudo"
if HOME="$tmp/home" PATH="$tmp:$PATH" bash "$root/setup.sh" --managed > "$tmp/log" 2>&1; then
  exit 1
fi
grep -q 'Install Xcode Command Line Tools through IT' "$tmp/log"
test ! -e "$tmp/home/unexpected-call"
test "$(cat "$tmp/home/.zshenv")" = 'enterprise settings'

# An installed Workbrew wrapper must not opt ordinary invocations into managed mode.
# Point both fixed brew paths at stubs and stop before either installer can run.
for script in setup bootstrap; do
  sed -e "s|/opt/workbrew/bin/brew|$tmp/workbrew|g" \
      -e "s|/opt/homebrew/bin/brew|$tmp/homebrew|g" \
      "$root/$script.sh" > "$tmp/$script.sh"
done
printf '%s\n' '#!/bin/sh' 'echo "$*" >> "$HOME/workbrew-calls"' 'case "$*" in "bundle list --cask "*) printf "test-cask-one\\ntest-cask-two\\ntest-cask-three\\nghostty\\n" ;; "bundle list --formula "*) echo ripgrep ;; "install --cask "*) cat >/dev/null ;; esac' > "$tmp/workbrew"
printf '%s\n' '#!/bin/sh' 'echo "$*" >> "$HOME/homebrew-calls"' > "$tmp/homebrew"
printf '%s\n' '#!/bin/sh' 'exit 1' > "$tmp/mkdir"
printf '%s\n' '#!/bin/sh' 'exit 1' > "$tmp/git"
printf '%s\n' '#!/bin/sh' 'exit 0' > "$tmp/xcode-select"
chmod +x "$tmp/workbrew" "$tmp/homebrew" "$tmp/mkdir" "$tmp/git"
export HOME="$tmp/home" PATH="$tmp:$PATH" MAC_SETUP_DIR="$tmp/checkout"
if bash "$tmp/setup.sh" > "$tmp/log" 2>&1; then exit 1; fi
grep -q 'Caching sudo' "$tmp/log"
test ! -f "$HOME/workbrew-calls"
if bash "$tmp/bootstrap.sh" > "$tmp/log" 2>&1; then exit 1; fi
grep -qx shellenv "$HOME/homebrew-calls"
/bin/rm "$tmp/mkdir"
ln -s "$root/dotfiles" "$tmp/dotfiles"
ln -s "$root/bin" "$tmp/bin"
ln -s "$root/managed-app.sh" "$tmp/managed-app.sh"
mkdir -p "$HOME/Applications/Ghostty.app/Contents"
touch "$HOME/Applications/Ghostty.app/Contents/Info.plist"
touch "$tmp/custom-Brewfile"
ln -s "$root/managed-apps.tsv" "$tmp/custom-apps.tsv"
mkdir -p "$HOME/.config/mac-setup"
printf '%s\n' test-cask-one atuin > "$HOME/.config/mac-setup/managed-skip.txt"
MAC_SETUP_MANAGED_BREWFILE="$tmp/custom-Brewfile" MAC_SETUP_MANAGED_APPS="$tmp/custom-apps.tsv" bash "$tmp/setup.sh" --managed </dev/null
grep -Fxq "bundle list --cask --file=$tmp/custom-Brewfile" "$HOME/workbrew-calls"
if grep -Fxq "install --formula atuin" "$HOME/workbrew-calls"; then exit 1; fi
grep -Fxq 'install --formula starship' "$HOME/workbrew-calls"
if grep -Fxq "install --cask test-cask-one" "$HOME/workbrew-calls"; then exit 1; fi
grep -Fxq "install --cask test-cask-two" "$HOME/workbrew-calls"
grep -Fxq "install --cask test-cask-three" "$HOME/workbrew-calls"
grep -Fxq "install --formula ripgrep" "$HOME/workbrew-calls"
test -L "$HOME/.zshrc"
test -L "$HOME/.config/starship.toml"
test "$(cat "$HOME/.zshenv")" = 'enterprise settings'
test ! -e "$HOME/.gitconfig"
