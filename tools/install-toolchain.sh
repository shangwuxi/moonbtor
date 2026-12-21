#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 1 || -z "$1" || -e "$1" ]]; then
  echo 'usage: install-toolchain.sh NEW_DIRECTORY' >&2
  exit 2
fi
dest="$1"
version='1.0.0-rc2+ca74ebe6d'
installer_sha='46495f8cdc0050f79b6cb195d66478d101cb3601d68506568fbe377fcdf2a9fe'
downloads="$(mktemp -d)"
trap 'rm -rf -- "$downloads"' EXIT
fetch() {
  curl --fail --location --retry 2 --connect-timeout 20 --max-time 420 \
    "https://cli.moonbitlang.com/$1" -o "$downloads/$2"
  printf '%s  %s\n' "$3" "$downloads/$2" | sha256sum --check
}
if [[ $(uname -sm) == 'Linux x86_64' ]]; then
  release=${version//+/%2B}
  fetch "binaries/$release/moonbit-linux-x86_64.tar.gz" cli.tar.gz \
    bfc70b6806cc3f4bee8a15ef5ead4b74f152982801168cee663de4cc77d2d4ca
  fetch "cores/core-$release.tar.gz" core.tar.gz \
    34512ac4ba2847b4c372424dd068baf82a862a7c103bedac259f5b977cff8b64
  mkdir -p "$dest"
  tar xzf "$downloads/cli.tar.gz" -C "$dest"
  tar xzf "$downloads/core.tar.gz" -C "$dest/lib"
  chmod +x "$dest"/bin/* "$dest/bin/internal/tcc"
  export MOON_HOME="$dest" MOON_TOOLCHAIN_ROOT="$dest" PATH="$dest/bin:$PATH"
  moon -C "$dest/lib/core" bundle --warn-list -a --all
  moon -C "$dest/lib/core" bundle --warn-list -a --target wasm-gc --quiet
else
  fetch install/unix.sh install.sh "$installer_sha"
  MOON_HOME="$dest" bash "$downloads/install.sh" "$version"
fi
export MOON_HOME="$dest"
export MOON_TOOLCHAIN_ROOT="$dest"
export PATH="$dest/bin:$PATH"
moon version --all | tee "$downloads/moon-version.txt"
grep -F "moon 0.1.20261207" "$downloads/moon-version.txt"
grep -F "moonrun 0.1.20261207" "$downloads/moon-version.txt"
moonc -v | grep -F "v$version"
grep -Fx "version = \"$version\"" "$dest/lib/core/moon.mod"
