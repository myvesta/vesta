#!/bin/bash
# Exercise the actual CLI with all filesystem paths redirected to a fixture.
set -euo pipefail
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
export fixture
cd -P -- "$fixture"
fixture=$PWD
script=$fixture/migrate.sh
sed -e 's|^home_root=/home$|home_root=$fixture/home|' \
    -e 's|^backup_root=/root$|backup_root=$fixture/backups|' \
    -e 's|^version_file=/etc/debian_version$|version_file=$fixture/version|' \
    -e 's/^(( EUID == 0 )) || die .*/:/' \
    "$repo/upd/convert_mail_accounts_debian13.sh" > "$script"
for setting in home_root backup_root version_file; do
    grep -Fq "$setting="'$fixture/' "$script"
done
mkdir backups bin
export PATH="$fixture/bin:$PATH"
echo 13.8 > version
dir=$fixture/home/fixture/conf/mail/site.example.test
mkdir -p "$dir"
pass=$dir/passwd
acc=$dir/accounts
empty=$fixture/home/other/conf/mail/empty.example.test
mkdir -p "$empty"
touch "$empty/passwd" "$empty/accounts"

cat > old.pass <<'EOF'
first.last:{SHA512-CRYPT}$6$dummy$x/y:fixture:mail::/home/fixture:250
info:{MD5}dummy:fixture:mail::/home/fixture/mail/site.example.test/info:0:userdb_quota_storage_size=0M
EOF
printf 'admin:SUSPENDED:fixture:mail::/home/fixture:0' >> old.pass
cat > new.pass <<'EOF'
first.last:{SHA512-CRYPT}$6$dummy$x/y:fixture:mail::/home/fixture/mail/site.example.test/first.last:250:userdb_quota_storage_size=250M
info:{MD5}dummy:fixture:mail::/home/fixture/mail/site.example.test/info:0:userdb_quota_storage_size=0M
EOF
printf 'admin:SUSPENDED:fixture:mail::/home/fixture/mail/site.example.test/admin:0:userdb_quota_storage_size=0M' >> new.pass
printf 'admin:admin:fixture:mail:/home/fixture/mail/site.example.test/admin\r\n' > old.acc
cp old.acc new.acc
echo 'first.last:first.last:fixture:mail:/home/fixture' >> old.acc
echo 'first.last:first.last:fixture:mail:/home/fixture/mail/site.example.test/first.last' >> new.acc

reset_tables() {
    cp old.pass "$pass"
    cp old.acc "$acc"
}
run() {
    bash "$script" "$@" > output 2>&1
}
reject() {
    if run "$@"; then
        echo "Unexpected success: $*" >&2
        exit 1
    fi
    if grep -q 'dummy' output; then
        echo 'Password field leaked in diagnostics' >&2
        exit 1
    fi
}
trap 'echo "Test failed at line $LINENO" >&2' ERR

reset_tables
echo 12.10 > version
reject --apply
cmp old.pass "$pass"
reject --invalid
echo 13 > version
run
grep -q '2 files, 3 rows' output
run --dry-run
cmp old.pass "$pass"
cmp old.acc "$acc"
test -z "$(ls -A backups)"
echo 'OK: Debian guard, preview and empty domains'

chmod 640 "$pass"
chmod 660 "$acc"
if (( EUID == 0 )); then chown 1234:1235 "$pass"; fi
before=$(stat -c '%u:%g:%a' "$pass" "$acc")
run --apply
cmp new.pass "$pass"
cmp new.acc "$acc"
test "$before" = "$(stat -c '%u:%g:%a' "$pass" "$acc")"
backup=$(sed -n 's/^Backup: //p' output)
test "$(stat -c %a "$backup")" = 700
cmp old.pass "$backup/home/fixture/conf/mail/site.example.test/passwd"
cmp old.acc "$backup/home/fixture/conf/mail/site.example.test/accounts"
before=$(stat -c %i "$pass" "$acc")
run --apply
grep -q '0 files, 0 rows' output
test "$before" = "$(stat -c %i "$pass" "$acc")"
test "$(ls -A backups | wc -l)" = 1
cp old.acc "$acc"
inode=$(stat -c %i "$pass")
run --apply
test "$inode" = "$(stat -c %i "$pass")"
cmp new.acc "$acc"
echo 'OK: mixed formats, suspension, exact hashes, permissions, backups and repeat runs'

reset_tables
for bad in 's/:250/:unknown/' 's@/home/fixture@/home/other@' 's/0M$/1M/' '1p'; do
    sed "$bad" old.pass > "$pass"
    reject --apply
    cmp old.acc "$acc"
done
reset_tables
echo invalid > "$acc"
reject --apply
cmp old.pass "$pass"
rm "$acc"
reject --apply
ln "$pass" another
cp old.acc "$acc"
reject --apply
rm another
mv "$pass" outside
ln -s "$fixture/outside" "$pass"
reject --apply
cmp old.pass outside
rm "$pass"
mv outside "$pass"
mv "$dir" redirected
ln -s "$fixture/redirected" "$dir"
reject --apply
rm "$dir"
mv redirected "$dir"
echo 'OK: malformed, duplicated, missing and redirected tables refused'

# Simulate backup failure and a competing edit after the first replacement.
cat > bin/cp <<'EOF'
#!/bin/bash
if [[ ${!#} == "$fixture"/backups/myvesta-mail-deb13-*/home/*/accounts ]]; then
    exit 1
fi
exec /usr/bin/cp "$@"
EOF
chmod +x bin/cp
reject --apply
cmp old.pass "$pass"
cmp old.acc "$acc"
rm bin/cp
cat > bin/mv <<'EOF'
#!/bin/bash
/usr/bin/mv "$@" || exit 1
if [[ ${!#} == passwd && ! -e $fixture/edited ]]; then
    touch "$fixture/edited"
    echo 'concurrent edit' > accounts
fi
EOF
chmod +x bin/mv
reject --apply
grep -q 'File changed during conversion' output
cmp old.pass "$pass"
test "$(cat "$acc")" = 'concurrent edit'
test -z "$(find "$dir" -name '.myvesta-*')"
rm bin/mv
echo 'OK: backup failure and rollback without overwriting a concurrent edit'

idn_dir=$fixture/home/fixture/conf/mail/bücher.example.test
mkdir "$idn_dir"
sed 's/site.example.test/bücher.example.test/g' new.pass > "$idn_dir/passwd"
sed 's/site.example.test/xn--bcher-kva.example.test/g' new.pass > expected
echo 'admin:admin:fixture:mail:/home/fixture' > "$idn_dir/accounts"
reset_tables
run --apply
cmp expected "$idn_dir/passwd"
grep -Fxq 'admin:admin:fixture:mail:/home/fixture/mail/xn--bcher-kva.example.test/admin' "$idn_dir/accounts"
cmp new.pass "$pass"
cmp new.acc "$acc"
run --dry-run
grep -q '0 files, 0 rows' output
echo 'OK: ASCII storage paths for internationalized domains'
