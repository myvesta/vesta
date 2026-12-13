#!/usr/bin/env bash
set -euo pipefail

# Run on Debian as root. Use existing service users for real filesystem
# permissions and substitute local commands for panel and database operations.
[[ $(id -u) == 0 ]] || { echo 'Run the clone fixture as root.' >&2; exit 1; }
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
source_dir=${VESTA_TEST_SOURCE:-$repo}
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
export VESTA=$fixture
export PATH="$VESTA/bin:$PATH"
chmod 755 "$fixture"

from=source.example.test
to=clone.example.test
other=cross.example.test
from_root="$VESTA/home/www-data/web/$from/public_html"
to_root="$VESTA/home/www-data/web/$to/public_html"
other_root="$VESTA/home/daemon/web/$other/public_html"
mkdir -p "$VESTA"/{bin,conf,func,log,admin} "$from_root" "$to_root" "$other_root"

for command in v-clone-website v-change-database-password-for-wordpress; do
    sed -e '/^source \/etc\/profile$/d' \
        -e 's@/usr/local/vesta@$VESTA@g' -e 's@/home/@$VESTA/home/@g' \
        -e 's@/root/temp@$VESTA/admin/temp@g' \
        -e 's@/root/remember-db-user-pass.txt@$VESTA/admin/remember-db-user-pass.txt@g' \
        -e 's@/tmp/wp-config.php@$VESTA/admin/normalized-config.php@g' \
        "$source_dir/bin/$command" > "$VESTA/bin/$command"
done
chmod +x "$VESTA/bin/"v-*
sed 's@^source /usr/local/vesta/func/error.sh$@source "$VESTA/func/error.sh"@' \
    "$source_dir/func/main.sh" > "$VESTA/func/main.sh"
cp "$source_dir/func/"{db,domain,error,handle_parameters}.sh "$VESTA/func/"
touch "$VESTA/conf/vesta.conf"
for user in www-data daemon; do
    data="$VESTA/data/users/$user"
    mkdir -p "$data"
    printf "USER='%s' SUSPENDED='no'\n" "$user" > "$data/user.conf"
    printf "DB='%s_site'\nDB='%s_site_migrated'\n" "$user" "$user" > "$data/db.conf"
done
printf 'www-data_site_migrated:RotatedFixturePassword\ndaemon_site_migrated:RotatedFixturePassword\n' \
    > "$VESTA/admin/remember-db-user-pass.txt"

cat > "$VESTA/bin/fixture-command" <<'EOF'
#!/usr/bin/env bash
case "${0##*/}" in
    v-search-domain-owner)
        case "$1" in
            source.example.test|clone.example.test) echo www-data ;;
            cross.example.test) echo daemon ;;
        esac
        ;;
    v-get-database-credentials-of-domain)
        printf 'CMS_TYPE=wordpress CONFIG_FILE=wp-config.php DATABASE_NAME=www-data_site '
        printf 'DATABASE_USERNAME=www-data_site DATABASE_PASSWORD=FixturePassword '
        printf 'SITE_FOLDER=%q\n' "$VESTA/home/www-data/web/source.example.test/public_html"
        ;;
    v-list-web-domain) : ;;
    mysqldump) printf 'fixture database data\n' ;;
    mysql) cat > "$VESTA/log/imported" ;;
    v-change-database-password) printf '%s %s\n' "$1" "$2" >> "$VESTA/log/rotated" ;;
    v-run-wp-cli) printf '%s %s\n' "$1" "$2" >> "$VESTA/log/wp" ;;
    chattr) : ;;
    *) exit 1 ;;
esac
EOF
chmod +x "$VESTA/bin/fixture-command"
for command in v-search-domain-owner v-get-database-credentials-of-domain v-list-web-domain \
    mysqldump mysql v-change-database-password v-run-wp-cli chattr; do
    ln -s fixture-command "$VESTA/bin/$command"
done

cat > "$from_root/wp-config.php" <<'EOF'
<?php
define('DB_NAME', 'www-data_site');
define('DB_USER', 'www-data_site');
define('DB_PASSWORD', 'FixturePassword');
EOF
printf 'https://%s/\n' "$from" > "$from_root/index.php"
printf '%s/home/www-data/web/%s/public_html/firewall.php\n' "$VESTA" "$from" > "$from_root/.user.ini"
printf 'visible only to the source owner\n' > "$from_root/private"
chmod 600 "$from_root/private"
chown -R www-data:www-data "$VESTA/home/www-data"
chown -R daemon:daemon "$VESTA/home/daemon"

clone() {
    local expected=$1 destination=$2 status=0
    bash "$VESTA/bin/v-clone-website" "$from" "$destination" --NO_PROMPT=1 \
        > "$VESTA/log/clone" 2>&1 || status=$?
    if [[ "$status" != "$expected" ]]; then
        cat "$VESTA/log/clone" >&2
        printf 'Expected exit %s for %s, got %s.\n' "$expected" "$destination" "$status" >&2
        exit 1
    fi
}

check_clone() {
    local destination=$1 docroot=$2 owner=$3
    touch "$docroot/old"
    chown "$owner:$owner" "$docroot/old"
    clone 0 "$destination"
    test ! -e "$docroot/old"
    test "$(stat -c '%U:%G %a' "$docroot/private")" = "$owner:$owner 600"
    grep -Fxq "https://$destination/" "$docroot/index.php"
    grep -Fq "define('DB_NAME', '${owner}_site_migrated');" "$docroot/wp-config.php"
    grep -Fq "define('DB_PASSWORD', 'RotatedFixturePassword');" "$docroot/wp-config.php"
    grep -Fxq "$owner ${owner}_site_migrated" "$VESTA/log/rotated"
    grep -Fxq 'fixture database data' "$VESTA/log/imported"
    grep -Fxq "$destination search-replace" "$VESTA/log/wp"
    grep -Fq "/web/$destination/public_html/" "$docroot/.user.ini"
    grep -Fxq "https://$from/" "$from_root/index.php"
    printf 'OK: clone to %s returned 0 with copied files, correct ownership and updated configuration\n' "$destination"
}

check_clone "$to" "$to_root" www-data
check_clone "$other" "$other_root" daemon
[[ ${1:-} != --normal-only ]] || exit 0

# Check the patched entry point before any import, password rotation or WP work.
rm -- "$VESTA/log/"{imported,rotated,wp}
mkdir "$VESTA/linked-directory"
printf 'unrelated\n' > "$VESTA/linked-directory/keep"
mv -- "$to_root" "$to_root.original"
ln -s -- "$VESTA/linked-directory" "$to_root"
clone 10 "$to"
test -L "$to_root"
grep -Fxq 'unrelated' "$VESTA/linked-directory/keep"
test ! -e "$VESTA/log/imported"
test ! -e "$VESTA/log/rotated"
test ! -e "$VESTA/log/wp"
printf 'OK: linked destination rejected with exit 10 before the import\n'

rm -- "$to_root"
mv -- "${to_root%/*}" "${to_root%/*}.original"
mkdir -- "$VESTA/linked-directory/public_html"
ln -s -- "$VESTA/linked-directory" "${to_root%/*}"
clone 10 "$to"
grep -Fxq 'unrelated' "$VESTA/linked-directory/keep"
test ! -e "$VESTA/log/imported"
printf 'OK: linked parent rejected with exit 10 before the import\n'
