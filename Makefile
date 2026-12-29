# Makefile
# Canonical local development and verification commands for sysreboot.

# Last tested 2026-10-20 (Linux, Go from .go-version, writable caches):
# help, doctor, ci, test-race, coverage, run ARGS=--help. All passed.
# All 19 target recipes expand with valid shell syntax; no system action ran.

SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
.DEFAULT_GOAL := help
.DELETE_ON_ERROR:

APP_NAME := sysreboot
ENTRY := .
GO ?= go
GO_VERSION ?= $(shell tr -d '[:space:]' < .go-version)
GO_TOOLCHAIN ?= local
export GOTOOLCHAIN := local
GO_RUN = GOTOOLCHAIN=$(GO_TOOLCHAIN) $(GO)
BIN_DIR ?= $(CURDIR)/bin
COVERAGE_FILE ?= coverage.out
# golangci-lint v2 supports Go from .go-version. Never downgrade to v1 as a workaround;
# rebuild the pinned v2 binary with the repository Go toolchain instead.
GOLANGCI_LINT_VERSION ?= v2.14.0
GOLANGCI_LINT_MODULE ?= github.com/golangci/golangci-lint/v2/cmd/golangci-lint
GOLANGCI_LINT_TIMEOUT ?= 5m
GO_TOOLS_CACHE_ROOT ?= $(HOME)/.cache/go-tools
# Reuse pinned binaries across repositories with matching Go and platform.
GOLANGCI_LINT_BIN ?= $(GO_TOOLS_CACHE_ROOT)/golangci-lint/$(GOLANGCI_LINT_VERSION)/go$(GO_VERSION)/$(shell GOTOOLCHAIN=local $(GO) env GOOS)-$(shell GOTOOLCHAIN=local $(GO) env GOARCH)/golangci-lint
GO_TEST_FLAGS ?=
PKGS ?= ./...

.PHONY: help all doctor deps tidy update format format-check vet lint test test-race coverage build run check ci clean modernize-check golangci-lint-bin toolchain-test

help:
	@printf '%s\n' \
	  'sysreboot Make targets:' \
	  '  make doctor       - Verify the exact locally installed Go toolchain.' \
	  '  make toolchain-test - Verify local/shared setup without compiler downloads.' \
	  '  make deps         - Download module dependencies.' \
	  '  make format       - Apply gofmt simplifications to Go source.' \
	  '  make format-check - Fail when Go source is not gofmt clean.' \
	  '  make lint         - Run golangci-lint using the repository-pinned version.' \
	  '  make modernize-check - Check Go 1.27 modernization suggestions.' \
	  '  make test         - Run the Go test suite.' \
	  '  make test-race    - Run tests with the race detector.' \
	  '  make coverage     - Write $(COVERAGE_FILE) with package coverage.' \
	  '  make build        - Compile the project.' \
	  '  make run          - Run sysreboot locally (ARGS="...").' \
	  '  make check        - Run formatting, vet, lint, tests, and build.' \
	  '  make ci           - Download dependencies and run make check.' \
	  '  make clean        - Remove generated build/test artifacts.' \
	  ''
	@printf '%s\n' \
	  '  Additional Make targets:' \
	  '  make help                   - Display available Make targets.' \
	  '  make all                    - Alias for make build.' \
	  '  make tidy                   - Normalize Go module files (modifies files).' \
	  '  make update                 - Upgrade dependencies and tidy modules (modifies files).' \
	  '  make vet                    - Run go vet across packages.' \
	  '  make golangci-lint-bin      - Install or verify the shared versioned linter binary (internal).' \
	  '  make go-version-check       - Check the pinned Go version/module contract.'

all: build

doctor:
	@test "$(GO_TOOLCHAIN)" = local || { echo "Use GO_TOOLCHAIN=local with the pinned installed compiler." >&2; exit 1; }
	@command -v "$(GO)" >/dev/null || { echo "An exact local Go installation is required but was not found in PATH." >&2; exit 1; }
	@actual="$$(GOTOOLCHAIN="$(GO_TOOLCHAIN)" "$(GO)" env GOVERSION)"; expected="go$(GO_VERSION)"; \
	if [[ "$$actual" != "$$expected" ]]; then echo "Go toolchain mismatch: expected $$expected from .go-version, got $$actual." >&2; exit 1; fi
	@$(GO_RUN) version
	@$(GO_RUN) env GOMOD

deps: doctor
	$(GO_RUN) mod download

tidy: doctor
	$(GO_RUN) mod tidy

update: doctor
	$(GO_RUN) get -u ./...
	$(GO_RUN) mod tidy

format: doctor
	@gofmt_bin="$$(GOTOOLCHAIN="$(GO_TOOLCHAIN)" "$(GO)" env GOROOT)/bin/gofmt"; \
	files="$$(find . -type f -name '*.go' -not -path './vendor/*' -not -path './bin/*')"; \
	if [[ -n "$$files" ]]; then "$$gofmt_bin" -s -w $$files; fi

