#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
source_dir=${VESTA_TEST_SOURCE:-$repo}
mode=${1:-}
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
export VESTA="$fixture"
export PATH="$VESTA/bin:$PATH"
queue="$VESTA/data/queue/backup.pipe"
user_data="$VESTA/data/users/fixture"
home="$VESTA/home/fixture"
archive=fixture.2026-01-01_00-00-00.tar
missing_archive=missing.2026-01-01_00-00-00.tar
mkdir -p "$VESTA"/{backup,bin,conf,func,log,data/queue,archive/pam,archive/user_dir,payload/'fixture files'} \
    "$user_data" "$home"

# Use the real CLI code with all writable paths under the fixture.
fixture_include='s@^(source )/usr/local/vesta/(.*)$@\1"$VESTA/\2"@'
for command in v-update-sys-queue v-schedule-user-backup v-schedule-user-restore v-backup-user v-restore-user; do
    sed -E -e "$fixture_include" -e '/^source \/etc\/profile$/d' \
        "$source_dir/bin/$command" > "$VESTA/bin/$command"
    chmod +x "$VESTA/bin/$command"
done
sed -E "$fixture_include" "$source_dir/func/main.sh" > "$VESTA/func/main.sh"
cp "$source_dir/func/"{db,domain,error,ip,rebuild}.sh "$VESTA/func/"
cat > "$VESTA/conf/vesta.conf" <<'EOF'
HOMEDIR="$VESTA/home"
BACKUP_SYSTEM=local
BACKUP="$VESTA/backup"
BACKUP_DISK_LIMIT=101
BACKUP_LA_LIMIT=999
SENDMAIL=/bin/true
EOF
cat > "$VESTA/bin/sudo" <<'EOF'
#!/usr/bin/env bash
[[ $1 == -u && $2 == fixture && $3 == -- ]] || exit 2
shift 3
exec "$@"
EOF
for command in chown v-update-user-counters v-update-sys-ip-counters; do
    printf '#!/usr/bin/env bash\nexit 0\n' > "$VESTA/bin/$command"
    chmod +x "$VESTA/bin/$command"
done
chmod +x "$VESTA/bin/sudo"
printf "BACKUPS='5'\nSUSPENDED='no'\nCONTACT='fixture@example.test'\n" > "$user_data/user.conf"
printf 'fixture:x:1000:1000::/home/fixture:/bin/bash\n' > "$VESTA/archive/pam/passwd"
printf 'restored payload\n' > "$VESTA/payload/fixture files/marker"
tar -czf "$VESTA/archive/user_dir/fixture files.tar.gz" -C "$VESTA/payload" 'fixture files'
tar -cf "$VESTA/backup/$archive" -C "$VESTA/archive" ./pam ./user_dir
touch "$queue"

expect_status() {
    local expected=$1 actual=0
    shift
    "$@" > "$VESTA/output" 2>&1 || actual=$?
    if [ "$actual" -ne "$expected" ]; then
        cat "$VESTA/output" >&2
        printf '%s: expected exit %s, got %s\n' "$*" "$expected" "$actual" >&2
        exit 1
    fi
    printf '%s -> %s\n' "$*" "$actual"
}

expect_status 0 v-schedule-user-backup fixture
expect_status 4 v-schedule-user-backup fixture
expect_status 0 v-schedule-user-restore fixture "$archive" no no no no no 'fixture files'
expect_status 4 v-schedule-user-restore fixture "$archive" no no no no no 'fixture files'
test "$(wc -l < "$queue")" -eq 2

# The backup is disabled after scheduling. This early exit returns zero.
sed -i "s/^BACKUPS=.*/BACKUPS='0'/" "$user_data/user.conf"
expect_status 0 v-backup-user fixture no
expect_status 3 v-backup-user missing no
expect_status 3 v-restore-user missing "$missing_archive" no no no no no no
grep -Fq "backup $missing_archive doesn't exist" "$VESTA/output"

