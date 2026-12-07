#!/bin/bash
# ~/mac-setup/preflight.sh — what will setup.sh run into on THIS Mac?
#
#   bash preflight.sh
#
# Read-only: no sudo, installs nothing, changes nothing. It probes the things
# setup.sh assumes (admin rights, a Homebrew you own, open internet, dotfiles it
# may replace) and writes the answers to preflight.log next to this script
# (*.log is gitignored). Written for a managed/corporate Mac, harmless anywhere.
#
# Values that can carry credentials (proxy URLs, package indexes, git config)
# are masked or reported by key name only. Runs under macOS's stock bash 3.2.
set -u
umask 077

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG="$DIR/preflight.log"

section() { printf "\n## %s\n" "$*"; }
kv()      { printf "%-34s %s\n" "$1" "$2"; }
have()    { command -v "$1" >/dev/null 2>&1; }
yn()      { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }

main() {
  echo "mac-setup preflight — $(date '+%Y-%m-%d %H:%M:%S %Z')"

  # ---------------------------------------------------------------------------
  section "System"
  kv "macOS"        "$(sw_vers -productVersion 2>/dev/null) ($(sw_vers -buildVersion 2>/dev/null))"
  kv "arch"         "$(uname -m)"
  kv "user"         "$(id -un)"
  kv "login shell"  "${SHELL:-?}"
  kv "bash here"    "$BASH_VERSION"
  kv "xcode CLT"    "$(xcode-select -p 2>/dev/null || echo MISSING)"

  # ---------------------------------------------------------------------------
  section "Privileges (setup.sh wants sudo for Nix + security.sh)"
  if id -Gn 2>/dev/null | tr ' ' '\n' | grep -qx admin; then
    kv "in admin group" "yes"
  else
    kv "in admin group" "NO — use --managed or --user-only"
  fi
  # -n never prompts: this only reports whether a ticket is already cached.
  kv "sudo ticket cached" "$(yn sudo -n true)"
  kv "sudo_local (Touch ID)" "$([ -f /etc/pam.d/sudo_local ] && echo present || echo absent)"

  # ---------------------------------------------------------------------------
  section "Device management"
  profiles status -type enrollment 2>&1 | sed 's/^/  /'
  for a in "Self Service+.app" "Self Service.app" "Workbrew.app" "Zscaler/Zscaler.app" \
           "Falcon.app" "F5 Access.app" "BIG-IP Edge Client.app" "Company Portal.app" \
           "Microsoft Defender.app" "Netskope Client.app"; do
    [ -d "/Applications/$a" ] && kv "found" "/Applications/$a"
  done
  [ -x /usr/local/bin/jamf ] && kv "found" "/usr/local/bin/jamf"
  echo "managed preference domains (settings MDM owns — setup must not fight these):"
  ls "/Library/Managed Preferences" 2>/dev/null | grep -iE 'softwareupdate|firewall|alf|security|loginwindow|homebrew|workbrew|zscaler|commerce' | sed 's/^/  /'

  # ---------------------------------------------------------------------------
  section "Security baseline (what security.sh would try to change)"
  kv "FileVault"     "$(fdesetup status 2>&1 | head -1)"
  kv "Gatekeeper"    "$(spctl --status 2>&1 | head -1)"
  kv "SIP"           "$(csrutil status 2>&1 | head -1)"
  FW=/usr/libexec/ApplicationFirewall/socketfilterfw
  kv "firewall"      "$($FW --getglobalstate 2>&1 | head -1)"
  kv "stealth"       "$($FW --getstealthmode 2>&1 | head -1)"
  kv "update check"  "$(softwareupdate --schedule 2>&1 | head -1)"

  # ---------------------------------------------------------------------------
  section "Homebrew (setup.sh hardcodes /opt/homebrew/bin/brew)"
  kv "brew on PATH"  "$(command -v brew 2>/dev/null || echo no)"
  for p in /opt/homebrew/bin/brew /opt/workbrew/bin/brew /usr/local/bin/brew; do
    [ -e "$p" ] && kv "exists" "$p$([ -L "$p" ] && printf ' -> %s' "$(readlink "$p")")"
  done
  if [ -d /opt/homebrew ]; then
    kv "/opt/homebrew owner"    "$(stat -f '%Su:%Sg' /opt/homebrew 2>/dev/null)"
    kv "/opt/homebrew writable" "$([ -w /opt/homebrew ] && echo yes || echo 'NO (managed — installs go through the wrapper)')"
  else
    kv "/opt/homebrew" "missing"
  fi
  if have brew; then
    export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ENV_HINTS=1
    kv "brew --version" "$(brew --version 2>&1 | head -1)"
    kv "brew --prefix"  "$(brew --prefix 2>&1 | head -1)"
    kv "workbrew"       "$(brew --version 2>&1 | grep -i workbrew | head -1 || true)"
    echo "taps:";  brew tap 2>&1 | sed 's/^/  /'
    echo "installed formulae: $(brew list --formula 2>/dev/null | wc -l | tr -d ' ')   casks: $(brew list --cask 2>/dev/null | wc -l | tr -d ' ')"
    echo "Brewfile dependencies:"
    kv "bundle check passed" "$(yn brew bundle check --file="$DIR/Brewfile" --no-upgrade)"
  fi

  # ---------------------------------------------------------------------------
  section "Proxy / TLS interception"
  for v in http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY no_proxy NO_PROXY; do
    eval "val=\${$v:-}"
    [ -n "$val" ] && kv "$v" "set"
  done
  for v in SSL_CERT_FILE CURL_CA_BUNDLE REQUESTS_CA_BUNDLE NODE_EXTRA_CA_CERTS GIT_SSL_CAINFO \
           PIP_CERT UV_NATIVE_TLS CARGO_HTTP_CAINFO AWS_CA_BUNDLE CLOUDSDK_CORE_CUSTOM_CA_CERTS_FILE; do
    eval "val=\${$v:-}"
    [ -n "$val" ] && kv "$v" "set"
  done
  echo "system proxy (scutil --proxy):"
  scutil --proxy 2>/dev/null | grep -E 'Enable : [01]$' | sed 's/^/  /'
  # Who signed github.com's certificate? A corporate CA here means every
  # curl|bash installer, mise, cargo and go needs that CA or it fails TLS.
  kv "github.com cert issuer" "$(curl -sv --max-time 10 -o /dev/null https://github.com 2>&1 | grep -i 'issuer:' | head -1 | sed 's/^[* ]*//')"

  # ---------------------------------------------------------------------------
  section "Network reachability (every host setup.sh downloads from)"
  printf "%-6s %-5s %s\n" "http" "curl" "url   (curl 60 = untrusted cert, 6 = DNS, 7/28 = blocked/timeout)"
  for u in \
    https://github.com \
    https://api.github.com \
    https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh \
    https://objects.githubusercontent.com \
    https://ghcr.io/v2/ \
    https://formulae.brew.sh/api/formula.jws.json \
    https://claude.ai/install.sh \
    https://mise.jdx.dev \
    https://mise-versions.jdx.dev \
    https://nodejs.org/dist/index.json \
    https://proxy.golang.org \
    https://go.dev/dl/?mode=json \
    https://static.rust-lang.org/dist/channel-rust-stable.toml \
    https://index.crates.io/config.json \
    https://registry.npmjs.org/ \
    https://pypi.org/simple/pip/ \
    https://install.determinate.systems/nix \
    https://releases.herdr.dev/app/install.sh \
    https://pkgs.tailscale.com \
    https://api.cloudflare.com \
    https://setapp.com ; do
    code="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 12 -L "$u" 2>/dev/null)"; rc=$?
    printf "%-6s %-5s %s\n" "${code:-000}" "$rc" "$u"
  done
  # dotfiles and plugins assume git over SSH works; corporate networks often drop 22.
  kv "ssh github.com:22"      "$(yn nc -z -G 5 github.com 22)"
  kv "ssh ssh.github.com:443" "$(yn nc -z -G 5 ssh.github.com 443)"

  # ---------------------------------------------------------------------------
  section "Dotfiles setup.sh would replace with symlinks (real files get moved to .bak-<stamp>)"
  for f in .zshenv .zprofile .zshrc .gitconfig .zsh_plugins.txt .hushlogin \
           .config/starship.toml .config/ghostty/config .config/zsh/shortcuts.zsh \
           .config/git/identity .npmrc .config/pip/pip.conf .pip/pip.conf .config/uv/uv.toml \
           .config/mise/config.toml .ssh/config; do
    p="$HOME/$f"
    if [ -L "$p" ]; then
      kv "~/$f" "symlink -> $(readlink "$p")"
    elif [ -f "$p" ]; then
      # Count, never print: these lines are where proxy/cert/registry settings
      # (and sometimes tokens) live. A non-zero count = corporate config that a
      # blind replace would silently drop.
      corp="$(grep -ciE 'proxy|zscaler|jfrog|artifactory|ca[-_]?(cert|bundle|file)|sslcainfo|cafile' "$p" 2>/dev/null)"
      kv "~/$f" "real file, $(wc -l < "$p" | tr -d ' ') lines, $corp corporate-looking line(s)"
    else
      kv "~/$f" "absent"
    fi
  done
  echo "ssh public keys: $(ls "$HOME"/.ssh/*.pub 2>/dev/null | xargs -n1 basename 2>/dev/null | tr '\n' ' ')"

  # ---------------------------------------------------------------------------
  section "Tools already present"
  for t in git gh mise node npm pnpm bun python3 pip3 uv go cargo rustup nix claude codex \
           docker orb kubectl gcloud aws az cloudflared tailscale nvim code cursor zed jq; do
    if have "$t"; then kv "$t" "$(command -v "$t")"; else kv "$t" "-"; fi
  done
  have npm && kv "npm registry configured" "$(yn npm config get registry)"
  have pip3 && kv "pip index configured" "$(yn pip3 config get global.index-url)"
  [ -n "${UV_INDEX_URL:-}${UV_DEFAULT_INDEX:-}" ] && kv "uv index (env)" "set"
  have gh   && kv "gh auth"            "$(gh auth status >/dev/null 2>&1 && echo 'signed in' || echo 'not signed in')"

  # ---------------------------------------------------------------------------
  section "/Applications (casks in the Brewfile that are already here get 'adopted')"
  ls /Applications 2>/dev/null | sed 's/^/  /'
  [ -d "$HOME/Applications" ] && { echo "~/Applications:"; ls "$HOME/Applications" | sed 's/^/  /'; }

  printf "\nDone. Wrote %s\n" "$LOG"
}

report="$(mktemp "$DIR/.preflight.XXXXXX")" || exit 1
trap 'rm -f "$report"' EXIT
set -o pipefail
main 2>&1 | tee "$report" && mv -f "$report" "$LOG"
