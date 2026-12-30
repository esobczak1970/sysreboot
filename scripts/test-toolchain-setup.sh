#!/usr/bin/env bash
# Verify the real setup and doctor with synthetic Go; never reboot or install.
set -euo pipefail
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
version=$(tr -d '[:space:]' < "$repo/.go-version")
tmp=$(mktemp -d "${TMPDIR:-/tmp}/sysreboot-setup.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
# The synthetic compiler returns a physical GOROOT (pwd -P).
tmp=$(cd -- "$tmp" && pwd -P)
mkdir -p "$tmp/fixture/scripts" "$tmp/installed/bin" "$tmp/home"
cp "$repo/Makefile" "$repo/.go-version" "$repo/go.mod" "$tmp/fixture/"
cp "$repo/scripts/setup.sh" "$repo/scripts/check-go-version.sh" "$tmp/fixture/scripts/"
cat > "$tmp/installed/bin/go" <<'GO'
#!/usr/bin/env bash
printf '%s | %s\n' "${GOTOOLCHAIN:-unset}" "$*" >> "${FIXTURE_LOG:?}"
[[ "${GOTOOLCHAIN:-}" == local ]] || exit 9
root=$(cd "$(dirname "$0")/.." && pwd -P)
version=${FIXTURE_ACTIVE_VERSION:?}
if [[ "$root" == "${GO_TOOLCHAIN_INSTALL_ROOT:?}/go-${FIXTURE_PIN:?}" || "$root" == "$HOME/.cache/cip/go${FIXTURE_PIN:?}/go" ]]; then version=${FIXTURE_CACHE_VERSION:?}; fi
case "$*" in
    'version') printf 'go version go%s linux/amd64\n' "$version" ;;
    'env GOVERSION') printf 'go%s\n' "$version" ;;
    'env GOROOT') printf '%s\n' "$root" ;;
    'env GOTOOLCHAIN') printf 'local\n' ;;
    'env GOOS') printf 'linux\n' ;;
    'env GOARCH') printf 'amd64\n' ;;
    'env GOPATH') printf '%s/go\n' "$HOME" ;;
    'env GOMODCACHE') printf '%s/go/pkg/mod\n' "$HOME" ;;
    'env GOMOD') printf '%s/go.mod\n' "$PWD" ;;
    'mod download') printf 'synthetic module check\n' ;;
    *) exit 9 ;;
esac
GO
chmod +x "$tmp/installed/bin/go"
export HOME="$tmp/home" PATH="$tmp/installed/bin:/usr/bin:/bin" GO_TOOLCHAIN_INSTALL_ROOT="$tmp/shared" FIXTURE_PIN="$version" FIXTURE_ACTIVE_VERSION="$version" FIXTURE_CACHE_VERSION="$version" FIXTURE_LOG="$tmp/commands"
unset MAKEFLAGS MFLAGS GO_VERSION GO_TOOLCHAIN GO_ROOT GO GOROOT XDG_CACHE_HOME
export GOTOOLCHAIN=auto
cd "$tmp/fixture"
make --no-print-directory doctor
bash scripts/setup.sh > "$tmp/out"
! grep -q 'env -w' "$tmp/commands"
[[ ! -e "$GO_TOOLCHAIN_INSTALL_ROOT" ]]
printf 'Exact installed compiler reused; setup does not change the global Go environment.\n'

export FIXTURE_ACTIVE_VERSION=0.0.1
: > "$FIXTURE_LOG"
if make --no-print-directory doctor > "$tmp/out" 2>&1; then echo 'Wrong compiler accepted'; exit 1; fi
grep -q 'Go toolchain mismatch' "$tmp/out"
if bash scripts/setup.sh > "$tmp/out" 2>&1; then echo 'Missing pin accepted'; exit 1; fi
! grep -Eq 'env -w|mod download' "$FIXTURE_LOG"
[[ ! -e "$GO_TOOLCHAIN_INSTALL_ROOT" ]]
printf 'Wrong compiler fails without downloading or modifying global Go settings.\n'

: > "$FIXTURE_LOG"
if make --no-print-directory doctor GO_TOOLCHAIN="go$version" > "$tmp/out" 2>&1; then echo 'Compiler download override accepted';exit 1;fi
[[ ! -s "$FIXTURE_LOG" ]]
printf 'Normal doctor rejects an alternate compiler selector before invoking Go.\n'

cache="$GO_TOOLCHAIN_INSTALL_ROOT/go-$version"
mkdir -p "$cache/bin"
cp "$tmp/installed/bin/go" "$cache/bin/go"
bash scripts/setup.sh > "$tmp/out"
grep -q "Using verified local Go $version" "$tmp/out"
[[ -x "$cache/bin/go" ]]
! grep -q 'env -w' "$FIXTURE_LOG"
printf 'Explicit setup reuses the verified shared compiler without copying it.\n'

export FIXTURE_CACHE_VERSION=0.0.1
: > "$FIXTURE_LOG"
if bash scripts/setup.sh > "$tmp/out" 2>&1; then echo 'Mismatched shared cache accepted';exit 1;fi
[[ -x "$cache/bin/go" ]]
! grep -Eq 'env -w|mod download' "$FIXTURE_LOG"
printf 'Mismatched shared cache is preserved, without downloads.\n'

export FIXTURE_CACHE_VERSION="$version"
legacy="$HOME/.cache/cip/go$version/go"
mkdir -p "$legacy/bin"
mv "$cache/bin/go" "$legacy/bin/go"
rm -rf "$cache"
bash scripts/setup.sh > "$tmp/out"
[[ ! -e "$cache" && -x "$legacy/bin/go" ]]
printf 'Existing exact legacy compiler reused without duplicate installation.\n'
