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
#   anodizer_args_words           # $ANODIZER_ARGS split into ANODIZER_ARGV; rc=2 on a bad quote
#   cfg=$(anodizer_run_config)    # the -f/--config in $ANODIZER_ARGS, else the above
#   dist=$(resolve_dist_dir)      # --dist in the args, else that config's `dist`
#                                 # (default "dist") under its directory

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

# Split $ANODIZER_ARGS (the action's `args` input) into the array
# ANODIZER_ARGV, the words anodizer is run with. Whitespace separates words
# outside quotes; '…' and "…" quote a word, so a path holding a space stays
# one word; inside "…" a backslash escapes only `"` and `\`. Nothing is
# expanded or globbed, and a backslash outside quotes is kept as written so a
# Windows path such as C:\proj\.anodizer.yaml reaches anodizer unchanged.
# Returns 2 with a message on stderr for an unclosed quote.
anodizer_args_words() {
    local s="${ANODIZER_ARGS:-}" word="" quote="" c next i=0 n have=0
    n=${#s}
    ANODIZER_ARGV=()
    while [ "$i" -lt "$n" ]; do
        c="${s:i:1}"
        if [ "$quote" = "'" ]; then
            if [ "$c" = "'" ]; then quote=""; else word+="$c"; fi
        elif [ "$quote" = '"' ]; then
            next="${s:i+1:1}"
            if [ "$c" = '"' ]; then
                quote=""
            elif [ "$c" = '\' ] && { [ "$next" = '"' ] || [ "$next" = '\' ]; }; then
                word+="$next"
                i=$((i + 1))
            else
                word+="$c"
            fi
        else
            case "$c" in
                ' ' | $'\t' | $'\n' | $'\r')
                    if [ "$have" = 1 ]; then
                        ANODIZER_ARGV+=("$word")
                        word=""
                        have=0
                    fi
                    ;;
                "'" | '"') quote="$c" have=1 ;;
                *) word+="$c" have=1 ;;
            esac
        fi
        i=$((i + 1))
    done
    if [ -n "$quote" ]; then
        echo "anodizer args: unclosed ${quote} quote in: ${s}" >&2
        return 2
    fi
    if [ "$have" = 1 ]; then
        ANODIZER_ARGV+=("$word")
    fi
    return 0
}

# Echo the value of the last occurrence of an option in ANODIZER_ARGV, read
# the way clap reads it: `<long> <v>`, `<long>=<v>`, and for a short option
# `<short> <v>`, `<short>=<v>` and `<short><v>`, also at the end of a
# cluster of anodizer's boolean shorts (`-qf p`, `-qfp`, `-qf=p`; the
# booleans are -q, -y, -h and -V). A cluster holding another letter
# (`-vf`, which clap refuses, or `-pf`, where -p takes the rest as its
# value) names no option. Options after `--` are operands. $1 is the long
# name (`--config`), $2 the short one or empty. Returns 1 when the option
# is absent, 2 when the args do not parse.
anodizer_args_option() {
    local long="$1" short="${2:-}" tok value="" found=0 i=0 n
    local cluster="^-[qyhV]+${short#-}(.*)\$"
    anodizer_args_words || return 2
    n=${#ANODIZER_ARGV[@]}
    while [ "$i" -lt "$n" ]; do
        tok="${ANODIZER_ARGV[$i]}"
        if [ "$tok" = "--" ]; then
            break
        elif [ "$tok" = "$long" ] || { [ -n "$short" ] && [ "$tok" = "$short" ]; }; then
            i=$((i + 1))
            if [ "$i" -lt "$n" ]; then
                value="${ANODIZER_ARGV[$i]}"
                found=1
            fi
        elif [ "${tok#"$long"=}" != "$tok" ]; then
            value="${tok#"$long"=}"
            found=1
        elif [ -n "$short" ] && [ "${tok#"$short"}" != "$tok" ] && [ "${tok:0:2}" != "--" ]; then
            value="${tok#"$short"}"
            value="${value#=}"
            found=1
        elif [ -n "$short" ] && [[ "$tok" =~ $cluster ]]; then
            if [ -n "${BASH_REMATCH[1]}" ]; then
                value="${BASH_REMATCH[1]#=}"
                found=1
            elif [ $((i + 1)) -lt "$n" ]; then
                i=$((i + 1))
                value="${ANODIZER_ARGV[$i]}"
                found=1
            fi
        fi
        i=$((i + 1))
    done
    [ "$found" = 1 ] && [ -n "$value" ] || return 1
    printf '%s\n' "$value"
}

# Echo the config path `-f`/`--config` names in $ANODIZER_ARGS, the last one
# when several are given. Returns 1 (echoing nothing) when none is, 2 when
# the args do not parse.
anodizer_args_config() {
    anodizer_args_option --config -f
}

# Echo the dist directory `--dist` names in $ANODIZER_ARGS (publish,
# continue and announce take it), the last one when several are given.
# Returns 1 when none is, 2 when the args do not parse.
anodizer_args_dist() {
    anodizer_args_option --dist
}

# Echo the config the anodizer run reads: the one `-f`/`--config` names,
# else the first candidate in the current directory. Returns 1 when neither.
anodizer_run_config() {
    local rc=0
    anodizer_args_config || rc=$?
    case "$rc" in
        0) return 0 ;;
        1) find_anodizer_config ;;
        *) return "$rc" ;;
    esac
}

# Echo the dist directory the anodizer run will use. anodizer changes into
# the directory of its config before it runs, so a relative `dist` (the
# configured value, else the default "dist") is joined to that directory;
# an absolute one is echoed as written. With no `-f`, the config sits in the
# current directory and the value is echoed unchanged. A `--dist` in the
# args wins: anodizer reads a path flag against the directory it was started
# in, the workdir, so that value is echoed as written. Returns 2 when the
# args do not parse.
resolve_dist_dir() {
    local cfg d="" dir rc=0
    d=$(anodizer_args_dist) || rc=$?
    case "$rc" in
        0) echo "$d"; return 0 ;;
        1) d="" ;;
        *) return "$rc" ;;
    esac
    rc=0
    cfg=$(anodizer_run_config) || rc=$?
    [ "$rc" -le 1 ] || return "$rc"
    if [ "$rc" = 0 ]; then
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
