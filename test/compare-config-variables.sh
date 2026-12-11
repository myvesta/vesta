#!/usr/bin/env bash
# Usage: bash test/compare-config-variables.sh [directory containing conf/ and data/]
# Use trusted copies: eval executes each line as shell code.

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd) || exit 2
root=${1:-${VESTA:-$repo}}
if (( $# == 0 )) && [[ -z $VESTA && ! -d $root/conf && ! -d $root/data ]]; then
    root=$repo/example-of-linux-root-folder/usr/local/vesta
fi
if (( $# > 1 )) || [[ ! -d $root/conf || ! -d $root/data ]]; then
    printf 'Usage: %s [directory containing conf/ and data/]\n' "$0" >&2
    exit 2
fi

# Load just the function under test. Sourcing all of main.sh requires an
# installed Vesta and its error handler writes to the installation's log.
source <(sed -n '/^parse_config_variables() {$/,/^}$/p' "$repo/func/main.sh")
declare -F parse_config_variables >/dev/null || exit 2
E_INVALID=2
check_result() {
    if (( $1 != 0 )); then
        printf '%s\n' "$2" >&2
        exit "$1"
    fi
}

capture() {
    # Both invocations start without the previous invocation's results.
    unset eval_state parser_state eval_status parser_status
    "$1" "$2" </dev/null >&2
    set -- "$?"

    local __snapshot_name
    while IFS= read -r __snapshot_name; do
        case $__snapshot_name in
            # Bash bookkeeping varies with the process, time or last regex.
            _|BASHPID|BASH_ARGC|BASH_ARGV|BASH_COMMAND|BASH_CMDS|BASH_LINENO|\
            BASH_MONOSECONDS|BASH_REMATCH|EPOCHREALTIME|EPOCHSECONDS|LINENO|\
            PIPESTATUS|RANDOM|SECONDS|SRANDOM|__snapshot_name) continue ;;
        esac
        declare -p "$__snapshot_name"
    done < <(compgen -v)
    return "$1"
}

set -o pipefail
shopt -s lastpipe
files=0
lines=0
find "$root/conf" "$root/data" -type f -name '*.conf' -print0 | LC_ALL=C sort -z |
while IFS= read -r -d '' file; do
    ((files++))
    number=0
    while IFS= read -r line || [[ -n $line ]]; do
        ((number++))
        ((lines++))
        eval_state=$(capture eval "$line")
        eval_status=$?
        parser_state=$(capture parse_config_variables "$line")
        parser_status=$?
        if (( eval_status != parser_status )) || [[ -z $eval_state || -z $parser_state || $eval_state != "$parser_state" ]]; then
            printf '%s:%d: %s\n' "$file" "$number" "$line" >&2
            printf 'Exit status: eval=%d parse_config_variables=%d\n' "$eval_status" "$parser_status" >&2
            if [[ -n $eval_state && -n $parser_state ]]; then
                diff -U0 --label eval --label parse_config_variables \
                    <(printf '%s\n' "$eval_state") <(printf '%s\n' "$parser_state") >&2
            else
                printf 'A shell exited before its variables could be compared.\n' >&2
            fi
            exit 1
        fi
    done < "$file" || exit 2
done || exit 2
printf 'OK: %d lines in %d .conf files\n' "$lines" "$files"
