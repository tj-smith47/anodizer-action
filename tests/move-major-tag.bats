#!/usr/bin/env bats
# move-major-tag.bats — tests for scripts/release/move-major-tag.sh, which the
# Release and Update Major Tag workflows run to point vN at a commit. Runs the
# REAL script against a local bare remote.

load test_helper

setup() {
    common_setup
    REMOTE="${_TEST_HOME}/remote.git"
    WORK="${_TEST_HOME}/work"
    git init -q --bare "$REMOTE"
    git init -q -b master "$WORK"
    git -C "$WORK" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m one
    FIRST="$(git -C "$WORK" rev-parse HEAD)"
    git -C "$WORK" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m two
    SECOND="$(git -C "$WORK" rev-parse HEAD)"
    git -C "$WORK" push -q "$REMOTE" master
}
teardown() { common_teardown; }

MOVE="scripts/release/move-major-tag.sh"

_move() {
    (cd "$WORK" && MAJOR_TAG_REMOTE="$REMOTE" bash "${REPO_ROOT}/${MOVE}" "$@")
}

@test "the tag is created at the commit, then moved to a later and back to an earlier one" {
    run _move v1 "$FIRST"
    [ "$status" -eq 0 ]
    [ "$(git -C "$REMOTE" rev-parse refs/tags/v1)" = "$FIRST" ]

    run _move v1 "$SECOND"
    [ "$status" -eq 0 ]
    [ "$(git -C "$REMOTE" rev-parse refs/tags/v1)" = "$SECOND" ]

    run _move v1 "$FIRST"
    [ "$status" -eq 0 ]
    [ "$(git -C "$REMOTE" rev-parse refs/tags/v1)" = "$FIRST" ]
}

@test "a tag that is not vN is refused before any push" {
    for tag in v1.2.3 1 master "v1;x" ""; do
        run _move "$tag" "$FIRST"
        [ "$status" -eq 2 ]
        [[ "$output" == *"must be of the form vN"* ]]
    done
    [ -z "$(git -C "$REMOTE" tag)" ]
}

@test "a commit that is not a full sha is refused before any push" {
    for commit in HEAD master "${FIRST:0:7}" ""; do
        run _move v1 "$commit"
        [ "$status" -eq 2 ]
        [[ "$output" == *"full 40-hex sha"* ]]
    done
    [ -z "$(git -C "$REMOTE" tag)" ]
}

@test "the default remote without the deploy key is refused, naming the environment" {
    run env -u MAJOR_TAG_REMOTE -u MAJOR_TAG_DEPLOY_KEY GITHUB_REPOSITORY=o/r \
        bash "${REPO_ROOT}/${MOVE}" v1 "$FIRST"
    [ "$status" -eq 2 ]
    [[ "$output" == *"MAJOR_TAG_DEPLOY_KEY is empty"* ]]
    [[ "$output" == *"'release' environment"* ]]
}

@test "both workflows move the tag through the script, in the release environment" {
    for wf in release.yml update-major-tag.yml; do
        path="${REPO_ROOT}/.github/workflows/${wf}"
        grep -q "bash ${MOVE}" "$path"
        grep -q "environment: release" "$path"
        grep -q 'MAJOR_TAG_DEPLOY_KEY: ${{ secrets.MAJOR_TAG_DEPLOY_KEY }}' "$path"
        ! grep -q "richardsimko/update-tag" "$path"
    done
}
