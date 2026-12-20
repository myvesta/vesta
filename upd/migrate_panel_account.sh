#!/bin/bash
# Run explicitly as root after deploying the matching myVesta sources.
set -eo pipefail
export LC_ALL=C PATH=/usr/sbin:/usr/bin:/sbin:/bin VESTA=/usr/local/vesta
umask 077

fail() { echo "Panel migration: $*" >&2; exit 1; }
[[ $EUID == 0 ]] || fail "run as root"
[[ $# == 0 || ( $# == 1 && $1 == --check ) ]] || fail "usage: $0 [--check]"
exec 9>/run/lock/myvesta-panel-account.lock
flock -n 9 || fail "migration already running"
source "$VESTA/func/main.sh"
source "$VESTA/func/panel-account.sh"

nginx=$VESTA/nginx/conf/nginx.conf
fpm=$VESTA/php/etc/php-fpm.conf
policy=$VESTA/install/debian/13/sudo/adminmyvesta
old=/etc/sudoers.d/admin
new=/etc/sudoers.d/adminmyvesta
marker=$VESTA/data/upgrades/panel-account
cron=/etc/cron.d/myvesta-panel
spool=/var/spool/cron/crontabs/admin
rotate=/etc/logrotate.d/vesta
ajax=$VESTA/data/panel-tmp
php_log=$VESTA/log/fpm-php.log

check_identity() {
    [[ $(id -gn adminmyvesta) == adminmyvesta &&
       $(getent passwd adminmyvesta | cut -d: -f6-) == /nonexistent:/usr/sbin/nologin &&
       $(passwd -S adminmyvesta | awk '{print $2}') == L &&
       ! -e $VESTA/data/users/adminmyvesta ]] || fail "unexpected service account"
}

check_policy() {
    visudo -cq
    sudo -n -l -U adminmyvesta "$VESTA/bin/v-list-users" >/dev/null || fail "panel sudo policy inactive"
    if sudo -n -l -U admin "$VESTA/bin/v-list-users" >/dev/null 2>&1; then
        fail "admin still has a separate sudo grant"
    fi
}

if [[ -f $marker ]]; then
    check_identity
    [[ ! -e $old && -f $new && -f $cron ]] || fail "incomplete panel migration"
    check_policy
    grep -Eq "^[[:space:]]*user[[:space:]]+adminmyvesta[[:space:]]*;" "$nginx" &&
        [[ $(grep -Ec "^[[:space:]]*(user|group|listen\.owner|listen\.group)[[:space:]]*=[[:space:]]*adminmyvesta\b" "$fpm") == 4 ]] ||
        fail "check the installed panel worker configurations"
    echo "Panel account already migrated."
    exit 0
fi

for path in "$nginx" "$fpm" "$policy" "$old" "$spool" "$VESTA/data/users/admin/cron.conf"; do
    [[ -f $path && ! -L $path ]] || fail "expected regular file: $path"
done
for path in "$new" "$cron" "$VESTA/data/users/adminmyvesta" "$marker"; do
    [[ ! -e $path && ! -L $path ]] || fail "already exists: $path"
done
for path in "$VESTA/data/sessions" "$VESTA/log" "$ajax" "$php_log" "$VESTA/web/inc/login_url.php" "$rotate"; do
    [[ ! -L $path ]] || fail "unexpected symbolic link: $path"
done
if getent passwd adminmyvesta >/dev/null || getent group adminmyvesta >/dev/null; then
    fail "adminmyvesta user or group already exists"
fi
id admin >/dev/null
# A hard link could change the ownership of a file outside the panel tree.
linked=$(find -P "$VESTA" -type f -links +1 \( -user admin -o -group admin \
    -o -path "$php_log" -o -path "$VESTA/web/inc/login_url.php" \) -print -quit)
[[ -z $linked ]] || fail "review hard-linked panel files before migrating"
visudo -cq
visudo -cqf "$policy"
# Do not silently discard local grants or transfer them to a service identity.
sed 's/adminmyvesta/admin/g' "$policy" | cmp -s - "$old" ||
    fail "review custom $old before replacing it with the standard myVesta policy"

backup=$(mktemp -d /root/myvesta-panel.XXXXXXXX)
trap 'rm -r -- "$backup"' EXIT
cp -a "$nginx" "$fpm" "$backup/"
cp -a "$old" "$backup/sudoers"
cp -a "$spool" "$backup/crontab"
if [[ -f $rotate ]]; then cp -a "$rotate" "$backup/logrotate"; fi
cp -a "$nginx" "$backup/nginx.new"
cp -a "$fpm" "$backup/fpm.new"
configure_panel_workers "$backup/nginx.new" "$backup/fpm.new" || fail "unsupported panel configuration"
touch "$backup/managed"
render_panel_cron "$VESTA/data/users/admin/cron.conf" "$backup/managed" > "$backup/cron.new" ||
    fail "invalid admin cron records"
while IFS= read -r line; do
    grep -Fqx -- "$line" "$backup/crontab" || fail "admin crontab differs from panel records"
done < "$backup/managed"
grep -Fvx -f "$backup/managed" "$backup/crontab" > "$backup/crontab.new" || [[ $? == 1 ]]
if grep -q 'sudo .*vesta/bin/' "$backup/crontab.new"; then
    echo "Warning: custom sudo jobs remain unprivileged in admin's crontab." >&2
fi

if [[ ${1:-} == --check ]]; then
    echo "Preflight passed. No account or service changes."
    exit 0
fi

running=no
systemctl is-active --quiet vesta && running=yes
created=no
changed=no
rollback() {
    local status=$?
    trap - EXIT
    set +e
    echo "Migration failed. Restoring configuration from $backup" >&2
    if [[ $changed == yes ]]; then
        systemctl stop vesta
        rm -f "$marker" "$cron" "$new"
        cp -a "$backup/sudoers" "$old"
        if [[ -f $backup/cron-changed ]]; then
            cp -a "$backup/crontab" "$spool"
            touch "$(dirname "$spool")"
        fi
        cp -a "$backup/nginx.conf" "$nginx"
        cp -a "$backup/php-fpm.conf" "$fpm"
        if [[ -f $backup/logrotate ]]; then cp -a "$backup/logrotate" "$rotate"; fi
        if [[ -f $backup/owners ]]; then
            while IFS= read -r -d '' entry; do
                owner=${entry%% *}
                entry=${entry#* }
                path=${entry#* }
                chown -h "$owner" "$path"
                if [[ ! -L $path ]]; then chmod "${entry%% *}" "$path"; fi
            done < "$backup/owners"
        fi
        if [[ -f $backup/new-log ]]; then rm -f "$php_log"; fi
        if [[ -f $backup/new-ajax ]]; then rmdir "$ajax"; fi
        if [[ $running == yes ]]; then systemctl start vesta; fi
    fi
    if [[ $created == yes ]]; then userdel adminmyvesta; fi
    exit "$status"
}
echo "Migration files: $backup"
trap rollback EXIT
trap 'exit 1' HUP INT TERM
/usr/sbin/useradd --system --user-group --no-create-home --home-dir /nonexistent \
    --shell /usr/sbin/nologin --comment "myVesta panel" adminmyvesta
created=yes
check_identity
changed=yes
if [[ $running == yes ]]; then systemctl stop vesta; fi

# Include nginx temp directories and any additional locally owned objects.
# Record numeric IDs and modes for rollback. Never follow links to hosted data.
[[ -e $php_log ]] || touch "$backup/new-log"
[[ -e $ajax ]] || touch "$backup/new-ajax"
find -P "$VESTA" \( -user admin -o -group admin -o -path "$VESTA/log" \
    -o -path "$php_log" -o -path "$ajax" -o -path "$VESTA/data/sessions" \
    -o -path "$VESTA/web/inc/login_url.php" \) -printf '%U:%G %m %p\0' > "$backup/owners"
find -P "$VESTA" -user admin -execdir chown -h --from=admin adminmyvesta -- {} +
find -P "$VESTA" -group admin -execdir chown -h --from=:admin :adminmyvesta -- {} +
prepare_panel_files
migrate_panel_archives /backup "$backup/owners"
if [[ -f $rotate ]]; then
    sed -i -E 's/^([[:space:]]*create 0600) root root$/\1/' "$rotate"
fi
cp -a "$backup/nginx.new" "$nginx"
cp -a "$backup/fpm.new" "$fpm"
"$VESTA/nginx/sbin/vesta-nginx" -t
"$VESTA/php/sbin/vesta-php" -t -y "$fpm"

cmp -s "$spool" "$backup/crontab" || fail "admin crontab changed during migration"
crontab -u admin "$backup/crontab.new"
touch "$backup/cron-changed"
install -o root -g root -m 0440 "$policy" "$new"
rm "$old"
check_policy
install -o root -g root -m 0644 "$backup/cron.new" "$cron"
mkdir -p "$VESTA/data/upgrades"
touch "$marker"
if [[ $running == yes ]]; then
    systemctl start vesta
    systemctl is-active --quiet vesta
    [[ $(stat -c %U:%G /run/vesta-php.sock) == adminmyvesta:adminmyvesta ]] || fail "unexpected FPM socket owner"
fi
trap - EXIT HUP INT TERM
echo "Panel account migration complete. Backup: $backup"
