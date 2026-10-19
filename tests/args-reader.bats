#!/usr/bin/env bats
# args-reader.bats - the one reader of the action's `args` input
# (anodizer_args_words in scripts/lib/config.sh) and every step that reads
# the config `-f`/`--config` names or the dist `--dist` names through it.
#
# Each spelling clap accepts is read: `-f <p>`, `-f<p>`, `-f=<p>`,
# `--config <p>`, `--config=<p>`, `--dist <p>`, `--dist=<p>`, a path holding
# a space in single and double quotes, `-f` ending a cluster of boolean
# shorts (`-qf <p>`, `-qf<p>`, `-qf=<p>`), the last occurrence winning. A
# `--dist` in the args wins over the config's `dist`, as written against the
# workdir; a config's relative `dist` stays under the config's directory.

load test_helper

setup() {
    common_setup
    WORKDIR="${_TEST_HOME}/workdir"
    rm -rf "$WORKDIR"
    mkdir -p "${WORKDIR}/sub" "${WORKDIR}/my app"
    printf 'dist: out\n' > "${WORKDIR}/sub/.anodizer.yaml"
    printf 'dist: out\n' > "${WORKDIR}/my app/.anodizer.yaml"
    printf 'dist: dist\n' > "${WORKDIR}/.anodizer.yaml"
    export GITHUB_ACTION_PATH="$REPO_ROOT"
    export GITHUB_OUTPUT="${_TEST_HOME}/github_output"
    export GITHUB_ENV="${_TEST_HOME}/github_env"
    : > "$GITHUB_OUTPUT"
    : > "$GITHUB_ENV"
    export NO_COLOR=1
    STUB_BIN="${_TEST_HOME}/bin"
    ARGV_LOG="${_TEST_HOME}/argv.log"
    mkdir -p "$STUB_BIN"
    : > "$ARGV_LOG"
}

teardown() {
    common_teardown
}

# Run a lib snippet in the workdir with ANODIZER_ARGS set to $1.
_lib() {
    export ANODIZER_ARGS="$1"
    run bash -c "cd '${WORKDIR}' && source '${REPO_ROOT}/scripts/lib/config.sh' && $2"
}

# Print each word anodizer_args_words makes on its own line, framed so an
# empty word shows.
_words() {
    _lib "$1" 'anodizer_args_words && for w in "${ANODIZER_ARGV[@]}"; do printf "<%s>\n" "$w"; done'
}

# A stub anodizer that logs each argv word on its own line and prints $1.
_stub_anodizer() {
    cat > "${STUB_BIN}/anodizer" << STUB
#!/usr/bin/env bash
printf '<%s>\n' "\$@" >> '${ARGV_LOG}'
printf '%s\n' '${1:-}'
STUB
    chmod +x "${STUB_BIN}/anodizer"
}

# Run a repository script from the workdir with ANODIZER_ARGS set to $1.
_script() {
    export ANODIZER_ARGS="$1"
    run bash -c "cd '${WORKDIR}' && PATH='${STUB_BIN}':\"\$PATH\" bash '${REPO_ROOT}/$2'"
}

# ── anodizer_args_words ──────────────────────────────────────────────

@test "words: whitespace of any kind separates words" {
    _words $'release\t--snapshot\n  --clean  '
    [ "$status" -eq 0 ]
    [ "$output" = $'<release>\n<--snapshot>\n<--clean>' ]
}

@test "words: a single-quoted path with a space is one word" {
    _words "-f 'my app/.anodizer.yaml' release"
    [ "$status" -eq 0 ]
    [ "$output" = $'<-f>\n<my app/.anodizer.yaml>\n<release>' ]
}

@test "words: a double-quoted path with a space is one word" {
    _words '-f "my app/.anodizer.yaml" release'
    [ "$status" -eq 0 ]
    [ "$output" = $'<-f>\n<my app/.anodizer.yaml>\n<release>' ]
}

@test "words: a quote inside a word joins its parts" {
    _words "--config='my app'/.anodizer.yaml -f\"a b\""
    [ "$status" -eq 0 ]
    [ "$output" = $'<--config=my app/.anodizer.yaml>\n<-fa b>' ]
}

@test "words: inside double quotes a backslash escapes a quote and a backslash" {
    _words '"a \"b\" c\\d\x"'
    [ "$status" -eq 0 ]
    [ "$output" = '<a "b" c\d\x>' ]
}

