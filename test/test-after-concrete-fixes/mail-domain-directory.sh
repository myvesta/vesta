#!/usr/bin/env bash
set -eo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
source_dir=${VESTA_TEST_SOURCE:-$repo}
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
VESTA=$(realpath -- "$fixture")
export VESTA
export PATH="$VESTA/bin:$PATH"

user=fixture
data="$VESTA/data/users/$user"
home="$VESTA/home/$user"
secondary_mount="$VESTA/secondary storage"
disk="$secondary_mount/$user/mail"
routes="$VESTA/etc/exim4/domains"
mkdir -p "$VESTA"/{bin,conf,func,log} "$home"/{conf/mail,mail} "$disk" "$data/mail" "$routes"

# Redirect includes, local home and Exim paths into the fixture.
fixture_include='s@^([[:blank:]]*source[[:blank:]]+"?)/usr/local/vesta/@\1$VESTA/@'
sed -e 's@^HOMEDIR=.*@HOMEDIR="$VESTA/home"@' \
    -e 's@^source /usr/local/vesta/func/error.sh$@source "$VESTA/func/error.sh"@' \
    "$source_dir/func/main.sh" > "$VESTA/func/main.sh"
cp "$source_dir/func/"{error,domain}.sh "$VESTA/func/"
sed -E -e "$fixture_include" -e 's@/etc/\$MAIL_SYSTEM/domains@$VESTA/etc/$MAIL_SYSTEM/domains@g' \
    "$source_dir/bin/v-add-mail-domain" > "$VESTA/bin/v-add-mail-domain"
sed -E -e "$fixture_include" -e 's@/usr/local/vesta/bin/v-get-debian-version@"$BIN/v-get-debian-version"@' \
    "$source_dir/bin/v-add-mail-account" > "$VESTA/bin/v-add-mail-account"
sed 's@/etc/\$MAIL_SYSTEM/domains@$VESTA/etc/$MAIL_SYSTEM/domains@g' \
    "$source_dir/func/rebuild.sh" > "$VESTA/func/rebuild.sh"
sed -E "$fixture_include" "$source_dir/bin/v-rebuild-mail-domains" > "$VESTA/bin/v-rebuild-mail-domains"

cat > "$VESTA/bin/chown" <<'EOF'
#!/usr/bin/env bash
if [[ $* == '-h -- fixture:mail .' ]]; then
    printf '%s\n' "$PWD" >> "$VESTA/log/storage-ownership"
fi
EOF
cat > "$VESTA/bin/sudo" <<'EOF'
#!/usr/bin/env bash
[[ $1 == -u && $2 == fixture && $3 == -- ]] || exit 1
shift 3
exec "$@"
EOF
printf '#!/usr/bin/env bash\necho 13\n' > "$VESTA/bin/v-get-debian-version"
printf '#!/usr/bin/env bash\necho fixture-hash\n' > "$VESTA/bin/v-generate-password-hash"
chmod +x "$VESTA/bin/"{chown,sudo,v-get-debian-version,v-generate-password-hash}
printf "MAIL_SYSTEM='exim4'\nDNS_SYSTEM=''\nWEB_SYSTEM=''\nADDITIONAL_HOME_MOUNT_POINT='%s/'\n" \
    "$secondary_mount" > "$VESTA/conf/vesta.conf"
printf "USER='fixture' SUSPENDED='no'\nMAIL_DOMAINS='unlimited'\nMAIL_ACCOUNTS='unlimited'\nU_MAIL_DOMAINS='0'\nU_MAIL_ACCOUNTS='0'\n" > "$data/user.conf"
touch "$data/mail.conf"
source "$VESTA/func/main.sh"
source "$VESTA/conf/vesta.conf"
source "$VESTA/func/domain.sh"

add_domain() {
    local domain=$1 expected=$2 output status=0
    output=$(bash "$VESTA/bin/v-add-mail-domain" "$user" "$domain" no no no 2>&1) || status=$?
    if [[ $status != "$expected" ]]; then
        printf 'Expected exit %s for %s, got %s. %s\n' "$expected" "$domain" "$status" "$output" >&2
        exit 1
    fi
}

check_created() {
    local domain=$1 mail_root=$2
    add_domain "$domain" 0
    test "$(stat -c %a "$mail_root/$domain")" = 770
    test "$(tail -n 1 "$VESTA/log/storage-ownership")" = "$mail_root/$domain"
    test "$(readlink -- "$routes/$domain")" = "$home/conf/mail/$domain"
    grep -Fq "DOMAIN='$domain'" "$data/mail.conf"
    printf 'OK: %s created with mode 770, mail ownership and an Exim route\n' "$domain"
}

check_created primary.example.test "$home/mail"
ln -s -- "$home" "$HOMEDIR/redirected-home"
if (user=redirected-home; enter_mail_storage_root); then
    printf 'Expected the mail storage helper to reject a redirected home\n' >&2
    exit 1
fi
printf 'OK: redirected home rejected before entering mail storage\n'

mv -- "$home/mail" "$home/primary-mail"
ln -s -- "$disk" "$home/mail"
check_created secondary.example.test "$disk"
rm -- "$home/mail"
ln -s -- "$disk/" "$home/mail"
check_created slash.example.test "$disk"
rm -- "$home/mail"
mv -- "$home/primary-mail" "$home/mail"

domain=linked.example.test
mkdir -- "$disk/$domain"
ln -s -- "$disk/$domain" "$home/mail/$domain"
check_created "$domain" "$disk"
test -L "$home/mail/$domain"

