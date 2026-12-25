#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 1 || -z "$1" || -e "$1" ]]; then
  echo 'usage: install-toolchain.sh NEW_DIRECTORY' >&2
  exit 2
fi
dest="$1"
version='1.0.0-rc3+59b6157b9'
installer_sha='06e20d976fc2e08ac439ad98fc576c014dd79b74a336fe8a32db67901bf13475'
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
    578dae6dfa7abb5d2a3e7c5072457daeacfeb0ae025623a987a576d43cc10e74
  fetch "cores/core-$release.tar.gz" core.tar.gz \
    29b5deb23d0deee17dfac59f71a68e74df41d5c6fc3a94a8029a50404c88c5e8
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
grep -F "moon 0.1.20261218" "$downloads/moon-version.txt"
grep -F "moonrun 0.1.20261218" "$downloads/moon-version.txt"
moonc -v | grep -F "v$version"
grep -Fx "version = \"$version\"" "$dest/lib/core/moon.mod"
