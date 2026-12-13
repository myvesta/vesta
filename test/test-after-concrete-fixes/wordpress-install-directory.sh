#!/usr/bin/env bash
set -eo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
source_dir=${VESTA_TEST_SOURCE:-$repo}
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
VESTA=$(realpath -- "$fixture")
export VESTA
export PATH="$VESTA/bin:$PATH"

domain=site.example.test
domain_dir="$VESTA/home/fixture/web/$domain"
docroot="$domain_dir/public_html"
other="$VESTA/unrelated"
data="$VESTA/data/users/fixture"
mkdir -p -- "$VESTA"/{bin,conf,func,log} "$data" "$docroot/existing" "$other/public_html"
printf "USER='fixture' SUSPENDED='no'\nDATABASES='unlimited'\n" > "$data/user.conf"
printf "WEB_SYSTEM='nginx'\n" > "$VESTA/conf/vesta.conf"
touch "$data/db.conf"

# Rebase installation paths onto the fixture and stub external service calls.
sed -e '/^source \/etc\/profile$/d' \
    -e 's@/usr/local/vesta@$VESTA@g' -e 's@/home/@$VESTA/home/@g' \
    "$source_dir/bin/v-install-wordpress" > "$VESTA/bin/v-install-wordpress"
sed 's@^source /usr/local/vesta/func/error.sh$@source "$VESTA/func/error.sh"@' \
    "$source_dir/func/main.sh" > "$VESTA/func/main.sh"
cp "$source_dir/func/"{db,domain,error,handle_parameters}.sh "$VESTA/func/"

cat > "$VESTA/bin/wordpress-stub" <<'EOF'
#!/usr/bin/env bash
case ${0##*/} in
    whoami) echo root ;;
    v-search-domain-owner) echo fixture ;;
    v-run-wp-cli)
        [[ "$PWD" == "$VESTA/home/fixture/web/$1/public_html" ]] || exit 1
        printf '%s\n' "wp-$3" >> "$VESTA/log/actions"
        case $3 in
            download) touch index.php ;;
            config) touch wp-config.php ;;
        esac
        ;;
    chown)
        [[ "$PWD" == "$VESTA/home/fixture/web/site.example.test/public_html" &&
            $# == 4 && $1 == -hRP && $2 == -- && $3 == fixture:fixture && $4 == . ]] || exit 1
        echo chown >> "$VESTA/log/actions"
        ;;
    *) printf '%s\n' "${0##*/}" >> "$VESTA/log/actions" ;;
esac
EOF
chmod +x "$VESTA/bin/wordpress-stub"
for cmd in whoami v-search-domain-owner v-run-wp-cli chown mysql v-add-database \
    v-add-letsencrypt-domain v-fix-website-permissions; do
    ln -s wordpress-stub "$VESTA/bin/$cmd"
done

install_wordpress() {
    local expected=$1 output status=0
    output=$(bash "$VESTA/bin/v-install-wordpress" "$domain" --SKIP_LE=1 2>&1) || status=$?
    if [[ $status != "$expected" ]]; then
        printf 'Expected installer exit %s, got %s. %s\n' "$expected" "$status" "$output" >&2
        exit 1
    fi
}

touch "$docroot/existing/page" "$docroot/old-index" "$docroot/.keep" "$other/public_html/keep"
ln -s -- "$other/public_html" "$docroot/linked-directory"
install_wordpress 0
test -f "$docroot/index.php"
test -f "$docroot/wp-config.php"
test ! -e "$docroot/existing"
test ! -e "$docroot/old-index"
test ! -L "$docroot/linked-directory"
test -f "$docroot/.keep"
test -f "$other/public_html/keep"
diff "$VESTA/log/actions" - <<'EOF'
v-add-database
wp-download
wp-config
wp-install
mysql
chown
v-fix-website-permissions
EOF
printf 'OK: ordinary installation clears visible entries and preserves dotfiles\n'

check_rejected() {
    install_wordpress 10
    test ! -e "$VESTA/log/actions"
    test -f "$other/public_html/keep"
}

rm -- "$VESTA/log/actions"
mv -- "$docroot" "$domain_dir/original"
ln -s -- "$other/public_html" "$docroot"
check_rejected
test -f "$domain_dir/original/index.php"
printf 'OK: linked document root rejected before setup\n'

rm -- "$docroot"
mv -- "$domain_dir" "$domain_dir.original"
ln -s -- "$other" "$domain_dir"
check_rejected
test -f "$domain_dir.original/original/index.php"
printf 'OK: linked parent directory rejected before setup\n'
