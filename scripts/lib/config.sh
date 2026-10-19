#!/usr/bin/env bash
# shellcheck shell=bash
# Anodizer config discovery + dist-dir resolution, shared by every script
# that reads or writes the build output tree.
#
# The anodizer binary discovers six config filenames — YAML and TOML — in
# a fixed priority order (crates/cli/src/pipeline/config_loader.rs in the
# anodizer repo). Probing a subset here would silently degrade
# TOML-configured projects, so the candidate list and order must mirror
# the binary exactly.
#
# Source-and-call:
#
#   source "${GITHUB_ACTION_PATH}/scripts/lib/config.sh"
#   cfg=$(find_anodizer_config)   # first match in binary order; rc=1 if none
#   cfg=$(anodizer_run_config)    # the -f/--config in $ANODIZER_ARGS, else the above
#   dist=$(resolve_dist_dir)      # that config's `dist`, default "dist", under its directory

ANODIZER_CONFIG_CANDIDATES=(
    .anodizer.yaml
    .anodizer.yml
    .anodizer.toml
    anodizer.yaml
    anodizer.yml
    anodizer.toml
)

# Echo the first config candidate present in the current directory.
# Returns 1 (echoing nothing) when no config exists.
find_anodizer_config() {
    local candidate
    for candidate in "${ANODIZER_CONFIG_CANDIDATES[@]}"; do
        if [ -f "$candidate" ]; then
            echo "$candidate"
            return 0
        fi
    done
    return 1
}

# True when the config file (`$1`) is TOML, by extension — the same
# dispatch the binary uses.
anodizer_config_is_toml() {
    case "$1" in
        *.toml) return 0 ;;
        *) return 1 ;;
    esac
}

# Echo the top-level `dist` value from config `$1` (YAML `dist:` /
# TOML `dist =`), comments and quotes stripped. Echoes nothing when unset.
anodizer_config_dist_value() {
    local cfg="$1" d=""
    if anodizer_config_is_toml "$cfg"; then
        # TOML top-level keys must precede the first table header, so the
        # scan stops at the first `[...]` line — a `dist =` inside a table
        # like `[archives]` must never be mistaken for the top-level key.
        d=$(sed -n '/^[[:space:]]*\[/q;p' "$cfg" \
            | grep -E '^dist[[:space:]]*=' | head -1 \
            | sed -E 's/^dist[[:space:]]*=[[:space:]]*//')
    else
        d=$(grep -E '^dist:' "$cfg" | head -1 \
            | sed -E 's/^dist:[[:space:]]*//')
    fi
    d="${d%%#*}"
    d=$(echo "$d" | tr -d '"' | tr -d "'" | xargs)
    if [ -n "$d" ]; then
        echo "$d"
    fi
}

# Echo the config path named by `-f <path>`, `-f=<path>`, `--config <path>`
# or `--config=<path>` in $ANODIZER_ARGS (the action's `args` input), the
# last one when several are given. Returns 1 (echoing nothing) when none is.
anodizer_args_config() {
    local args=() tok path="" i=0 n
    read -ra args <<< "${ANODIZER_ARGS:-}"
    n=${#args[@]}
    while [ "$i" -lt "$n" ]; do
        tok="${args[$i]}"
        case "$tok" in
            --config=*) path="${tok#--config=}" ;;
            -f=*) path="${tok#-f=}" ;;
            -f | --config)
                i=$((i + 1))
                [ "$i" -lt "$n" ] && path="${args[$i]}"
                ;;
        esac
        i=$((i + 1))
    done
    [ -n "$path" ] || return 1
    echo "$path"
}

# Echo the config the anodizer run reads: the one `-f`/`--config` names,
# else the first candidate in the current directory. Returns 1 when neither.
anodizer_run_config() {
    anodizer_args_config || find_anodizer_config
}

# Echo the dist directory the anodizer run will use. anodizer changes into
# the directory of its config before it runs, so a relative `dist` (the
# configured value, else the default "dist") is joined to that directory;
# an absolute one is echoed as written. With no `-f`, the config sits in the
# current directory and the value is echoed unchanged.
resolve_dist_dir() {
    local cfg d="" dir
    if cfg=$(anodizer_run_config); then
        if [ -f "$cfg" ]; then
            d=$(anodizer_config_dist_value "$cfg")
        fi
        dir=$(dirname "$cfg")
    else
        dir=.
    fi
    d="${d:-dist}"
    case "$d" in
        /*) echo "$d" ;;
        *)
            if [ "$dir" = "." ]; then
                echo "$d"
            else
                echo "${dir%/}/${d}"
            fi
            ;;
    esac
}
