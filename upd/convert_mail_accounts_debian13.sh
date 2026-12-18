#!/bin/bash
# Convert myVesta Exim and Dovecot tables after a Debian 12 to 13 upgrade.
set -euo pipefail
shopt -s nullglob dotglob
umask 077
export LC_ALL=C

home_root=/home
backup_root=/root
version_file=/etc/debian_version

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

mode=${1:---dry-run}
(( $# <= 1 )) || die "Usage: $0 [--dry-run | --apply]"
case "$mode" in
    --dry-run|--apply) ;;
    -h|--help) echo "Usage: $0 [--dry-run | --apply] (default: --dry-run)"; exit 0 ;;
    *) die "Usage: $0 [--dry-run | --apply]" ;;
esac
(( EUID == 0 )) || die "Run as root to inspect all mail domains"
if [[ $mode == --apply ]]; then
    release=$(<"$version_file")
    [[ ${release%%.*} == 13 ]] || die "--apply requires Debian 13"
fi
exec 9<"$0"
flock -n 9 || die "Another mail migration is running"

# Keep file operations relative to the verified physical directory.
enter_domain() {
    cd -P -- "$1" && [[ $PWD == "$1" ]]
}

regular_table() {
    [[ ! -L $1 && -f $1 && $(stat -c %h -- "$1") == 1 ]]
}