@test "words: a backslash outside quotes is kept, so a Windows path is unchanged" {
    _words 'release -f C:\proj\.anodizer.yaml'
    [ "$status" -eq 0 ]
    [ "$output" = $'<release>\n<-f>\n<C:\\proj\\.anodizer.yaml>' ]
}

@test "words: nothing is expanded or globbed" {
    _words 'release --skip=* $HOME $(id) `id`'
    [ "$status" -eq 0 ]
    [ "$output" = $'<release>\n<--skip=*>\n<$HOME>\n<$(id)>\n<`id`>' ]
}

@test "words: an empty quoted word is kept" {
    _words "release '' x"
    [ "$status" -eq 0 ]
    [ "$output" = $'<release>\n<>\n<x>' ]
}

@test "words: empty args make no words" {
    _words ''
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "words: an unclosed single quote is refused with rc 2" {
    _words "-f 'my app/.anodizer.yaml release"
    [ "$status" -eq 2 ]
    [[ "$output" == *"anodizer args: unclosed ' quote"* ]]
}

@test "words: an unclosed double quote is refused with rc 2" {
    _words '-f "my app/.anodizer.yaml release'
    [ "$status" -eq 2 ]
    [[ "$output" == *'anodizer args: unclosed " quote'* ]]
}

# ── anodizer_args_config: every spelling ─────────────────────────────

@test "config: -f <p>" {
    _lib '-f sub/x.yaml release' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "sub/x.yaml" ]
}

@test "config: -f<p> attached" {
    _lib '-fsub/x.yaml release' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "sub/x.yaml" ]
}

@test "config: -f=<p>" {
    _lib '-f=sub/x.yaml release' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "sub/x.yaml" ]
}

@test "config: --config <p>" {
    _lib 'release --config sub/x.yaml' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "sub/x.yaml" ]
}

@test "config: --config=<p>" {
    _lib 'release --config=sub/x.yaml' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "sub/x.yaml" ]
}

@test "config: -f with a single-quoted path holding a space" {
    _lib "-f 'my app/.anodizer.yaml' release" anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "my app/.anodizer.yaml" ]
}

@test "config: -f with a double-quoted path holding a space" {
    _lib '-f "my app/.anodizer.yaml" release' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "my app/.anodizer.yaml" ]
}

@test "config: -f<p> attached with a quoted path holding a space" {
    _lib "-f'my app/.anodizer.yaml' release" anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "my app/.anodizer.yaml" ]
}

@test "config: --config=<p> with a double-quoted path holding a space" {
    _lib 'release --config="my app/.anodizer.yaml"' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "my app/.anodizer.yaml" ]
}

@test "config: the last of several spellings wins" {
    _lib '-f a.yaml release --config b.yaml' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "b.yaml" ]
    _lib '--config=b.yaml release -fa.yaml' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "a.yaml" ]
}

@test "config: a word after -- is an operand" {
    _lib 'release -- -f a.yaml' anodizer_args_config
    [ "$status" -eq 1 ]
    [ -z "$output" ]
}

# ── a cluster of boolean shorts ending in -f ─────────────────────────

@test "config: -qf <p>" {
    _lib '-qf sub/x.yaml check config' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "sub/x.yaml" ]
}

@test "config: -qf<p> attached" {
    _lib '-qfsub/x.yaml check config' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "sub/x.yaml" ]
}

@test "config: -qf=<p>" {
    _lib '-qf=sub/x.yaml check config' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "sub/x.yaml" ]
}

@test "config: -yf <p>" {
    _lib 'bump -yf sub/x.yaml' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "sub/x.yaml" ]
}

@test "config: -qyf <p>" {
    _lib 'bump -qyf sub/x.yaml' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "sub/x.yaml" ]
}

@test "config: -Vf <p> and -hf<p>" {
    _lib '-Vf sub/x.yaml' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "sub/x.yaml" ]
    _lib '-hfsub/x.yaml' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "sub/x.yaml" ]
}

@test "config: -vf <p> is not read, since anodizer has no -v and refuses it" {
    _lib '-vf sub/x.yaml check config' anodizer_args_config
    [ "$status" -eq 1 ]
    [ -z "$output" ]
}

@test "config: -pf <p> is not read, since -p takes f as its value" {
    _lib 'release -pf sub/x.yaml' anodizer_args_config
    [ "$status" -eq 1 ]
    [ -z "$output" ]
}

