#!/bin/bash

# Apply a single FPM php.ini setting using a literal marker, line prefix and replacement line.
change_php_ini() {
    local marker=$1 line_prefix=$2 new_line=$3 message=$4
    local prefix_pattern edit_pattern replacement append_line
    local dir file units unit
    local fixed=0 added=0 patched=0 failed=0
    local -a fpm_dirs=() files=() services=()

    if [[ $(id -u) != 0 ]]; then
        echo "You must be root to execute this script"
        return 1
    fi
    printf '%s\n' "$message"

    prefix_pattern=$(printf '%s\n' "$line_prefix" | sed 's/[][\\.^$*]/\\&/g') || return $?
    edit_pattern=${prefix_pattern//\//\\/}
    replacement=$(printf '%s\n' "$new_line" | sed 's/[\\/&]/\\&/g') || return $?
    append_line=${new_line//\\/\\\\}

    for dir in /etc/php/*/fpm/; do
        [[ -d $dir ]] && fpm_dirs+=("$dir")
    done
    if (( ${#fpm_dirs[@]} )); then
        # Only use the file list if find reached the end successfully.
        mapfile -d '' -t files < <(find "${fpm_dirs[@]}" -type f -name php.ini -print0 && printf '\0')
        (( ${#files[@]} )) && [[ -z ${files[-1]} ]] || return 1
        unset 'files[-1]'
    fi

    for file in "${files[@]}"; do
        [[ -f $file.disable_patching ]] && continue

        if grep -q -- "^$prefix_pattern" "$file"; then
            if grep -qF -- "$marker" "$file"; then
                continue
            elif (( $? != 1 )); then
                failed=1
                continue
            fi
            if (( ! fixed )); then
                echo "== Fixing existing lines"
                fixed=1
            fi
            echo "= Patching $file"
            sed -i "s/^$edit_pattern.*/$replacement/" -- "$file" || { failed=1; continue; }
        elif (( $? == 1 )); then
            if (( ! added )); then
                echo "== Adding missing lines"
                added=1
            fi
            echo "= Patching $file"
            if [[ -s $file ]]; then
                sed -i -e "s/.*$edit_pattern.*//" -e "\$a\\$append_line" -- "$file"
            else
                printf '%s\n' "$new_line" >> "$file"
            fi || { failed=1; continue; }
        else
            failed=1
            continue
        fi
        patched=1
    done

    if (( patched )); then
        echo "== Restarting all PHP-FPM services"
        units=$(systemctl list-units --full --type=service --all --plain --no-legend 'php*-fpm.service') || return $?
        while read -r unit _; do
            [[ $unit == php*-fpm.service ]] && services+=("$unit")
        done <<< "$units"
        if (( ${#services[@]} )); then
            systemctl restart "${services[@]}" || return $?
        fi
        (( ! failed )) && echo "=== Everything done."
    elif (( ! failed )); then
        echo "=== Everything is already correct."
    fi
    return "$failed"
}
