#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
source_dir=${VESTA_TEST_SOURCE:-$repo}
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
VESTA=$(realpath -- "$fixture")
export VESTA REAL_TAR REAL_GZIP
REAL_TAR=$(command -v tar)
REAL_GZIP=$(command -v gzip)
export PATH="$VESTA/bin:$PATH" LC_ALL=C ALLOW_BACKUP_ANYTIME=1 NOW=1

domain=site.example.test
data="$VESTA/data/users/fixture"
home="$VESTA/home/fixture"
mail="$home/mail/$domain"
linked="$VESTA/secondary/fixture/mail/$domain/linked"
mkdir -p "$VESTA"/{bin,conf,etc,func,log,data/queue,data/users/admin} \
    "$data"/{mail,ssl} "$home"/{conf/web,conf/mail,files,web/"$domain"/public_html} \
    "$home/conf/mail/$domain" "$mail/local" "$linked"

fixture_include='s@^(source )/usr/local/vesta/(.*)$@\1"$VESTA/\2"@'
sed -E -e "$fixture_include" -e '/^source \/etc\/profile$/d' \
    -e 's@/etc/(passwd|shadow|group)@"$VESTA/etc/\1"@g' \
    "$source_dir/bin/v-backup-user" > "$VESTA/bin/v-backup-user"
sed -E "$fixture_include" "$source_dir/func/main.sh" > "$VESTA/func/main.sh"
cp "$source_dir/func/"{db,domain,error}.sh "$VESTA/func/"

cat > "$VESTA/conf/vesta.conf" <<'EOF'
HOMEDIR="$VESTA/home"
ADDITIONAL_HOME_MOUNT_POINT="$VESTA/secondary"
BACKUP_SYSTEM=local
BACKUP="$VESTA/backup"
WEB_SYSTEM=apache2
MAIL_SYSTEM=exim4
SENDMAIL=/bin/true
EOF
printf "BACKUPS='5'\nSUSPENDED='no'\nU_DISK='0'\nU_BACKUPS='0'\nCONTACT='fixture@example.test'\n" > "$data/user.conf"
cp "$data/user.conf" "$VESTA/data/users/admin/user.conf"
printf "DOMAIN='%s' SUSPENDED='no' TPL='default' SSL='no'\n" "$domain" > "$data/web.conf"
printf "DOMAIN='%s' SUSPENDED='no'\n" "$domain" > "$data/mail.conf"
printf "ACCOUNT='local'\nACCOUNT='linked'\n" > "$data/mail/$domain.conf"
touch "$VESTA/etc/"{passwd,shadow,group} "$VESTA/data/queue/backup.pipe" \
    "$home/conf/web/$domain.apache2.conf" "$home/conf/mail/$domain/config"
for dir in "$home/web/$domain/public_html" "$home/files" "$mail/local" "$linked"; do
    printf 'fixture payload\n' > "$dir/marker"
done

# Write real archives and inject missing inputs or a status at the payload tar calls.
cat > "$VESTA/bin/tar" <<'EOF'
#!/usr/bin/env bash
args=("$@")
if [[ $1 == --ignore-failed-read ]]; then shift; fi
case "$1" in
    --anchored|--no-unquote)
        if [[ ${TAR_MISSING_MEMBER:-0} == 1 ]]; then args+=(missing-fixture); fi
        "$REAL_TAR" "${args[@]}" || exit "$?"
        case "$TAR_STATUS" in
            1) echo 'tar: fixture: file changed as we read it' >&2 ;;
            2) echo 'tar: fixture: Write error' >&2 ;;
        esac
        exit "$TAR_STATUS"
        ;;
    *) exec "$REAL_TAR" "${args[@]}" ;;
