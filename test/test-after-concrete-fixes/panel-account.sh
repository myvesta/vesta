#!/bin/bash
# No account, service, system crontab or sudo changes.
set -eo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export VESTA=$tmp
source func/panel-account.sh
# Load just the record reader and cron renderers. Redirect all generated paths.
mkdir -p "$tmp/etc/cron.d" "$tmp/var/spool/cron/crontabs" "$tmp/data/upgrades"
sed -n '/^read_cron_record()/,/^# User format validator/p' func/main.sh |
    sed -e "s|/etc/cron.d|$tmp/etc/cron.d|g" -e "s|/var/spool/cron|$tmp/var/spool/cron|g" > "$tmp/cron.sh"
source "$tmp/cron.sh"
chown() { :; }
check_result() { echo "$*" >&2; exit 1; }
E_DISK=13 E_PARSING=12

for version in 8 9 10 11 12 13; do
    dir=install/debian/$version/sudo
    [[ ! -e $dir/admin ]]
    grep -Eq '^adminmyvesta +ALL=NOPASSWD:/usr/local/vesta/bin/\*$' "$dir/adminmyvesta"
    ! grep -Eq '^admin[[:space:]]' "$dir/adminmyvesta" || exit 1
done
for config in src/deb/for-download/nginx/*.conf; do
    grep -Eq '^user[[:space:]]+adminmyvesta;' "$config"
done
[[ $(grep -c ' = adminmyvesta$' src/deb/for-download/php/php-fpm.conf) == 4 ]]
printf 'user admin admin; # panel\nlisten 12345 ssl;\n' > "$tmp/nginx"
sed 's/adminmyvesta/admin/g' src/deb/for-download/php/php-fpm.conf > "$tmp/fpm"
configure_panel_workers "$tmp/nginx" "$tmp/fpm"
configure_panel_workers "$tmp/nginx" "$tmp/fpm"
grep -Fxq 'user adminmyvesta; # panel' "$tmp/nginx"
grep -Fxq 'listen 12345 ssl;' "$tmp/nginx"
cmp "$tmp/fpm" src/deb/for-download/php/php-fpm.conf
echo 'group = other' >> "$tmp/fpm"
if configure_panel_workers "$tmp/nginx" "$tmp/fpm"; then exit 1; fi

job() {
    echo "JOB='$1' MIN='*/5' HOUR='*' DAY='*' MONTH='*' WDAY='*' CMD='$2' SUSPENDED='${3:-no}' TIME='01:00:00' DATE='2025-01-01'"
}
USER_DATA=$tmp
echo "CRON_REPORTS='no'" > "$tmp/user.conf"
cmd='sudo /usr/local/vesta/bin/v-update-sys-queue backup'
job 1 "$cmd" > "$tmp/cron.conf"
job 2 "$cmd extra" >> "$tmp/cron.conf"
job 3 'sudo /usr/local/vesta/bin/v-backup-users' yes >> "$tmp/cron.conf"
job 4 'echo user-task' >> "$tmp/cron.conf"
job 5 'sudo /usr/local/vesta/bin/v-list-users' >> "$tmp/cron.conf"
system=$tmp/etc/cron.d/myvesta-panel
spool=$tmp/var/spool/cron/crontabs
user=admin
sync_cron_jobs
[[ ! -e $system && $(wc -l < "$spool/admin") == 4 ]]
touch "$tmp/data/upgrades/panel-account"
sync_cron_jobs
[[ $(wc -l < "$spool/admin") == 3 && $(wc -l < "$system") == 3 ]]
grep -Fxq '*/5 * * * * root /usr/local/vesta/bin/v-update-sys-queue backup' "$system"
grep -Fxq "*/5 * * * * $cmd extra" "$spool/admin"
render_panel_cron "$tmp/cron.conf" "$tmp/managed" > "$tmp/rendered"
cmp "$system" "$tmp/rendered"
[[ $(cat "$tmp/managed") == "*/5 * * * * $cmd" ]]
user=customer
sync_cron_jobs
[[ $(wc -l < "$spool/customer") == 4 ]]
cmp "$system" "$tmp/rendered"
user=admin
job 1 "$cmd" yes > "$tmp/cron.conf"
sync_cron_jobs
[[ ! -s $spool/admin && $(wc -l < "$system") == 2 ]]
echo 'invalid record' >> "$tmp/cron.conf"
if render_panel_cron "$tmp/cron.conf" >/dev/null; then exit 1; fi

# Redirect the rollback handler to synthetic files and stub account/service tools.
sed -n '/^rollback() {/,/^}/p' upd/migrate_panel_account.sh > "$tmp/rollback.sh"
source "$tmp/rollback.sh"
backup=$tmp/rollback
mkdir "$backup"
old=$tmp/old new=$tmp/new marker=$tmp/marker cron=$tmp/cron spool=$tmp/spool
nginx=$tmp/nginx fpm=$tmp/fpm rotate=$tmp/rotate php_log=$tmp/log ajax=$tmp/ajax
touch "$marker" "$cron" "$new" "$backup/cron-changed"
for file in sudoers crontab nginx.conf php-fpm.conf logrotate; do
    echo "$file" > "$backup/$file"
done
running=yes changed=yes created=yes
systemctl() { echo "$*" >> "$tmp/actions"; }
userdel() { echo "$1" >> "$tmp/actions"; }
status=0
( trap rollback EXIT; exit 17 ) 2>"$tmp/diagnostics" || status=$?
[[ $status == 17 && ! -e $marker && ! -e $cron && ! -e $new ]]
cmp "$old" "$backup/sudoers"
cmp "$spool" "$backup/crontab"
cmp "$nginx" "$backup/nginx.conf"
cmp "$fpm" "$backup/php-fpm.conf"
cmp "$rotate" "$backup/logrotate"
printf 'stop vesta\nstart vesta\nadminmyvesta\n' | cmp - "$tmp/actions"

mkdir "$tmp/archives"
archive=$tmp/archives/fixture.2025-01-01_12-30-00.tar
touch "$archive" "$tmp/archives/other.tar" "$tmp/archives/other.2025-01-01_12-30-00.tar"
stat() {
    if [[ $1 == -c ]]; then echo admin:fixture:1; else command stat "$@"; fi
}
chown() { echo "$*" >> "$tmp/transfers"; }
migrate_panel_archives "$tmp/archives" "$tmp/manifest"
[[ $(cat "$tmp/transfers") == "-h --from=admin adminmyvesta $archive" ]]
echo "Panel account fixtures passed"
