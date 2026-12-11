#!/bin/bash

favourite_sections=(USER WEB DNS DNS_REC MAIL MAIL_ACC DB CRON BACKUP IP PACKAGE FIREWALL)

is_favourite_section() {
    local section
    for section in "${favourite_sections[@]}"; do
        if [[ $section == "$1" ]]; then
            return 0
        fi
    done
    return 1
}

validate_favourite() {
    local section=$1 object=$2

    is_favourite_section "$section" || check_result "$E_INVALID" "invalid favourites section"
    case $section in
        MAIL_ACC) is_email_format_valid "$object" ;;
        CRON|DNS_REC) is_int_format_valid "$object" 'id' ;;
        *)
            if [[ ! $object =~ ^[-[:alnum:]_.]+$ ]]; then
                check_result "$E_INVALID" "invalid favourites object format"
            fi
            ;;
    esac
}

lock_favourites() {
    # Lock the directory so replacing favourites.conf keeps the same lock.
    exec {favourites_lock}< "$USER_DATA" && flock -x "$favourites_lock" ||
        check_result "$E_DISK" "could not lock favourites"
}

load_favourites() {
    local section line file="$USER_DATA/favourites.conf"
    # Accept legacy spaces and pipes only as literal data in stored values.
    local assignment="^([A-Z_]+)='([-[:alnum:]_.@%+,| ]*)'$"

    for section in "${favourite_sections[@]}"; do
        printf -v "$section" '%s' ''
    done
    [[ -e $file ]] || return 0

    while IFS= read -r line || [[ -n $line ]]; do
        if [[ $line =~ $assignment ]] && is_favourite_section "${BASH_REMATCH[1]}"; then
            printf -v "${BASH_REMATCH[1]}" '%s' "${BASH_REMATCH[2]}"
        fi
    done < "$file" || check_result "$E_DISK" "could not read favourites"
}

save_favourites() {
    local section tmp
    local -a entries=()

    for section in "${favourite_sections[@]}"; do
        entries+=("$section" "${!section}")
    done
    tmp=$(mktemp "$USER_DATA/.favourites.XXXXXXXX") ||
        check_result "$E_DISK" "could not create temporary favourites file"

    if ! printf "%s='%s'\n" "${entries[@]}" > "$tmp" ||
        ! chmod 640 -- "$tmp" ||
        ! mv -fT -- "$tmp" "$USER_DATA/favourites.conf"; then
        rm -f -- "$tmp"
        check_result "$E_DISK" "could not save favourites"
    fi
}