esac
EOF
cat > "$VESTA/bin/gzip" <<'EOF'
#!/usr/bin/env bash
"$REAL_GZIP" "$@" || exit "$?"
if [[ "$1" == -9 ]]; then exit "$GZIP_STATUS"; fi
EOF
cat > "$VESTA/bin/sudo" <<'EOF'
#!/usr/bin/env bash
[[ $1 == -u && $2 == fixture && $3 == -- ]] || exit 2
if [[ "$SUDO_STATUS" != 0 ]]; then exit "$SUDO_STATUS"; fi
shift 3
exec "$@"
EOF
printf '#!/usr/bin/env bash\necho "$1" > "$VESTA/owner"\n' > "$VESTA/bin/chown"
chmod +x "$VESTA/bin/"{tar,gzip,sudo,chown}

run_backup() {
    local label=$1 expected=$2 actual=0
    rm -rf -- "$VESTA/backup"
    rm -f -- "$data/backup.conf"
    TAR_STATUS=$3 GZIP_STATUS=$4 SUDO_STATUS=$5 bash "$VESTA/bin/v-backup-user" fixture > "$VESTA/output" 2>&1 || actual=$?
    if [[ "$actual" != "$expected" ]]; then
        cat "$VESTA/output" >&2
        printf '%s: expected exit %s, got %s\n' "$label" "$expected" "$actual" >&2
        exit 1
    fi
    printf 'OK: %s (exit %s)\n' "$label" "$actual"
}

check_payload() {
    local archive=$1 member=$2 path=$3
    "$REAL_TAR" -xOf "$archive" "$member" | "$REAL_TAR" -xzOf - "$path" | \
        cmp - <(printf 'fixture payload\n')
}

run_backup 'changing web, home and local mailbox files' 0 1 0 0
test "$(grep -cF 'file changed as we read it' "$VESTA/output")" -eq 3
archive=$(find "$VESTA/backup" -name 'fixture.*.tar')
grep -Fq "BACKUP='$(basename -- "$archive")'" "$data/backup.conf"
check_payload "$archive" "./web/$domain/domain_data.tar.gz" ./public_html/marker
check_payload "$archive" ./user_dir/files.tar.gz files/marker
check_payload "$archive" "./mail/$domain/accounts.tar.gz" local/marker

grep -Fxq admin:fixture "$VESTA/owner"
mkdir -p "$VESTA/data/upgrades"
touch "$VESTA/data/upgrades/panel-account"
ln -s -- "$linked" "$mail/linked"
run_backup 'changing files in a mix of local and linked mailboxes' 0 1 0 0
grep -Fxq adminmyvesta:fixture "$VESTA/owner"
test "$(grep -cF 'file changed as we read it' "$VESTA/output")" -eq 4
archive=$(find "$VESTA/backup" -name 'fixture.*.tar')
check_payload "$archive" "./mail/$domain/accounts.tar.gz" local/marker
check_payload "$archive" "./mail/$domain/accounts.tar.gz" linked/marker

TAR_MISSING_MEMBER=1 run_backup 'missing web, home, local and linked mailbox entries' 0 0 0 0
test "$(grep -cF 'missing-fixture: Warning:' "$VESTA/output")" -eq 4
archive=$(find "$VESTA/backup" -name 'fixture.*.tar')
grep -Fq "BACKUP='$(basename -- "$archive")'" "$data/backup.conf"
check_payload "$archive" "./web/$domain/domain_data.tar.gz" ./public_html/marker
check_payload "$archive" ./user_dir/files.tar.gz files/marker
check_payload "$archive" "./mail/$domain/accounts.tar.gz" local/marker
check_payload "$archive" "./mail/$domain/accounts.tar.gz" linked/marker

for failure in 'fatal-tar 2 0 0' 'failed-gzip 1 1 0' 'failed-sudo 0 0 1'; do
    read -r label tar_status gzip_status sudo_status <<< "$failure"
    run_backup "$label" 10 "$tar_status" "$gzip_status" "$sudo_status"
    grep -Fq 'Cannot back up web directory' "$VESTA/output"
    test ! -e "$data/backup.conf"
    test -z "$(find "$VESTA/backup" -mindepth 1 ! -name fixture.log)"
done