@test "config: -of x is not read, since -o takes f as its value" {
    _lib 'build -of x' anodizer_args_config
    [ "$status" -eq 1 ]
    [ -z "$output" ]
}

@test "config: a cluster then a later --config -> the later one wins" {
    _lib '-qf a.yaml check config --config other.yaml' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "other.yaml" ]
    _lib '--config other.yaml -qf a.yaml check config' anodizer_args_config
    [ "$status" -eq 0 ]
    [ "$output" = "a.yaml" ]
}

@test "config: a cluster after -- is an operand" {
    _lib 'release -- -qf a.yaml' anodizer_args_config
    [ "$status" -eq 1 ]
    [ -z "$output" ]
}

@test "config: a cluster ending in f with no value and no next word is rc 1" {
    _lib 'check config -qf' anodizer_args_config
    [ "$status" -eq 1 ]
    [ -z "$output" ]
}

@test "config: --dist and other options are not read as -f" {
    _lib 'publish --dist out --force' anodizer_args_config
    [ "$status" -eq 1 ]
    [ -z "$output" ]
}

@test "config: an unclosed quote is rc 2, never read as no config" {
    _lib "-f 'my app/.anodizer.yaml release" anodizer_args_config
    [ "$status" -eq 2 ]
    _lib "-f 'my app/.anodizer.yaml release" anodizer_run_config
    [ "$status" -eq 2 ]
}

# ── resolve_dist_dir: every spelling ─────────────────────────────────

@test "dist: -f<p> attached reads the dist of that config" {
    _lib '-fsub/.anodizer.yaml check config' resolve_dist_dir
    [ "$status" -eq 0 ]
    [ "$output" = "sub/out" ]
}

@test "dist: -f<p> attached naming a parent directory" {
    mkdir -p "${WORKDIR}/A" "${WORKDIR}/B"
    printf 'dist: built\n' > "${WORKDIR}/A/.anodizer.yaml"
    _lib '-f../A/.anodizer.yaml check config' "cd B && resolve_dist_dir"
    [ "$status" -eq 0 ]
    [ "$output" = "../A/built" ]
}

@test "dist: --config=<p> reads the dist of that config" {
    _lib 'release --config=sub/.anodizer.yaml' resolve_dist_dir
    [ "$status" -eq 0 ]
    [ "$output" = "sub/out" ]
}

@test "dist: -f with a single-quoted path holding a space" {
    _lib "-f 'my app/.anodizer.yaml' release" resolve_dist_dir
    [ "$status" -eq 0 ]
    [ "$output" = "my app/out" ]
}

@test "dist: -f with a double-quoted path holding a space" {
    _lib '-f "my app/.anodizer.yaml" release' resolve_dist_dir
    [ "$status" -eq 0 ]
    [ "$output" = "my app/out" ]
}

@test "dist: --dist <p> beats the config's dist" {
    _lib 'continue --dist out' resolve_dist_dir
    [ "$status" -eq 0 ]
    [ "$output" = "out" ]
}

@test "dist: --dist=<p> beats the config's dist" {
    _lib 'publish --dist=out' resolve_dist_dir
    [ "$status" -eq 0 ]
    [ "$output" = "out" ]
}

@test "dist: --dist with a quoted path holding a space, both quote styles" {
    _lib "announce --dist 'my out'" resolve_dist_dir
    [ "$status" -eq 0 ]
    [ "$output" = "my out" ]
    _lib 'announce --dist="my out"' resolve_dist_dir
    [ "$status" -eq 0 ]
    [ "$output" = "my out" ]
}

@test "dist: -f and --dist together -> --dist, read against the workdir" {
    _lib '-f sub/.anodizer.yaml publish --dist out' resolve_dist_dir
    [ "$status" -eq 0 ]
    [ "$output" = "out" ]
    _lib 'publish --dist=out -fsub/.anodizer.yaml' resolve_dist_dir
    [ "$status" -eq 0 ]
    [ "$output" = "out" ]
}

@test "dist: an absolute --dist is echoed as written" {
    _lib 'publish --dist /abs/out' resolve_dist_dir
    [ "$status" -eq 0 ]
    [ "$output" = "/abs/out" ]
}