add_account() {
    local account=$1 expected=$2 output status=0
    output=$(bash "$VESTA/bin/v-add-mail-account" "$user" "$domain" "$account" 'FixturePassword123' 2>&1) || status=$?
    if [[ $status != "$expected" ]]; then
        printf 'Expected exit %s for %s, got %s. %s\n' "$expected" "$account" "$status" "$output" >&2
        exit 1
    fi
}

add_account info 0
test -d "$disk/$domain/info"
mkdir -p -- "$disk/primary.example.test/linked"
ln -s -- "$disk/primary.example.test/linked" "$home/mail/primary.example.test/linked"
domain=primary.example.test
add_account linked 0
test "$(stat -c %a "$disk/$domain/linked")" = 700
test "$(tail -n 1 "$VESTA/log/storage-ownership")" = "$disk/$domain/linked"
test -L "$home/mail/$domain/linked"
grep -Fq "ACCOUNT='linked'" "$data/mail/$domain.conf"
add_account local 0
test "$(stat -c %a "$home/mail/$domain/local")" = 700

mkdir -p -- "$secondary_mount/another/mail/$domain/otheruser" \
    "$disk/$domain/otheraccount" "$disk/$domain/indirect" "$disk/other.example.test/otherdomain"
ln -s -- "$secondary_mount/another/mail/$domain/otheruser" "$home/mail/$domain/otheruser"
ln -s -- "$disk/$domain/otheraccount" "$home/mail/$domain/wrongname"
ln -s -- "$disk/other.example.test/otherdomain" "$home/mail/$domain/otherdomain"
ln -s -- "$disk/$domain/indirect" "$VESTA/mailbox-alias"
ln -s -- "$VESTA/mailbox-alias" "$home/mail/$domain/indirect"
for account in otheruser otherdomain wrongname indirect; do
    add_account "$account" 10
    ! grep -Fq "ACCOUNT='$account'" "$data/mail/$domain.conf" || exit 1
done
printf 'OK: approved mailbox link accepted, other user and account targets rejected\n'

rebuild() {
    local expected=$1 output status=0
    output=$(bash "$VESTA/bin/v-rebuild-mail-domains" "$user" 2>&1) || status=$?
    if [[ $status != "$expected" ]]; then
        printf 'Expected rebuild exit %s, got %s. %s\n' "$expected" "$status" "$output" >&2
        exit 1
    fi
}

mv -- "$disk/secondary.example.test" "$home/mail/secondary.example.test"
mv -- "$disk/slash.example.test" "$home/mail/slash.example.test"
rebuild 0
rm -- "$home/mail/linked.example.test"
ln -s -- "$disk/other.example.test" "$home/mail/linked.example.test"
rebuild 10
rm -- "$home/mail/linked.example.test"
ln -s -- "$disk/linked.example.test" "$home/mail/linked.example.test"
printf 'OK: rebuild accepts the direct domain target and rejects a different domain\n'

printf 'fixture message\n' > "$disk/$domain/linked/message"
ln -s -- message "$disk/$domain/linked/nested"
(
    enter_mail_domain_directory "$domain"
    archive_linked_mail_account "$domain" linked | gzip > "$VESTA/accounts.tar.gz"
)
tar -tzf "$VESTA/accounts.tar.gz" | sort | diff - <(printf 'linked/\nlinked/message\nlinked/nested\n')
test "$(tar -xOzf "$VESTA/accounts.tar.gz" linked/message)" = 'fixture message'
rm -- "$disk/$domain/linked/message"
restore_mail_accounts "$domain" "$VESTA/accounts.tar.gz"
test -L "$home/mail/$domain/linked"
test -L "$disk/$domain/linked/nested"
test "$(cat "$disk/$domain/linked/message")" = 'fixture message'
tar -C "$disk/$domain" -czf "$VESTA/legacy.tar.gz" ./linked
rm -- "$disk/$domain/linked/message"
restore_mail_accounts "$domain" "$VESTA/legacy.tar.gz"
test "$(cat "$disk/$domain/linked/message")" = 'fixture message'
printf 'OK: linked mailbox data archived and restored through the verified directory\n'

snapshot=$(sha256sum "$data/mail.conf" "$data/user.conf" "$VESTA/log/storage-ownership")
check_rejected() {
    local domain=$1
    add_domain "$domain" 10
    test ! -e "$data/mail/$domain.conf"
    test ! -e "$home/conf/mail/$domain"
    test ! -L "$routes/$domain"
    test "$(sha256sum "$data/mail.conf" "$data/user.conf" "$VESTA/log/storage-ownership")" = "$snapshot"
    printf 'OK: %s rejected before publishing the domain\n' "$domain"
}

mkdir -- "$home/mail/occupied.example.test"
check_rejected occupied.example.test
ln -s -- missing "$home/mail/dangling.example.test"
check_rejected dangling.example.test
ln -s -- "$disk/linked.example.test" "$home/mail/wrongdomain.example.test"
check_rejected wrongdomain.example.test
mkdir -- "$disk/chained.example.test"
ln -s -- "$disk/chained.example.test" "$VESTA/domain-alias"
ln -s -- "$VESTA/domain-alias" "$home/mail/chained.example.test"
check_rejected chained.example.test
mv -- "$home/mail" "$home/primary-mail"
ln -s -- "$home/primary-mail" "$home/mail"
check_rejected redirected.example.test
test ! -e "$home/primary-mail/redirected.example.test"
rm -- "$home/mail"
ln -s -- "$disk" "$VESTA/mail-alias"
ln -s -- "$VESTA/mail-alias" "$home/mail"
check_rejected indirect-root.example.test
