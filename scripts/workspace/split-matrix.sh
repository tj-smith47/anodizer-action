#!/usr/bin/env bash
# Emit a JSON matrix of { os, target, artifact } derived from anodizer's
# configured build targets, for consumers that fan out build jobs from
# `.anodizer.yaml`.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/gha.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/config.sh"

anodizer::verb Deriving "build matrix from anodizer targets"

command -v anodizer > /dev/null 2>&1 \
    || gha_fail "split-matrix: anodizer not found on PATH — the install step must run before the matrix can be derived"

# A quote left open in the args fails the step here, before anodizer runs.
anodizer_args_words

# A config named by -f/--config in the action's args is the one anodizer
# reads, so it is passed on to `anodizer targets`.
config_flags=()
if cfg=$(anodizer_args_config); then
    config_flags+=(--config="$cfg")
fi

# No config and no Cargo.toml fallback means there are no targets to derive
# — an `install-only: true` step in a config-less workdir is a legitimate
# "just install the binary" use, not a probe failure.
if ! anodizer_run_config > /dev/null && [ ! -f Cargo.toml ]; then
    anodizer::warn "no anodizer config (or Cargo.toml fallback) in the workdir; emitting an empty matrix"
    gha_set_output matrix ""
    exit 0
fi

# stderr flows to the CI log so a config error is debuggable; an empty
# matrix is emitted only when the tool legitimately reports no targets.
targets=$(anodizer "${config_flags[@]}" targets --json) \
    || gha_fail "split-matrix: 'anodizer targets --json' failed — cannot derive the build matrix"
gha_set_output matrix "$targets"
anodizer::ok "build matrix derived from anodizer targets --json"