@test "dist: the last --dist wins" {
    _lib 'publish --dist a --dist=b' resolve_dist_dir
    [ "$status" -eq 0 ]
    [ "$output" = "b" ]
}

@test "dist: an unclosed quote fails with rc 2" {
    _lib "publish --dist 'out" resolve_dist_dir
    [ "$status" -eq 2 ]
    [[ "$output" == *"unclosed ' quote"* ]]
}

# ── scripts/run/resolve-dist-dir.sh ──────────────────────────────────

@test "resolve-dist-dir step: --dist out -> path under the workdir" {
    _script 'continue --dist out' scripts/run/resolve-dist-dir.sh
    [ "$status" -eq 0 ]
    grep -qx 'dist=out' "$GITHUB_OUTPUT"
    grep -qx "path=${WORKDIR}/out" "$GITHUB_OUTPUT"
}

@test "resolve-dist-dir step: -f with a quoted path holding a space" {
    _script '-f "my app/.anodizer.yaml" release' scripts/run/resolve-dist-dir.sh
    [ "$status" -eq 0 ]
    grep -qx "path=${WORKDIR}/my app/out" "$GITHUB_OUTPUT"
}

@test "resolve-dist-dir step: an unclosed quote fails the step" {
    _script "release -f 'x" scripts/run/resolve-dist-dir.sh
    [ "$status" -ne 0 ]
    [[ "$output" == *"unclosed ' quote"* ]]
    ! grep -q '^path=' "$GITHUB_OUTPUT"
}

# ── scripts/run/outputs.sh ───────────────────────────────────────────

_outputs_fixture() {
    mkdir -p "${WORKDIR}/$1"
    printf '[{"name":"%s"}]\n' "$2" > "${WORKDIR}/$1/artifacts.json"
    git -C "$WORKDIR" init -q
    git -C "$WORKDIR" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
    export ANODIZER_STDOUT_LOG="${_TEST_HOME}/stdout.log"
    : > "$ANODIZER_STDOUT_LOG"
}

@test "outputs: continue --dist out reads out/, not the config's dist/" {
    _outputs_fixture out from-out
    mkdir -p "${WORKDIR}/dist"
    printf '[{"name":"from-dist"}]\n' > "${WORKDIR}/dist/artifacts.json"
    _script 'continue --dist out' scripts/run/outputs.sh
    [ "$status" -eq 0 ]
    grep -q '"name":"from-out"' "$GITHUB_OUTPUT"
    ! grep -q 'from-dist' "$GITHUB_OUTPUT"
}

@test "outputs: --dist=out reads out/" {
    _outputs_fixture out from-out
    _script 'publish --dist=out' scripts/run/outputs.sh
    [ "$status" -eq 0 ]
    grep -q '"name":"from-out"' "$GITHUB_OUTPUT"
}

@test "outputs: -f<p> attached reads the dist of that config" {
    _outputs_fixture sub/out from-sub
    _script '-fsub/.anodizer.yaml release' scripts/run/outputs.sh
    [ "$status" -eq 0 ]
    grep -q '"name":"from-sub"' "$GITHUB_OUTPUT"
}

@test "outputs: -f with a single-quoted path holding a space" {
    _outputs_fixture "my app/out" from-space
    _script "-f 'my app/.anodizer.yaml' release" scripts/run/outputs.sh
    [ "$status" -eq 0 ]
    grep -q '"name":"from-space"' "$GITHUB_OUTPUT"
}

# ── scripts/run/attest-subjects.sh ───────────────────────────────────

_attest_fixture() {
    mkdir -p "${WORKDIR}/$1"
    printf '[{"name":"app.tar.gz","digest":{"sha256":"%s"}}]\n' \
        aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa \
        > "${WORKDIR}/$1/attestation-subjects.json"
}

@test "attest: --dist out reads out/" {
    _attest_fixture out
    _script 'continue --dist out' scripts/run/attest-subjects.sh
    [ "$status" -eq 0 ]
    grep -qx "checksums=${WORKDIR}/out/attestation-subjects.sha256" "$GITHUB_OUTPUT"
    grep -qx 'count=1' "$GITHUB_OUTPUT"
}

@test "attest: --dist=out reads out/" {
    _attest_fixture out
    _script 'publish --dist=out' scripts/run/attest-subjects.sh
    [ "$status" -eq 0 ]
    grep -qx 'count=1' "$GITHUB_OUTPUT"
}

