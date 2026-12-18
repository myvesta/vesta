#!/usr/bin/env bash
set -eo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
VESTA=$(realpath "$fixture")
export VESTA
export PATH="$VESTA/bin:$PATH"
user=fixture
domain=site.example.test
domain_idn=$domain
account=first.last
home="$VESTA/home/$user"
data="$VESTA/data/users/$user"
conf="$home/conf/mail/$domain"
mkdir -p "$VESTA"/{bin,conf,func,log,etc/exim4/domains} "$home/mail/$domain" "$conf" "$data/mail"

# Redirect includes, home and Exim routes. Do not change ownership or create links.
sed -e 's@^HOMEDIR=.*@HOMEDIR="$VESTA/home"@' \
    -e 's@^source /usr/local/vesta/@source $VESTA/@' \
    "$repo/func/main.sh" > "$VESTA/func/main.sh"
cp "$repo/func/"{error,domain}.sh "$VESTA/func/"
sed -e 's@/etc/\$MAIL_SYSTEM/domains@$VESTA/etc/$MAIL_SYSTEM/domains@g' \
    -e 's@/etc/exim/domains@$VESTA/etc/exim/domains@g' \
    "$repo/func/rebuild.sh" > "$VESTA/func/rebuild.sh"
for cmd in add-mail-account change-mail-account-{password,quota} \
    suspend-mail-account unsuspend-mail-account rebuild-mail-domains; do
    sed 's@^source /usr/local/vesta/@source $VESTA/@' "$repo/bin/v-$cmd" > "$VESTA/bin/v-$cmd"
done
cat > "$VESTA/conf/vesta.conf" <<'EOF'
MAIL_SYSTEM='exim4'
chown() { :; }
ln() { touch "${@: -1}"; }
generate_password() { echo fixture; }
log_history() { :; }
idn() { echo xn--bcher-kva.example.test; }
EOF
printf '#!/bin/bash\necho "$RELEASE"\n' > "$VESTA/bin/v-get-debian-version"
printf '#!/bin/bash\necho "$TEST_HASH"\n' > "$VESTA/bin/v-generate-password-hash"
chmod +x "$VESTA/bin/"*
printf "USER='fixture' SUSPENDED='no'\nMAIL_ACCOUNTS='unlimited'\nU_MAIL_ACCOUNTS='0'\n" > "$data/user.conf"
printf "DOMAIN='%s' SUSPENDED='no' ACCOUNTS='0' U_DISK='0'\n" "$domain" > "$data/mail.conf"
touch "$data/mail/$domain.conf" "$conf/passwd" "$conf/accounts"

run_account() {
    local command=$1
    shift
    bash "$VESTA/bin/$command" "$user" "$domain" "$account" "$@"
}

check_rows() {
    local hash=$1 quota=$2 path="$home" extra=''
    if [[ $RELEASE == 13 ]]; then
        path+="/mail/$domain_idn/$account"
        extra=":userdb_quota_storage_size=${quota}M"
    fi
    diff -u <(printf '%s\n' "$account:$hash:$user:mail::$path:$quota$extra") "$conf/passwd"
    diff -u <(printf '%s\n' "$account:$account:$user:mail:$path") "$conf/accounts"
}

# Exercise just the shadow import on the records created by v-add-mail-account.
source <(sed -n '/^restore_cpanel_mail_hash() {$/,/^}$/p' "$repo/bin/v-import-cpanel-backup")
HOMEDIR="$VESTA/home"
printf '%s\n' 'firstXlast:other:' 'first.last:$6$fixture$a/b:' > "$VESTA/shadow"
imported='{SHA512-CRYPT}$6$fixture$a/b'

for RELEASE in 12 13; do
    export RELEASE TEST_HASH=initial
    : > "$data/mail/$domain.conf"
    : > "$conf/passwd"
    : > "$conf/accounts"
    run_account v-add-mail-account FixturePassword123
    check_rows '{MD5}initial' 0
    restore_cpanel_mail_hash "$user" "$domain" "$account" "$VESTA/shadow"
    check_rows "$imported" 0
    grep -Fq "MD5='$imported'" "$data/mail/$domain.conf"

    run_account v-change-mail-account-quota 250
    check_rows "$imported" 250
    TEST_HASH=changed
    run_account v-change-mail-account-password NewPassword123
    check_rows '{MD5}changed' 250
    run_account v-suspend-mail-account
    check_rows SUSPENDED 250
    run_account v-unsuspend-mail-account
    check_rows '{MD5}changed' 250
    bash "$VESTA/bin/v-rebuild-mail-domains" "$user"
    check_rows '{MD5}changed' 250

    if [[ $RELEASE == 13 ]]; then
        printf '%s\n' "$account:$account:$user:mail:$home" > "$conf/accounts"
    fi
    run_account v-change-mail-account-quota unlimited
    check_rows '{MD5}changed' 0
    run_account v-suspend-mail-account
    check_rows SUSPENDED 0
    if [[ $RELEASE == 13 ]]; then
        bash "$VESTA/bin/v-rebuild-mail-domains" "$user"
        test ! -s "$conf/accounts"
    fi
    run_account v-unsuspend-mail-account
    check_rows '{MD5}changed' 0
    bash "$VESTA/bin/v-rebuild-mail-domains" "$user"
    check_rows '{MD5}changed' 0
    if [[ $RELEASE == 12 ]]; then
        # Restore uses this same rebuild path with the destination release.
        (
            export RELEASE=13
            bash "$VESTA/bin/v-rebuild-mail-domains" "$user"
            check_rows '{MD5}changed' 0
        )
    fi
    rmdir "$home/mail/$domain/$account"
    echo "OK: Debian $RELEASE creation, cPanel hash, quota, password, suspension and rebuild"
done

# Failed version detection must leave the published files intact.
if RELEASE=unknown bash "$VESTA/bin/v-rebuild-mail-domains" "$user" >/dev/null; then
    echo 'Rebuild accepted an unknown release' >&2
    exit 1
fi
check_rows '{MD5}changed' 0

# The config directory keeps its Unicode name, but storage uses ASCII.
domain=bücher.example.test
domain_idn=xn--bcher-kva.example.test
conf="$home/conf/mail/$domain"
mkdir -p "$conf" "$home/mail/$domain_idn"
printf "DOMAIN='%s' SUSPENDED='no' ACCOUNTS='0' U_DISK='0'\n" "$domain" >> "$data/mail.conf"
touch "$data/mail/$domain.conf"
run_account v-add-mail-account FixturePassword123 50
check_rows '{MD5}changed' 50
run_account v-change-mail-account-quota 100
check_rows '{MD5}changed' 100
TEST_HASH=international
run_account v-change-mail-account-password AnotherPassword123
check_rows '{MD5}international' 100
bash "$VESTA/bin/v-rebuild-mail-domains" "$user"
check_rows '{MD5}international' 100
echo 'OK: version check and ASCII storage path for internationalized domains'
