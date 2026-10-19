#!/usr/bin/env bats
# config-named-by-f.bats - the steps that read the anodizer config or its
# dist directory read the config `-f`/`--config` names in $ANODIZER_ARGS.
# anodizer runs from that config's directory, so a relative `dist` sits
# under it. Each test runs the real script from a workdir whose only config
# is sub/.anodizer.yaml.

load test_helper

setup() {
    common_setup
    WORKDIR="${_TEST_HOME}/workdir"
    rm -rf "$WORKDIR"
    mkdir -p "${WORKDIR}/sub"
    printf 'dist: out\n' > "${WORKDIR}/sub/.anodizer.yaml"
    export GITHUB_ACTION_PATH="$REPO_ROOT"
    export GITHUB_OUTPUT="${_TEST_HOME}/github_output"
    export GITHUB_ENV="${_TEST_HOME}/github_env"
    : > "$GITHUB_OUTPUT"
    : > "$GITHUB_ENV"
    export ANODIZER_ARGS='-f sub/.anodizer.yaml release --snapshot'
    export NO_COLOR=1
}

teardown() {
    common_teardown
}

@test "split-matrix: passes the -f config to anodizer targets" {
    local bin="${_TEST_HOME}/bin" log="${_TEST_HOME}/anodizer-args.log"
    mkdir -p "$bin"
    cat > "${bin}/anodizer" << STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> '${log}'
echo '[{"os":"ubuntu-latest","target":"x86_64-unknown-linux-gnu"}]'
STUB
    chmod +x "${bin}/anodizer"
    run bash -c "cd '${WORKDIR}' && PATH='${bin}':\"\$PATH\" bash '${REPO_ROOT}/scripts/workspace/split-matrix.sh'"
    [ "$status" -eq 0 ]
    [[ "$output" != *"emitting an empty matrix"* ]]
    grep -qx -- '--config=sub/.anodizer.yaml targets --json' "$log"
    grep -q '^matrix=\[{"os":"ubuntu-latest"' "$GITHUB_OUTPUT"
}

@test "apk key: the public key is copied into the dist of the -f config" {
    local key="${_TEST_HOME}/apk.rsa"
    openssl genrsa -out "$key" 2048 2>/dev/null
    export RUNNER_TEMP="${_TEST_HOME}/runner-temp"
    mkdir -p "$RUNNER_TEMP"
    export GITHUB_REPOSITORY="owner/repo"
    APK_PRIVATE_KEY_INPUT="$(cat "$key")"
    export APK_PRIVATE_KEY_INPUT
    run bash -c "cd '${WORKDIR}' && bash '${REPO_ROOT}/scripts/keys/apk.sh'"
    [ "$status" -eq 0 ]
    [ -s "${WORKDIR}/sub/out/repo-apk-signing-key.rsa.pub" ]
    [ ! -e "${WORKDIR}/dist" ]
}

@test "outputs: artifacts and metadata are read from the dist of the -f config" {
    mkdir -p "${WORKDIR}/sub/out"
    printf '[{"name":"app.tar.gz"}]\n' > "${WORKDIR}/sub/out/artifacts.json"
    printf '{"release_url":"https://example.invalid/r"}\n' > "${WORKDIR}/sub/out/metadata.json"
    git -C "$WORKDIR" init -q
    git -C "$WORKDIR" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
    export ANODIZER_STDOUT_LOG="${_TEST_HOME}/stdout.log"
    : > "$ANODIZER_STDOUT_LOG"
    run bash -c "cd '${WORKDIR}' && bash '${REPO_ROOT}/scripts/run/outputs.sh'"
    [ "$status" -eq 0 ]
    grep -q '"name":"app.tar.gz"' "$GITHUB_OUTPUT"
    grep -q 'example.invalid/r' "$GITHUB_OUTPUT"
}
