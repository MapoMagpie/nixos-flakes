#!/usr/bin/env nix-shell
#! nix-shell -i bash -p bash nix jq curl nix-prefetch-git

# Bumps the pinned ShojiWM commit. The derivation itself lives upstream
# (`nix/package.nix` inside the fetched tree), so only `rev` and the
# `fetchFromGitHub` nar hash change here, plus a refreshed copy of the
# revision's `nix/nixos-module.nix` (imported by path from
# system/programs/system-ui.nix). Before patching, the new tarball is checked
# for the assumptions pkgs/shojiwm/package.nix makes about it:
#   * it still ships `nix/package.nix` and `nix/nixos-module.nix`;
#   * the module still ignores the `self` argument (system-ui.nix passes null);
#   * every git-dep outputHash in nix/package.nix matches the new Cargo.lock
#     (upstream has shipped stale smithay hashes before, which only fail
#     halfway through a long Rust build).

set -euo pipefail

REPO="MapoMagpie/ShojiWM"
BRANCH="main"
DIR="$(cd "$(dirname "$0")" && pwd)"
PKG="$DIR/package.nix"

# --- 1. latest commit on main ----------------------------------------------
latest="$(curl ${GITHUB_TOKEN:+-u ":$GITHUB_TOKEN"} -fsS \
  "https://api.github.com/repos/$REPO/commits/$BRANCH" | jq -r '.sha')"
if [ -z "$latest" ] || [ "$latest" = "null" ]; then
  echo "error: could not fetch latest $BRANCH commit from $REPO" >&2
  exit 1
fi

current="$(grep -oP 'rev = "\K[0-9a-f]{40}' "$PKG")"

if [ "$latest" = "$current" ]; then
  echo "up-to-date ($current)"
  exit 0
fi

echo "bumping $current -> $latest"

# --- 2. fetch and unpack the new source ------------------------------------
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl ${GITHUB_TOKEN:+-u ":$GITHUB_TOKEN"} -fsSL \
  "https://github.com/$REPO/archive/$latest.tar.gz" | tar xz -C "$tmp"
src="$tmp/ShojiWM-$latest"

for f in nix/package.nix nix/nixos-module.nix; do
  if [ ! -f "$src/$f" ]; then
    echo "error: $f is missing at $latest; upstream moved its packaging" >&2
    echo "  -> adapt pkgs/shojiwm/package.nix before bumping" >&2
    exit 1
  fi
done

# --- 3. the module must still ignore `self` --------------------------------
# system/programs/system-ui.nix instantiates the copied module with
# `{ self = null; }`, which only holds while the module does not read `self`.
# If it does, pass a real stand-in for the flake's `self` there instead.
if grep -vE '^[[:space:]]*#' "$src/nix/nixos-module.nix" \
  | grep -vE '^\{ self \}:' \
  | grep -qw 'self'; then
  echo "error: nix/nixos-module.nix now uses \`self\` at $latest" >&2
  echo "  -> update the module import in system/programs/system-ui.nix" >&2
  exit 1
fi

# --- 4. verify the new source's git-dep outputHashes -----------------------
bad=0
while read -r name url; do
  [ -n "$name" ] || continue
  rev="$(printf '%s' "$url" | grep -oP 'rev=\K[0-9a-f]{40}')"
  [ -n "$rev" ] || continue
  repo="${url#git+}"
  repo="${repo%%\?*}"
  expected="$(nix-prefetch-git "$repo" "$rev" 2>/dev/null | jq -r .hash)"
  pinned="$(grep -oP "\"$name-[0-9][^\"]*\" = \"\Ksha256-[^\"]+" \
    "$src/nix/package.nix" || true)"
  if [ -z "$pinned" ]; then
    echo "warning: no outputHash pinned for git dep '$name' at $rev" >&2
  elif [ "$expected" != "$pinned" ]; then
    echo "error: stale outputHash for '$name' ($rev):" >&2
    echo "  pinned:   $pinned" >&2
    echo "  correct:  $expected" >&2
    echo "  -> wait for upstream to fix nix/package.nix, or add a local patch" >&2
    bad=1
  fi
done < <(awk '
  /^name = / { name = $3 }
  /source = "git\+/ { gsub(/"/, "", name); gsub(/"/, "", $3); print name, $3 }
' "$src/Cargo.lock" | sort -u)

if [ "$bad" -ne 0 ]; then
  echo "aborting: outputHashes are stale at $latest" >&2
  exit 1
fi

# --- 5. patch package.nix and refresh the module copy ----------------------
hash="$(nix-prefetch-url --unpack --type sha256 \
  "https://github.com/$REPO/archive/$latest.tar.gz")"
sri="$(nix hash convert --hash-algo sha256 --to sri "$hash")"

sed -i "s|rev = \"$current\"|rev = \"$latest\"|" "$PKG"
sed -i "s|hash = \"sha256-[^\"]*\"|hash = \"$sri\"|" "$PKG"

# Verbatim copy, so pkgs/shojiwm/nixos-module.nix always matches the pinned rev.
cp "$src/nix/nixos-module.nix" "$DIR/nixos-module.nix"

echo "updated to $latest (hash $sri)"
