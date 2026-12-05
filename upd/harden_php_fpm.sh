#!/bin/bash

if [ -f /usr/local/vesta/data/upgrades/fix-php-fpm-sockets-permissions ]; then
    echo "== PHP-FPM sockets permissions already hardened"
    exit 0
fi

# Harden Debian PHP-FPM installations and the templates used on domain rebuild.
set -euo pipefail
shopt -s nullglob
export LC_ALL=C

templates=/usr/local/vesta/data/templates/web
api_prefix=/root/.myvesta-opcache-api/
umask 077
exec 9<"$0"
flock -x 9
work=$(mktemp -d)
files=()
restart_failed=
pending=

# Keep the originals for the current PHP version until its restart succeeds.
finish() {
    local status=$? i
    trap - EXIT
    set +e
    if (( status != 0 )); then
        for ((i=${#files[@]}-1; i>=0; i--)); do
            cp --preserve=all -- "$work/$i" "${files[i]}" || {
                echo "Restore ${files[i]} manually from $work/$i" >&2
                exit 1
            }
        done
        if [[ -n $restart_failed ]]; then
            systemctl restart "$restart_failed" || echo "Check $restart_failed manually" >&2
        fi
    fi
    if [[ -n $pending ]]; then rm -f -- "$pending"; fi
    rm -rf -- "$work"
    exit "$status"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM

harden_ini() {
    awk -v prefix="$api_prefix" '
        BEGIN {
            print "opcache.validate_permission=1"
            print "opcache.validate_root=1"
            print "opcache.restrict_api=" prefix
            print "apc.enabled=0"
        }
        /^[[:space:]]*(opcache\.(validate_permission|validate_root|restrict_api)|apc\.enabled)[[:space:]]*=/ { next }
        { print }
    ' "$1"
}

harden_pools() {
    # Process each pool separately. Apache trigger scripts embed the pool in a
    # quoted pool_conf assignment, including under names like hosting.sh.
    awk -v script="$2" '
        function flush(    i, line) {
            for (i = 1; i <= count; i++) {
                line = lines[i]
                if (unix_socket && line ~ /^[[:space:]]*listen\.(owner|group|mode|acl_users|acl_groups)[[:space:]]*=/) continue
                if (line ~ /^[[:space:]]*php_(admin_)?(value|flag)\[(opcache\.(validate_permission|validate_root|restrict_api)|apc\.enabled)\][[:space:]]*=/) continue
                print line
                if (unix_socket && line ~ /^[[:space:]]*listen[[:space:]]*=/) {
                    print "listen.owner = www-data"
                    print "listen.group = www-data"
                    print "listen.mode = 0600"
                }
            }
            count = unix_socket = 0
        }
        script && /^[[:space:]]*pool_conf="\[/ { inside = 1 }
        script && inside && /^"[[:space:]]*$/ { flush(); inside = 0 }
        script && !inside { print; next }
        /^[[:space:]]*\[/ { flush() }
        /^[[:space:]]*listen[[:space:]]*=/ {
            unix_socket = ($0 ~ /=[[:space:]]*\/(var\/)?run\/php\/[^;[:space:]]+\.sock[[:space:]]*(;.*)?$/)
            if (!unix_socket) print "Review listener in " FILENAME ": " $0 > "/dev/stderr"
        }
        { lines[++count] = $0 }
        END { flush() }
    ' "$1"
}

update_file() {
    local file target
    file=$1
    shift
    target=$(readlink -e -- "$file")
    "$@" > "$work/new"
    if cmp -s -- "$target" "$work/new"; then return; fi
    echo "Updating $file"
    cp --preserve=all -- "$target" "$work/${#files[@]}"
    pending=$(mktemp -- "${target}.XXXXXX")
    cp --preserve=all -- "$target" "$pending"
    cat "$work/new" > "$pending"
    files+=("$target")
    mv -fT -- "$pending" "$target"
    pending=
}

for phpdir in /etc/php/*; do
    [ -d "$phpdir/fpm/conf.d" ] || continue
    [ -f "$phpdir/mods-available/ffi.ini" ] || continue

    print_debug=1
    if [ ! -f "$phpdir/mods-enabled/ffi.ini" ]; then
        print_debug=0
    fi

    if [ $print_debug -eq 1 ]; then
        echo "Disabling FFI for PHP $phpversion FPM"
    fi

    phpversion="${phpdir##*/}"
    phpdismod -v "$phpversion" -s fpm ffi || echo "Failed to disable FFI for PHP $phpversion FPM" >&2
done

for file in "$templates"/apache2/*.sh; do
    if grep -Eq '^[[:space:]]*pool_conf="\[' "$file"; then
        update_file "$file" harden_pools "$file" 1
    elif grep -Eq '^[[:space:]]*listen[[:space:]]*=' "$file"; then
        echo "Review custom pool generator $file" >&2
    fi
done
for file in "$templates"/{php-fpm,php5-fpm}/socket.tpl; do
    [[ -f $file ]] || continue
    update_file "$file" harden_pools "$file" 0
done
files=()

for ini in /etc/php/*/fpm/php.ini /etc/php/*/fpm/php-ioncube.ini /etc/php5/fpm/php.ini; do
    [[ -f $ini ]] || continue
    fpm=${ini%/*}
    version=${fpm%/fpm}
    version=${version##*/}
    service=php$version-fpm
    binary=/usr/sbin/php-fpm$version
    if [[ $version == php5 ]]; then
        service=php5-fpm
        binary=/usr/sbin/php5-fpm
    fi
    iouncube=0
    if [[ -e $fpm/php-ioncube.ini ]]; then
        #echo "Review the separate ionCube FPM configuration in $fpm/php-ioncube.ini" >&2
        iouncube=1
        service="php$version-fpm-ioncube"
    fi
    # Debian scans conf.d after php.ini. Report conflicting local overrides
    # without editing shared mods-available files used by other SAPIs.
    for extra in "$fpm"/conf.d/*.ini; do
        awk -v prefix="$api_prefix" -F= '
            { key = $1; gsub(/[[:space:]]/, "", key)
              value = $2; sub(/;.*/, "", value); gsub(/[[:space:]"]/, "", value) }
            (key ~ /^opcache\.validate_(permission|root)$/ && tolower(value) !~ /^(1|on|true|yes)$/) ||
            (key == "opcache.restrict_api" && value != prefix) ||
            (key == "apc.enabled" && tolower(value) !~ /^(0|off|false|no)$/) {
                print "Conflicting " key " in " FILENAME ":" FNR > "/dev/stderr"; exit 1
            }
        ' "$extra"
    done
    update_file "$ini" harden_ini "$ini"
    for file in "$fpm"/pool.d/*.conf "$fpm"/pool.d-ioncube/*.conf; do
        update_file "$file" harden_pools "$file" 0
    done
    if (( ${#files[@]} )); then
        if systemctl is-active --quiet "$service"; then
            if [ -x "$binary" ]; then
                if [ $iouncube -eq 0 ]; then
                    echo "=== Executing: $binary -t"
                    "$binary" -t
                    restart_failed=$service
                    systemctl restart "$service"
                    restart_failed=
                else
                    echo "=== Restarting $service"
                    systemctl restart "$service"
                    restart_failed=
                fi
            else
                echo "=== $binary is not executable"
            fi
        else
            status=$?
            case $status in
                3|4) echo "$service is inactive or not installed. Changes apply at its next start." ;;
                *) echo "Cannot determine state of $service" >&2; exit "$status" ;;
            esac
        fi
        files=()
    fi
done

if [ ! -d "/usr/local/vesta/data/upgrades" ]; then
    mkdir -p /usr/local/vesta/data/upgrades
fi

touch /usr/local/vesta/data/upgrades/fix-php-fpm-sockets-permissions
echo "== PHP-FPM sockets permissions hardened"
exit 0
