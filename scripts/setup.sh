#!/usr/bin/env bash

set -Eeuo pipefail

# .go-version is the only toolchain pin. Update it and the mirrored go.mod
# together; make go-version-check rejects drift. Setup never rewrites the pin.

# Resolve this script's repository, including stdin execution by setup runners.
if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
    REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
elif command -v git >/dev/null 2>&1; then
    REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd -P)"
else
    REPO_ROOT="$(pwd -P)"
fi

pinned_go_version="$(tr -d '[:space:]' < "${REPO_ROOT}/.go-version")"
if [[ -n "${GO_VERSION:-}" && "${GO_VERSION}" != "${pinned_go_version}" ]]; then
    echo "GO_VERSION must match .go-version; edit the repository pin instead." >&2
    exit 1
fi
readonly GO_VERSION="${pinned_go_version}"
readonly GO_TOOLCHAIN=local
export GOTOOLCHAIN=local
export GO_VERSION GO_TOOLCHAIN
bash "${REPO_ROOT}/scripts/check-go-version.sh"

log() {
    printf '[setup] %s\n' "$*"
}

warn() {
    printf '[setup] WARNING: %s\n' "$*" >&2
}

die() {
    printf '[setup] ERROR: %s\n' "$*" >&2
    exit 1
}

command_exists() {
    command -v "$1" >/dev/null 2>&1
}

validate_go_version() {
    local version="$1"

    if [[ ! "${version}" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?([a-z]+[0-9]+)?$ ]]; then
        die "Invalid Go version: ${version}"
    fi
}

selected_go_version() {
    go version 2>/dev/null | awk '{print $3}' || true
}

verified_root() {
    local root="$1" selected
    [[ "${root}" = /* && -x "${root}/bin/go" ]] || return 1
    selected=$(env GOTOOLCHAIN=local GOROOT="${root}" "${root}/bin/go" env GOVERSION 2>/dev/null) || return 1
    [[ "${selected}" == "go${GO_VERSION}" ]]
}

configure_toolchain() {
    local root='' selected=''
    if command_exists go; then
        selected=$(env -u GOROOT GOTOOLCHAIN=local go env GOVERSION 2>/dev/null || true)
        if [[ "${selected}" == "go${GO_VERSION}" ]]; then
            root=$(env -u GOROOT GOTOOLCHAIN=local go env GOROOT 2>/dev/null || true)
        fi
    fi
    if ! verified_root "${root}"; then
        root="${GO_TOOLCHAIN_INSTALL_ROOT:-${HOME}/.local/go-toolchains}/go-${GO_VERSION}"
        if [[ -e "${root}" || -L "${root}" ]] && ! verified_root "${root}"; then
            die "Existing shared Go cache does not match the pinned version; refusing to replace it."
        fi
        if ! verified_root "${root}"; then
            root="${XDG_CACHE_HOME:-${HOME}/.cache}/cip/go${GO_VERSION}/go"
        fi
    fi
    if ! verified_root "${root}"; then
        die "Go ${GO_VERSION} is not installed locally. Install the exact version or explicitly provision the shared Go cache; setup never downloads a compiler."
    fi
    # Select only for this process, without a global go env -w mutation.
    export GOROOT="${root}" PATH="${root}/bin:${PATH}" GOTOOLCHAIN=local
    log "Using verified local Go ${GO_VERSION}."
}

check_go_version_file() {
    bash "${REPO_ROOT}/scripts/check-go-version.sh"
}

check_go_mod() {
    local go_mod="${REPO_ROOT}/go.mod"

    if [[ ! -f "${go_mod}" ]]; then
        warn "No go.mod found at repository root."
        return
    fi

    local module_go_version
    local module_toolchain

    module_go_version="$(
        awk '$1 == "go" { print $2; exit }' "${go_mod}"
    )"

    module_toolchain="$(
        awk '$1 == "toolchain" { print $2; exit }' "${go_mod}"
    )"

    if [[ -n "${module_go_version}" ]]; then
        log "go.mod language version: ${module_go_version}"
    fi

    if [[ -n "${module_toolchain}" ]]; then
        log "go.mod preferred toolchain: ${module_toolchain}"
    fi

    # We deliberately do NOT rewrite the `go` directive here.
    #
    # `go 1.x.y` is part of the module's compatibility contract and should be
    # changed intentionally rather than as a side effect of environment setup.
    #
    # The effective development/build toolchain is controlled by GOTOOLCHAIN.
}

verify_toolchain() {
    local selected
    selected="$(selected_go_version)"

    if [[ -z "${selected}" ]]; then
        die "Unable to determine selected Go toolchain."
    fi

    log "Effective Go toolchain: ${selected}"

    local expected="go${GO_VERSION}"
    [[ "${selected}" == "${expected}" ]] || die "Expected ${expected}, but Go selected ${selected}."

}

prepare_dependencies() {
    local go_mod="${REPO_ROOT}/go.mod"

    if [[ ! -f "${go_mod}" ]]; then
        return
    fi

    log "Downloading Go module dependencies..."
    (
        cd "${REPO_ROOT}"
        go mod download
    )
}

print_environment() {
    log "Repository: ${REPO_ROOT}"
    log "GOTOOLCHAIN: $(go env GOTOOLCHAIN)"
    log "GOOS:        $(go env GOOS)"
    log "GOARCH:      $(go env GOARCH)"
    log "GOPATH:      $(go env GOPATH)"
    log "GOMODCACHE:  $(go env GOMODCACHE)"
}

main() {
    validate_go_version "${GO_VERSION}"

    log "Setting up Go development environment"
    log "Required baseline: go${GO_VERSION}"

    configure_toolchain
    check_go_version_file
    check_go_mod
    verify_toolchain
    prepare_dependencies
    print_environment

    printf '\n'
    log "Setup complete."
    log "Effective toolchain: $(go version)"
}

main "$@"