@test "attest: -f with a double-quoted path holding a space" {
    _attest_fixture "my app/out"
    _script '-f "my app/.anodizer.yaml" release' scripts/run/attest-subjects.sh
    [ "$status" -eq 0 ]
    grep -qx "checksums=${WORKDIR}/my app/out/attestation-subjects.sha256" "$GITHUB_OUTPUT"
}

# ── scripts/workspace/verify-split.sh ────────────────────────────────

@test "verify-split: -f<p> attached finds the contexts in that config's dist" {
    mkdir -p "${WORKDIR}/sub/out"
    echo '{}' > "${WORKDIR}/sub/out/context.json"
    _script '-fsub/.anodizer.yaml release --merge' scripts/workspace/verify-split.sh
    [ "$status" -eq 0 ]
    [[ "$output" == *"found 1 split context"* ]]
}

@test "verify-split: -f with a single-quoted path holding a space" {
    mkdir -p "${WORKDIR}/my app/out"
    echo '{}' > "${WORKDIR}/my app/out/context.json"
    _script "-f 'my app/.anodizer.yaml' release --merge" scripts/workspace/verify-split.sh
    [ "$status" -eq 0 ]
    [[ "$output" == *"found 1 split context"* ]]
}

@test "verify-split: --dist out finds the contexts in out/" {
    mkdir -p "${WORKDIR}/out"
    echo '{}' > "${WORKDIR}/out/context.json"
    _script 'publish --merge --dist out' scripts/workspace/verify-split.sh
    [ "$status" -eq 0 ]
    [[ "$output" == *"found 1 split context"* ]]
}

# ── scripts/workspace/split-matrix.sh ────────────────────────────────

@test "split-matrix: -f<p> attached is passed on as one --config word" {
    _stub_anodizer '[]'
    _script '-fsub/.anodizer.yaml release --split' scripts/workspace/split-matrix.sh
    [ "$status" -eq 0 ]
    [ "$(cat "$ARGV_LOG")" = $'<--config=sub/.anodizer.yaml>\n<targets>\n<--json>' ]
}

@test "split-matrix: --config=<p> is passed on" {
    _stub_anodizer '[]'
    _script 'release --split --config=sub/.anodizer.yaml' scripts/workspace/split-matrix.sh
    [ "$status" -eq 0 ]
    [ "$(cat "$ARGV_LOG")" = $'<--config=sub/.anodizer.yaml>\n<targets>\n<--json>' ]
}

@test "split-matrix: a single-quoted path holding a space stays one word" {
    _stub_anodizer '[]'
    rm -f "${WORKDIR}/.anodizer.yaml"
    _script "-f 'my app/.anodizer.yaml' release --split" scripts/workspace/split-matrix.sh
    [ "$status" -eq 0 ]
    [[ "$output" != *"emitting an empty matrix"* ]]
    [ "$(cat "$ARGV_LOG")" = $'<--config=my app/.anodizer.yaml>\n<targets>\n<--json>' ]
}

@test "split-matrix: a double-quoted path holding a space stays one word" {
    _stub_anodizer '[]'
    _script '-f "my app/.anodizer.yaml" release --split' scripts/workspace/split-matrix.sh
    [ "$status" -eq 0 ]
    [ "$(cat "$ARGV_LOG")" = $'<--config=my app/.anodizer.yaml>\n<targets>\n<--json>' ]
}

@test "split-matrix: an unclosed quote fails before anodizer runs" {
    _stub_anodizer '[]'
    _script "-f 'my app/.anodizer.yaml release" scripts/workspace/split-matrix.sh
    [ "$status" -ne 0 ]
    [[ "$output" == *"unclosed ' quote"* ]]
    [ ! -s "$ARGV_LOG" ]
}

# ── scripts/keys/apk.sh ──────────────────────────────────────────────

_apk_env() {
    local key="${_TEST_HOME}/apk.rsa"
    openssl genrsa -out "$key" 2048 2>/dev/null
    export RUNNER_TEMP="${_TEST_HOME}/runner-temp"
    mkdir -p "$RUNNER_TEMP"
    export GITHUB_REPOSITORY="owner/repo"
    APK_PRIVATE_KEY_INPUT="$(cat "$key")"
    export APK_PRIVATE_KEY_INPUT
}