cat >> "$queue" <<'EOF'
bash -c 'printf "failed\n" >> "$VESTA/order"; exit 7'
v-restore-user missing missing.2026-01-01_00-00-00.tar no no no no no no >> "$VESTA/queued-restore" 2>&1
printf '%s\n' succeeded >> "$VESTA/order"
EOF
expect_status 0 v-update-sys-queue backup
cmp "$home/fixture files/marker" "$VESTA/payload/fixture files/marker"
test "$(stat -c %a "$home/tmp")" = 700
test "$(grep -Fc "backup $missing_archive doesn't exist" "$VESTA/queued-restore")" -eq 1
cmp "$VESTA/order" <(printf 'failed\nsucceeded\n')
remaining=0
repetitions=1
if [ "$mode" = --baseline ]; then
    remaining=4
    repetitions=2
fi
test "$(wc -l < "$queue")" -eq "$remaining"
printf 'First dispatch restored the payload and left %s queue rows\n' "$remaining"
expect_status 0 v-update-sys-queue backup
test "$(grep -Fc failed "$VESTA/order")" -eq "$repetitions"
test "$(grep -Fc succeeded "$VESTA/order")" -eq "$repetitions"
test "$(grep -Fc "backup $missing_archive doesn't exist" "$VESTA/queued-restore")" -eq "$repetitions"
printf 'Executions of each synthetic job and the failed restore after two dispatches: %s\n' "$repetitions"

# Direct restore still removes its pending queue entry as well as restoring files.
: > "$queue"
sed -i "s/^BACKUPS=.*/BACKUPS='5'/" "$user_data/user.conf"
expect_status 0 v-schedule-user-restore fixture "$archive" no no no no no 'fixture files'
rm -- "$home/fixture files/marker"
expect_status 0 v-restore-user fixture "$archive" no no no no no 'fixture files'
cmp "$home/fixture files/marker" "$VESTA/payload/fixture files/marker"
test ! -s "$queue"

# Non-backup queues still execute as Bash files and retain their contents.
printf 'printf "%%s\\n" restart >> "$VESTA/order"\n' > "$VESTA/data/queue/restart.pipe"
expect_status 0 v-update-sys-queue restart
test -s "$VESTA/data/queue/restart.pipe"
test "$(grep -Fc restart "$VESTA/order")" -eq 1
[ "$mode" != --baseline ] || exit 0

# A later command can see that each earlier job has already been removed.
cat > "$queue" <<'EOF'
exit 7
test "$(wc -l < "$VESTA/data/queue/backup.pipe")" -eq 1 && touch "$VESTA/removed-on-return"
EOF
expect_status 0 v-update-sys-queue backup
test -e "$VESTA/removed-on-return"
test ! -s "$queue"

printf 'touch "$VESTA/no-final-newline"' > "$queue"
expect_status 0 v-update-sys-queue backup
test -e "$VESTA/no-final-newline"
test ! -s "$queue"

# Hold a job open while a second worker and an enqueuer run.
cat > "$VESTA/bin/hold-job" <<'EOF'
#!/usr/bin/env bash
printf 'held\n' >> "$VESTA/order"
for ((attempt=0; attempt<250; attempt++)); do
    [ ! -e "$VESTA/release" ] || exit 7
    sleep 0.02
done
exit 124
EOF
chmod +x "$VESTA/bin/hold-job"
printf 'hold-job\nhold-job\n' > "$queue"
v-update-sys-queue backup &
worker=$!
for ((attempt=0; attempt<100; attempt++)); do
    if grep -q '^held$' "$VESTA/order"; then break; fi
    sleep 0.02
done
test "$(grep -c '^held$' "$VESTA/order")" -eq 1
test "$(wc -l < "$queue")" -eq 2
expect_status 0 timeout 2 v-update-sys-queue backup
expect_status 0 timeout 2 v-schedule-user-restore fixture "$archive" no no no no no 'fixture files'
test "$(wc -l < "$queue")" -eq 3
test "$(grep -c '^held$' "$VESTA/order")" -eq 1
touch "$VESTA/release"
wait "$worker"
test "$(grep -c '^held$' "$VESTA/order")" -eq 2
test ! -s "$queue"
printf 'The active job stayed queued until it returned. Both identical jobs ran once and the append was preserved.\n'
