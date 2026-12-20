# Shared by the installer and the explicit panel account migration.
# Only replace the shipped identities. Preserve ports, socket paths and tuning.
configure_panel_workers() {
    local nginx=$1 fpm=$2 key
    sed -Ei 's/^([[:space:]]*user[[:space:]]+)admin([[:space:]]+admin)?([[:space:]]*;)/\1adminmyvesta\3/' "$nginx" &&
        grep -Eq '^[[:space:]]*user[[:space:]]+adminmyvesta[[:space:]]*;' "$nginx" || return 1
    sed -Ei 's/^([[:space:]]*(user|group|listen\.owner|listen\.group)[[:space:]]*=[[:space:]]*)admin([[:space:]]*(;.*)?)$/\1adminmyvesta\3/' "$fpm" || return 1
    for key in user group 'listen\.owner' 'listen\.group'; do
        [[ $(grep -Ec "^[[:space:]]*$key[[:space:]]*=" "$fpm") == 1 ]] &&
            grep -Eq "^[[:space:]]*$key[[:space:]]*=[[:space:]]*adminmyvesta[[:space:]]*(;.*)?$" "$fpm" || return 1
    done
}

prepare_panel_files() {
    # Do not let a worker replace log files opened by root.
    install -d -m 0700 -o adminmyvesta -g adminmyvesta "$VESTA/data/sessions" &&
        install -d -m 2750 -o root -g adminmyvesta "$VESTA/data/panel-tmp" &&
        install -d -m 0750 -o root -g adminmyvesta "$VESTA/log" &&
        touch "$VESTA/log/fpm-php.log" &&
        chown adminmyvesta:adminmyvesta "$VESTA/log/fpm-php.log" &&
        chmod 0600 "$VESTA/log/fpm-php.log" || return 1
    if [[ -f $VESTA/web/inc/login_url.php ]]; then
        chown adminmyvesta:adminmyvesta "$VESTA/web/inc/login_url.php" &&
            chmod 0600 "$VESTA/web/inc/login_url.php" || return 1
    fi
}

# The internal nginx download location maps to /backup, even with remote storage.
# Only transfer myVesta archives with the original owner and matching user group.
migrate_panel_archives() {
    local directory=$1 manifest=$2 archive name account
    [[ -d $directory ]] || return 0
    for archive in "$directory"/*.tar; do
        [[ -f $archive && ! -L $archive ]] || continue
        name=${archive##*/}
        [[ $name =~ ^([[:alnum:]_.-]+)\.[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}\.tar$ ]] || continue
        account=${BASH_REMATCH[1]}
        [[ $(stat -c %U:%G:%h "$archive") == "admin:$account:1" ]] || continue
        stat --printf="%u:%g %a %n\\0" "$archive" >> "$manifest"
        chown -h --from=admin adminmyvesta "$archive"
    done
}