@test "apk key: -f<p> attached copies the key into that config's dist" {
    _apk_env
    _script '-fsub/.anodizer.yaml release' scripts/keys/apk.sh
    [ "$status" -eq 0 ]
    [ -s "${WORKDIR}/sub/out/repo-apk-signing-key.rsa.pub" ]
    [ ! -e "${WORKDIR}/dist" ]
}

@test "apk key: -f with a single-quoted path holding a space" {
    _apk_env
    _script "-f 'my app/.anodizer.yaml' release" scripts/keys/apk.sh
    [ "$status" -eq 0 ]
    [ -s "${WORKDIR}/my app/out/repo-apk-signing-key.rsa.pub" ]
}

@test "apk key: -f with a double-quoted path holding a space" {
    _apk_env
    _script '-f "my app/.anodizer.yaml" release' scripts/keys/apk.sh
    [ "$status" -eq 0 ]
    [ -s "${WORKDIR}/my app/out/repo-apk-signing-key.rsa.pub" ]
}

@test "apk key: -f and --dist together -> --dist under the workdir" {
    _apk_env
    _script '-f sub/.anodizer.yaml continue --dist=out' scripts/keys/apk.sh
    [ "$status" -eq 0 ]
    [ -s "${WORKDIR}/out/repo-apk-signing-key.rsa.pub" ]
    [ ! -e "${WORKDIR}/sub/out" ]
}

# ── scripts/run/anodizer.sh ──────────────────────────────────────────

@test "run: a quoted path holding a space reaches anodizer as one word" {
    _stub_anodizer ''
    export ANODIZER_STDOUT_LOG="${_TEST_HOME}/stdout.log"
    _script "-f 'my app/.anodizer.yaml' release --snapshot --release-notes-tmpl \"a b.md\"" scripts/run/anodizer.sh
    [ "$status" -eq 0 ]
    [ "$(cat "$ARGV_LOG")" = $'<-f>\n<my app/.anodizer.yaml>\n<release>\n<--snapshot>\n<--release-notes-tmpl>\n<a b.md>' ]
}

@test "run: an unclosed quote fails before anodizer runs" {
    _stub_anodizer ''
    export ANODIZER_STDOUT_LOG="${_TEST_HOME}/stdout.log"
    _script "-f 'my app/.anodizer.yaml release" scripts/run/anodizer.sh
    [ "$status" -ne 0 ]
    [[ "$output" == *"unclosed ' quote"* ]]
    [ ! -s "$ARGV_LOG" ]
}

@test "run: a retry cleans the --dist directory, not the config's dist" {
    export ANODIZER_STDOUT_LOG="${_TEST_HOME}/stdout.log"
    export ANODIZER_RETRY_DELAY=0
    mkdir -p "${WORKDIR}/dist"
    echo keep > "${WORKDIR}/dist/old"
    cat > "${STUB_BIN}/anodizer" << STUB
#!/usr/bin/env bash
n=\$(( \$(cat '${_TEST_HOME}/attempts' 2>/dev/null || echo 0) + 1 ))
echo "\$n" > '${_TEST_HOME}/attempts'
if [ "\$n" -eq 1 ]; then
    mkdir -p out && echo partial > out/archive.tar.gz
    echo late > dist/new
    exit 1
fi
[ -e out/archive.tar.gz ] && exit 1
exit 0
STUB
    chmod +x "${STUB_BIN}/anodizer"
    _script 'release --snapshot --dist out' scripts/run/anodizer.sh
    [ "$status" -eq 0 ]
    [ "$(cat "${_TEST_HOME}/attempts")" = "2" ]
    [ -e "${WORKDIR}/dist/new" ]
}

@test "run: stateful checks read the words, so a leading space keeps tag --push single-shot" {
    export ANODIZER_STDOUT_LOG="${_TEST_HOME}/stdout.log"
    export ANODIZER_RETRY_DELAY=0
    cat > "${STUB_BIN}/anodizer" << STUB
#!/usr/bin/env bash
n=\$(( \$(cat '${_TEST_HOME}/attempts' 2>/dev/null || echo 0) + 1 ))
echo "\$n" > '${_TEST_HOME}/attempts'
exit 1
STUB
    chmod +x "${STUB_BIN}/anodizer"
    _script $'  tag\t--push' scripts/run/anodizer.sh
    [ "$status" -eq 1 ]
    [ "$(cat "${_TEST_HOME}/attempts")" = "1" ]
}