# Only the private work directory receives table contents. Pass names through
# ENVIRON so awk does not expand backslash escapes in them.
convert_table() {
    local input=$1 output=$2 name=$3 newline=0 last
    last=$(tail -c 1 -- "$input")
    if [[ -s $input && -z $last ]]; then newline=1; fi
    OWNER="$user" DOMAIN="$domain" STORAGE="$storage" TABLE="$name" \
    awk -F: -v newline="$newline" '
        function invalid(reason) {
            printf "Invalid %s line %d: %s\n", table, NR, reason > "/dev/stderr"
            exit 1
        }
        BEGIN {
            OFS = ":"
            table = ENVIRON["TABLE"]
            home = "/home/" ENVIRON["OWNER"]
            base = home "/mail/" ENVIRON["STORAGE"] "/"
        }
        {
            if (index($0, sprintf("%c", 0))) invalid("NUL byte")
            cr = sub(/\r$/, "") ? "\r" : ""
            if ($0 !~ /^[[:space:]]*(#|$)/) {
                if ($1 == "" || $1 == "." || $1 == ".." || $1 ~ /\// ||
                    seen[$1]++ || $3 != ENVIRON["OWNER"] || $4 != "mail")
                    invalid("invalid or duplicate mailbox")
                box = base $1
                if (table == "passwd") {
                    if ((NF != 7 && NF != 8) || $2 == "" || $5 != "" || $7 !~ /^[0-9]+$/)
                        invalid("unexpected fields")
                    quota = "userdb_quota_storage_size=" $7 "M"
                    if (NF == 7 && $6 == home) {
                        $6 = box
                        $8 = quota
                        changed++
                    } else if (NF != 8 || $8 != quota) {
                        invalid("unexpected path or quota")
                    } else if ($6 != box) {
                        # Earlier edits could store the Unicode domain here.
                        if ($6 != (home "/mail/" ENVIRON["DOMAIN"] "/" $1))
                            invalid("unexpected mailbox path")
                        $6 = box
                        changed++
                    }
                } else {
                    if (NF != 5 || $2 != $1 || ($5 != home && $5 != box))
                        invalid("unexpected accounts fields")
                    if ($5 == home) {
                        $5 = box
                        changed++
                    }
                }
            }
            printf "%s%s%s", (NR > 1 ? "\n" : ""), $0, cr
        }
        END {
            if (newline) printf "\n"
            print changed + 0 > "/dev/fd/3"
        }
    ' "$input" > "$output" 3>"$work/count" || die "Cannot convert $directory/$name"
}

# Recheck both metadata and contents before committing or undoing a change.
replace_table() (
    local index=$1 expected=$2 replacement=$3 file=${files[$1]} pending
    local name=${file##*/}
    enter_domain "${file%/*}" || return 1
    pending=$(mktemp .myvesta-mail-XXXXXXXX) || return 1
    trap 'rm -f -- "$pending"' EXIT
    cp --remove-destination -pT -- "$replacement" "$pending" || return 1
    regular_table "$name" &&
        [[ $(stat -c '%u:%g:%a' -- "$name") == "${attributes[index]}" ]] &&
        dd if="$name" iflag=nofollow,nonblock status=none | cmp -s -- "$expected" - ||
        { echo "File changed during conversion: $file" >&2; return 1; }
    mv -fT -- "$pending" "$name"
)

files=()
attributes=()
completed=0
backup=
work=$(mktemp -d "$backup_root/.myvesta-mail-work-XXXXXXXX")
finish() {
    local status=$? i
    trap - EXIT
    trap '' HUP INT TERM
    if (( status != 0 )); then
        for ((i=completed-1; i>=0; i--)); do
            replace_table "$i" "$work/new.$i" "$work/old.$i" ||
                echo "Check ${files[i]} manually against $backup" >&2
        done
    fi
    rm -rf -- "$work"
    exit "$status"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM

domains=0
rows=0
[[ -d $home_root ]] || die "Missing $home_root"
for mail in "$home_root"/*/conf/mail; do
    [[ -d $mail ]] || continue
    enter_domain "$mail" || die "Refusing redirected mail configuration: $mail"
    user=${mail%/conf/mail}
    user=${user##*/}
    for directory in "$mail"/*; do
        [[ ! -L $directory ]] || die "Refusing linked domain configuration: $directory"
        [[ -d $directory ]] || continue
        enter_domain "$directory" || die "Unexpected directory target: $directory"
        [[ -e passwd || -L passwd || -e accounts || -L accounts ]] || continue
        (( ++domains ))
        domain=${directory##*/}
        storage=$domain
        if [[ $domain == *[![:print:]]* ]]; then
            storage=$(LC_ALL=C.UTF-8 idn -t --quiet -a -- "$domain") || die "Invalid domain: $domain"
        fi
        [[ -n $storage && $storage != *[![:graph:]]* && $storage != *[:/]* ]] ||
            die "Invalid mail storage domain: $domain"
        for name in passwd accounts; do
            i=${#files[@]}
            old=$work/old.$i
            new=$work/new.$i
            regular_table "$name" || die "Expected a single regular file: $directory/$name"
            cp -pP -- "$name" "$old"
            regular_table "$old" || die "Table changed during inspection: $directory/$name"
            convert_table "$old" "$new" "$name"
            count=$(<"$work/count")
            [[ $count =~ ^[0-9]+$ ]] || die "Cannot count changes for $directory/$name"
            if (( count == 0 )); then
                rm -- "$old" "$new"
                continue
            fi
            printf '%s/%s: %d rows to convert\n' "$directory" "$name" "$count"
            (( rows += count ))
            files+=("$directory/$name")
            attributes+=("$(stat -c '%u:%g:%a' -- "$old")")
            cp --attributes-only --preserve=mode,ownership -- "$old" "$new"
        done
    done
done

printf 'Checked %d domains. Changes: %d files, %d rows.\n' "$domains" "${#files[@]}" "$rows"
if [[ $mode == --dry-run ]]; then
    echo "Dry run. No files changed."
    exit 0
fi
(( rows > 0 )) || exit 0

# Finish every backup before replacing the first live file.
backup=$(mktemp -d "$backup_root/myvesta-mail-deb13-XXXXXXXX")
echo "Backup: $backup"
for i in "${!files[@]}"; do
    target="$backup/home/${files[i]#"$home_root"/}"
    mkdir -p -- "${target%/*}"
    cp -p -- "$work/old.$i" "$target"
done
for i in "${!files[@]}"; do
    replace_table "$i" "$work/old.$i" "$work/new.$i" || die "Cannot replace ${files[i]}"
    (( ++completed ))
done
echo "Converted $completed files."