format-check: doctor
	@gofmt_bin="$$(GOTOOLCHAIN="$(GO_TOOLCHAIN)" "$(GO)" env GOROOT)/bin/gofmt"; \
	files="$$(find . -type f -name '*.go' -not -path './vendor/*' -not -path './bin/*')"; \
	bad="$$(if [[ -n "$$files" ]]; then "$$gofmt_bin" -s -l $$files; fi)"; \
	if [[ -n "$$bad" ]]; then echo "The following Go files need formatting:"; echo "$$bad"; exit 1; fi

vet: deps
	$(GO_RUN) vet $(PKGS)

golangci-lint-bin: doctor
	@case "$(GOLANGCI_LINT_VERSION)" in \
	  v2.*) ;; \
	  *) echo "GOLANGCI_LINT_VERSION must remain on v2.x; do not downgrade to v1." >&2; exit 1 ;; \
	esac
	@mkdir -p "$(dir $(GOLANGCI_LINT_BIN))"
	@expected="$(GOLANGCI_LINT_VERSION)"; expected="$${expected#v}"; current_go="$$($(GO_RUN) env GOVERSION)"; rebuild=0; \
	if [[ ! -x "$(GOLANGCI_LINT_BIN)" ]]; then rebuild=1; else \
	  installed="$$($(GOLANGCI_LINT_BIN) --version | awk '{for (i=1;i<=NF;i++) if ($$i=="version") {print $$(i+1); exit}}')"; \
	  built_go="$$($(GO_RUN) version -m "$(GOLANGCI_LINT_BIN)" | awk 'NR==1 {print $$2}')"; \
	  built_cgo="$$($(GO_RUN) version -m "$(GOLANGCI_LINT_BIN)" | awk '$$1 == "build" && $$2 ~ /^CGO_ENABLED=/ {sub(/^CGO_ENABLED=/, "", $$2); print $$2; exit}')"; \
	  [[ "$$installed" == "$$expected" && "$$built_go" == "$$current_go" && "$$built_cgo" == "0" ]] || rebuild=1; fi; \
	if [[ $$rebuild -eq 1 ]]; then echo "Installing golangci-lint $(GOLANGCI_LINT_VERSION) with $$current_go..."; GOBIN="$(dir $(GOLANGCI_LINT_BIN))" CGO_ENABLED=0 $(GO_RUN) install $(GOLANGCI_LINT_MODULE)@$(GOLANGCI_LINT_VERSION); fi; \
	installed="$$($(GOLANGCI_LINT_BIN) --version | awk '{for (i=1;i<=NF;i++) if ($$i=="version") {print $$(i+1); exit}}')"; \
	built_go="$$($(GO_RUN) version -m "$(GOLANGCI_LINT_BIN)" | awk 'NR==1 {print $$2}')"; \
	built_cgo="$$($(GO_RUN) version -m "$(GOLANGCI_LINT_BIN)" | awk '$$1 == "build" && $$2 ~ /^CGO_ENABLED=/ {sub(/^CGO_ENABLED=/, "", $$2); print $$2; exit}')"; \
	[[ "$$installed" == "$$expected" && "$$built_go" == "$$current_go" && "$$built_cgo" == "0" ]] || { echo "golangci-lint verification failed: expected $$expected built with $$current_go, got $$installed built with $$built_go." >&2; exit 1; }

lint: golangci-lint-bin
	GOTOOLCHAIN="$(GO_TOOLCHAIN)" "$(GOLANGCI_LINT_BIN)" run --timeout="$(GOLANGCI_LINT_TIMEOUT)" $(PKGS)

test: deps
	$(GO_RUN) test -count=1 $(GO_TEST_FLAGS) $(PKGS)

test-race: deps
	$(GO_RUN) test -race -count=1 $(GO_TEST_FLAGS) $(PKGS)

coverage: deps
	$(GO_RUN) test -count=1 -coverprofile="$(COVERAGE_FILE)" $(GO_TEST_FLAGS) $(PKGS)
	$(GO_RUN) tool cover -func="$(COVERAGE_FILE)"

build: deps
	@mkdir -p "$(BIN_DIR)"
	$(GO_RUN) build -trimpath -o "$(BIN_DIR)/$(APP_NAME)" $(ENTRY)

run: deps
	$(GO_RUN) run $(ENTRY) $(ARGS)

modernize-check: deps
	$(GO_RUN) fix -diff $(PKGS)

toolchain-test:
	@bash scripts/test-toolchain-setup.sh

check: toolchain-test format-check vet lint modernize-check test build

ci: deps check

clean:
	rm -rf "$(BIN_DIR)" "$(COVERAGE_FILE)"

.PHONY: go-version-check
go-version-check:
	@bash scripts/check-go-version.sh

doctor: go-version-check
