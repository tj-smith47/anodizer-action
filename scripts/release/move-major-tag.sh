#!/usr/bin/env bash
# Point a floating major tag (vN) at a commit.
#
# The repository's tag ruleset refuses every update of refs/tags/v* except
# from a bypass actor, and GITHUB_TOKEN is not one. The push therefore goes
# over ssh with a deploy key, which the ruleset lists as a bypass. The key
# lives in the `release` environment, readable only by jobs running from
# master.
#
# Usage: move-major-tag.sh <vN> <40-hex commit>
# Env:
#   MAJOR_TAG_DEPLOY_KEY  private deploy key (required for the default remote)
#   MAJOR_TAG_REMOTE      remote to push to
#                         (default: git@github.com:$GITHUB_REPOSITORY.git)
set -euo pipefail

major="${1:-}"
commit="${2:-}"

if [[ ! "$major" =~ ^v[0-9]+$ ]]; then
    echo "move-major-tag: the tag must be of the form vN (e.g. v1), got: '$major'" >&2
    exit 2
fi
if [[ ! "$commit" =~ ^[0-9a-f]{40}$ ]]; then
    echo "move-major-tag: the commit must be a full 40-hex sha, got: '$commit'" >&2
    exit 2
fi

if [ -n "${MAJOR_TAG_REMOTE:-}" ]; then
    remote="$MAJOR_TAG_REMOTE"
else
    if [ -z "${GITHUB_REPOSITORY:-}" ]; then
        echo "move-major-tag: set MAJOR_TAG_REMOTE or GITHUB_REPOSITORY" >&2
        exit 2
    fi
    if [ -z "${MAJOR_TAG_DEPLOY_KEY:-}" ]; then
        echo "move-major-tag: MAJOR_TAG_DEPLOY_KEY is empty; the job must run in the 'release' environment, which holds it" >&2
        exit 2
    fi
    remote="git@github.com:${GITHUB_REPOSITORY}.git"
fi

if [ -n "${MAJOR_TAG_DEPLOY_KEY:-}" ]; then
    keydir="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/major-tag.XXXXXX")"
    trap 'rm -rf "$keydir"' EXIT
    (
        umask 077
        printf '%s\n' "$MAJOR_TAG_DEPLOY_KEY" > "$keydir/key"
    )
    # GitHub's published ed25519 host key, pinned so the push cannot be
    # answered by another host:
    # https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints
    printf '%s\n' \
        "github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl" \
        > "$keydir/known_hosts"
    export GIT_SSH_COMMAND="ssh -i $keydir/key -o IdentitiesOnly=yes -o BatchMode=yes -o UserKnownHostsFile=$keydir/known_hosts -o StrictHostKeyChecking=yes"
fi

git push --quiet --force "$remote" "${commit}:refs/tags/${major}"
echo "moved ${major} to ${commit}" >&2
