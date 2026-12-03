#!/usr/bin/env bats
# install-flatpak.bats — unit tests for the flatpak installer in
# scripts/install/deps.sh.
#
# flatpak drives anodizer's `flatpaks:` stage, which shells out to
# `flatpak-builder ... build <manifest>` then `flatpak build-bundle`. The
# installer therefore lands BOTH the `flatpak` CLI and `flatpak-builder`,
# adds the flathub remote, and pre-stages the org.freedesktop.Platform +
# Sdk runtimes the manifest pins (default branch 24.08, override via
# FLATPAK_RUNTIME_VERSION) for EACH arch in FLATPAK_ARCHES (default
# `x86_64 aarch64`). Because flatpak-builder executes the manifest's
# build-commands inside the target-arch sandbox, cross-bundling the aarch64
# app on an x86_64 runner also needs the static aarch64 emulator registered
# with the F flag for bwrap: qemu-user-static + binfmt-support through Ubuntu
# 24.04, qemu-user-binfmt from 26.04, where qemu-user-static is a virtual
# package apt will not install by name. Flatpak is Linux-only.
#
# Stubs sudo (which fronts both `apt-get install` and `flatpak`) so no root,
# apt, or network is needed. Covers:
#
#   1. default runtime on Linux → flathub remote + Platform//24.08 +
#      Sdk//24.08 staged for BOTH arches, the qemu packages queued, exits 0
#   2. FLATPAK_RUNTIME_VERSION override → that branch pre-staged, exits 0
#   3. macOS / Windows → skipped (flatpak is Linux-only), exits 0
#
# Config detection (flatpaks: → flatpak) now lives in `anodizer tools`; the
# action's flatpak/flatpak-builder → flatpak translation is covered by
# auto-detect-deps.bats.

load test_helper

setup() {
    common_setup

    FAKE_BIN="${_TEST_HOME}/fake-bin"
    mkdir -p "$FAKE_BIN"

    export GITHUB_PATH="${_TEST_HOME}/github_path"
    export GITHUB_ENV="${_TEST_HOME}/github_env"
    export GITHUB_OUTPUT="${_TEST_HOME}/github_output"
    : > "$GITHUB_PATH"
    : > "$GITHUB_ENV"
    : > "$GITHUB_OUTPUT"

    # ── Stub: sudo — record the command it was asked to run, succeed ──────
    # apt_flush calls `sudo apt-get install ...`; the runtime stage calls
    # `sudo flatpak remote-add` / `sudo flatpak install`. Recording every
    # `sudo` argv lets the tests assert the flathub remote + runtimes.
    SUDO_LOG="${_TEST_HOME}/sudo.log"
    export SUDO_LOG
    cat > "${FAKE_BIN}/sudo" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$SUDO_LOG"
exit 0
STUB
    chmod +x "${FAKE_BIN}/sudo"

    # ── Stub: apt-cache — answer the qemu-user-static candidate query ─────
    # QEMU_STATIC_CANDIDATE=none is Ubuntu 26.04 (a virtual package); the
    # default is a release that still ships the real package.
    cat > "${FAKE_BIN}/apt-cache" <<'STUB'
#!/usr/bin/env bash
if [ "${QEMU_STATIC_CANDIDATE:-}" = "none" ]; then
    printf 'qemu-user-static:\n  Installed: (none)\n  Candidate: (none)\n'
else
    printf 'qemu-user-static:\n  Installed: (none)\n  Candidate: 1:8.2.2+ds-0ubuntu1\n'
fi
STUB
    chmod +x "${FAKE_BIN}/apt-cache"
}

# The kernel's handler table is not readable in a test: QEMU_BINFMT=missing
# never has the handler, after-restart has it once systemd-binfmt was run,
# and the default has it from the start.
_BINFMT_STUB='_qemu_binfmt_registered() {
    case "${QEMU_BINFMT:-}" in
        missing) return 1 ;;
        after-restart) grep -q "systemctl restart systemd-binfmt" "$SUDO_LOG" 2> /dev/null ;;
        *) return 0 ;;
    esac
}
uname() { echo x86_64; }
_systemd_is_init() { [ -z "${NO_SYSTEMD:-}" ]; }'

teardown() {
    common_teardown
}

