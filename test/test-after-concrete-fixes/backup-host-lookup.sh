#!/usr/bin/env bash
set -eo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
source_dir=${VESTA_TEST_SOURCE:-$repo}
fixture=$(mktemp -d /tmp/vesta-backup-host.XXXXXXXX)
trap 'rm -rf -- "$fixture"' EXIT
export VESTA="$fixture/vesta"
export PATH="$fixture/clients:$PATH"
export ftp_log="$fixture/ftp.log"

mkdir -p "$VESTA"/{bin,conf,func,log} "$fixture/clients"

sed 's@^source /usr/local/vesta/func/error.sh$@source "$VESTA/func/error.sh"@' \
    "$source_dir/func/main.sh" > "$VESTA/func/main.sh"
cp "$source_dir/func/error.sh" "$VESTA/func/"
sed -E 's@^([[:blank:]]*source[[:blank:]]+"?)/usr/local/vesta/@\1$VESTA/@' \
    "$source_dir/bin/v-add-backup-host" > "$VESTA/bin/v-add-backup-host"

# The FTP server accepts every command without output.
cat > "$fixture/clients/ftp" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$ftp_log"
cat > /dev/null
EOF

# The DNS lookup tool finds no record, as for an address without a reverse record.
cat > "$fixture/clients/host" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$fixture/clients/"{ftp,host}

reset_fixture() {
    : > "$VESTA/conf/vesta.conf"
    : > "$ftp_log"
    rm -f -- "$VESTA/conf/ftp.backup.conf"
}

add_host() {
    bash "$VESTA/bin/v-add-backup-host" ftp "$1" backupuser 'Fixture+42!' /backup 2121
}

for host in 192.0.2.10 localhost; do
    reset_fixture
    add_host "$host"
    grep -Fxq "HOST='$host'" "$VESTA/conf/ftp.backup.conf"
    grep -Fxq "PORT='2121'" "$VESTA/conf/ftp.backup.conf"
    grep -Fxq "BACKUP_SYSTEM='ftp'" "$VESTA/conf/vesta.conf"
    grep -Fxq -- "-p -n $host 2121" "$ftp_log"
    printf 'OK %s: the backup host is added without a DNS record\n' "$host"
done

reset_fixture
status=0
output=$(add_host backup.invalid 2>&1) || status=$?
if [[ $status != 15 || $output != "Error: can't resolve backup host backup.invalid" ]]; then
    printf 'Expected an unknown name to exit 15, got exit %s and %q\n' "$status" "$output" >&2
    exit 1
fi
[[ ! -e $VESTA/conf/ftp.backup.conf && ! -s $VESTA/conf/vesta.conf && ! -s $ftp_log ]]
printf 'OK backup.invalid: an unknown name exits 15 before the FTP client runs, with records intact\n'