# Source scripts/install/deps.sh (source-safe) so every helper is in scope,
# then call install_flatpak directly. skip_unsupported_os is stubbed so the
# macOS/Windows arms can be exercised without their real side-effects.
_run_install_flatpak() {
    run env \
        GITHUB_ACTION_PATH="${REPO_ROOT}" \
        GITHUB_PATH="${GITHUB_PATH}" \
        GITHUB_ENV="${GITHUB_ENV}" \
        SUDO_LOG="${SUDO_LOG}" \
        NO_COLOR=1 \
        RUNNER_ARCH="X64" \
        PATH="${FAKE_BIN}:${PATH}" \
        "$@" \
        bash -c "
            source '${REPO_ROOT}/scripts/install/deps.sh'
            skip_unsupported_os() { echo \"SKIPPED: \$1\"; }
            ${_BINFMT_STUB}
            install_flatpak
            apt_flush
        "
}

# Drive the FULL dispatch path (dispatch_install + apt_flush) for the flatpak
# dep, so the generic "flatpak installed" completion line is in play. Used to
# assert the self-logging installer does not double-print.
_run_dispatch_flatpak() {
    run env \
        GITHUB_ACTION_PATH="${REPO_ROOT}" \
        GITHUB_PATH="${GITHUB_PATH}" \
        GITHUB_ENV="${GITHUB_ENV}" \
        SUDO_LOG="${SUDO_LOG}" \
        NO_COLOR=1 \
        RUNNER_ARCH="X64" \
        PATH="${FAKE_BIN}:${PATH}" \
        "$@" \
        bash -c "
            source '${REPO_ROOT}/scripts/install/deps.sh'
            skip_unsupported_os() { echo \"SKIPPED: \$1\"; }
            ${_BINFMT_STUB}
            DEPS=(flatpak)
            dispatch_install
            apt_flush
        "
}

# ── Test 1: default runtime on Linux → remote + runtimes staged, exits 0 ───

@test "flatpak: default runtime stages flathub remote + Platform//24.08 + Sdk//24.08 for both arches on Linux" {
    _run_install_flatpak RUNNER_OS="Linux"
    [ "$status" -eq 0 ]
    # apt batch installed the CLI, the builder, and the aarch64 cross-exec deps.
    grep -q 'apt-get install .*flatpak' "$SUDO_LOG"
    grep -q 'flatpak-builder' "$SUDO_LOG"
    grep -q 'apt-get install .*qemu-user-static' "$SUDO_LOG"
    grep -q 'apt-get install .*binfmt-support' "$SUDO_LOG"
    ! grep -q 'qemu-user-binfmt' "$SUDO_LOG"
    # The handler is already registered, so systemd-binfmt is left alone.
    ! grep -q 'systemctl' "$SUDO_LOG"
    # flathub remote added idempotently.
    grep -q 'flatpak remote-add --if-not-exists flathub' "$SUDO_LOG"
    # Platform + Sdk pinned to the default 24.08 branch, staged for EACH arch
    # (an x86_64 runner cross-bundling the aarch64 app needs the aarch64 base).
    grep -q 'flatpak install .*--arch=x86_64 .*org.freedesktop.Platform//24.08 .*org.freedesktop.Sdk//24.08' "$SUDO_LOG"
    grep -q 'flatpak install .*--arch=aarch64 .*org.freedesktop.Platform//24.08 .*org.freedesktop.Sdk//24.08' "$SUDO_LOG"
}

# ── Test: a release where qemu-user-static is virtual installs its provider ──

@test "flatpak: a virtual qemu-user-static installs qemu-user-binfmt in its place" {
    _run_install_flatpak RUNNER_OS="Linux" QEMU_STATIC_CANDIDATE="none"
    [ "$status" -eq 0 ]
    grep -q 'apt-get install .*qemu-user-binfmt' "$SUDO_LOG"
    ! grep -q 'qemu-user-static' "$SUDO_LOG"
    ! grep -q 'binfmt-support' "$SUDO_LOG"
}

# ── Test: the foreign-arch handler is registered before the build needs it ──

@test "flatpak: a missing aarch64 handler is registered by running systemd-binfmt" {
    _run_install_flatpak RUNNER_OS="Linux" QEMU_STATIC_CANDIDATE="none" QEMU_BINFMT="after-restart"
    [ "$status" -eq 0 ]
    grep -q 'systemctl restart systemd-binfmt.service' "$SUDO_LOG"
    grep -q 'flatpak install .*--arch=aarch64' "$SUDO_LOG"
}

@test "flatpak: an aarch64 handler that never registers warns naming the arch and installs" {
    _run_install_flatpak RUNNER_OS="Linux" QEMU_BINFMT="missing"
    [ "$status" -eq 0 ]
    [[ "$output" == *"::warning::flatpak: no qemu-aarch64 binfmt handler is registered"* ]]
    grep -q 'systemctl restart systemd-binfmt.service' "$SUDO_LOG"
    grep -q 'flatpak install .*--arch=aarch64' "$SUDO_LOG"
}

@test "flatpak: a runner without systemd warns and runs no systemctl" {
    _run_install_flatpak RUNNER_OS="Linux" QEMU_BINFMT="missing" NO_SYSTEMD=1
    [ "$status" -eq 0 ]
    [[ "$output" == *"::warning::flatpak: no qemu-aarch64 binfmt handler is registered"* ]]
    ! grep -q 'systemctl' "$SUDO_LOG"
    grep -q 'flatpak install .*--arch=aarch64' "$SUDO_LOG"
}

@test "flatpak: a host-arch-only bundle asks for no handler" {
    _run_install_flatpak RUNNER_OS="Linux" FLATPAK_ARCHES="x86_64" QEMU_BINFMT="missing"
    [ "$status" -eq 0 ]
    ! grep -q 'systemctl' "$SUDO_LOG"
}

# ── Test: FLATPAK_ARCHES trims the staged arch set ─────────────────────────

@test "flatpak: FLATPAK_ARCHES override stages only the requested arch" {
    _run_install_flatpak RUNNER_OS="Linux" FLATPAK_ARCHES="x86_64"
    [ "$status" -eq 0 ]
    grep -q 'flatpak install .*--arch=x86_64 .*org.freedesktop.Sdk//24.08' "$SUDO_LOG"
    ! grep -q -- '--arch=aarch64' "$SUDO_LOG"
}

# ── Test 2: FLATPAK_RUNTIME_VERSION override → that branch is pre-staged ────

@test "flatpak: FLATPAK_RUNTIME_VERSION override pre-stages that branch" {
    _run_install_flatpak RUNNER_OS="Linux" FLATPAK_RUNTIME_VERSION="23.08"
    [ "$status" -eq 0 ]
    grep -q 'org.freedesktop.Platform//23.08' "$SUDO_LOG"
    grep -q 'org.freedesktop.Sdk//23.08' "$SUDO_LOG"
    ! grep -q '//24.08' "$SUDO_LOG"
}

# ── Test: dispatch emits exactly ONE completion line (no duplicate) ────────

@test "flatpak: Linux dispatch emits exactly one completion line, not two" {
    # install_flatpak flushes apt internally and prints its own completion
    # line, so the generic "flatpak installed" dispatch line must be
    # suppressed. apt_flush still emits one "flatpak installed" line for the
    # `flatpak` apt package itself — that is the single legitimate occurrence;
    # the bug would add a SECOND from dispatch_install.
    # The installer's own completion line is verbose-only; run under verbose so
    # it surfaces for the single-occurrence assertion.
    _run_dispatch_flatpak RUNNER_OS="Linux" ANODIZER_VERBOSE=1
    [ "$status" -eq 0 ]
    # Snapshot the dispatch output — each `run` below clobbers $output.
    local out="$output"
    # The installer's own completion line is present exactly once.
    [[ "$out" == *"flatpak + flatpak-builder + qemu-user + runtime"* ]]
    run bash -c "printf '%s\n' \"\$1\" | grep -c 'flatpak + flatpak-builder + qemu-user + runtime'" _ "$out"
    [ "$output" -eq 1 ]
    # Exactly one "flatpak installed" line total (apt_flush's, for the flatpak
    # apt package) — the generic dispatch duplicate must not add a second.
    run bash -c "printf '%s\n' \"\$1\" | grep -c 'flatpak installed'" _ "$out"
    [ "$output" -eq 1 ]
}

# ── Test 3: non-Linux runners are skipped (flatpak is Linux-only) ──────────

@test "flatpak: macOS is skipped, exits 0" {
    _run_install_flatpak RUNNER_OS="macOS"
    [ "$status" -eq 0 ]
    [[ "$output" == *"SKIPPED"* ]]
}

@test "flatpak: Windows is skipped, exits 0" {
    _run_install_flatpak RUNNER_OS="Windows"
    [ "$status" -eq 0 ]
    [[ "$output" == *"SKIPPED"* ]]
}
