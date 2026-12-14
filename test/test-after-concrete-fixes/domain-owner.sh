#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
export VESTA=$fixture
export PATH="$VESTA/bin:$PATH"

data="$VESTA/data/users/fixture"
mkdir -p "$VESTA"/{bin,func} "$data"
sed 's@^source /usr/local/vesta/func/error.sh$@source "$VESTA/func/error.sh"@' \
    "$repo/func/main.sh" > "$VESTA/func/main.sh"
cp "$repo/func/error.sh" "$VESTA/func/"
sed -E 's@^([[:blank:]]*source[[:blank:]]+"?)/usr/local/vesta/@\1$VESTA/@' \
    "$repo/bin/v-check-domain-owner" > "$VESTA/bin/v-check-domain-owner"

cat > "$VESTA/bin/v-search-domain-owner" <<'EOF'
#!/usr/bin/env bash
case $1 in
    site.example.test|bücher.example.test) echo fixture ;;
    ambiguous.example.test) echo another ;;
    failed.example.test) echo fixture; exit 1 ;;
    *) exit 3 ;;
esac
EOF
cat > "$VESTA/bin/idn" <<'EOF'
#!/usr/bin/env bash
[[ ${@: -1} == bücher.example.test ]] || exit 1
echo xn--bcher-kva.example.test
EOF
chmod +x "$VESTA/bin/v-search-domain-owner" "$VESTA/bin/idn"

cat > "$data/web.conf" <<'EOF'
DOMAIN='site.example.test' IP='192.0.2.10' ALIAS='first.example.test,second.example.test,third.example.test' STATS_USER='reports.example.test'
DOMAIN='bücher.example.test' ALIAS=''
DOMAIN='ambiguous.example.test' ALIAS=''
DOMAIN='failed.example.test' ALIAS=''
EOF
printf "DOMAIN='dns.example.test'" > "$data/dns.conf"
printf "DOMAIN='mail.example.test'\n" > "$data/mail.conf"

expect_owner() {
    local expected=$1 actual status=0
    shift
    actual=$(bash "$VESTA/bin/v-check-domain-owner" "$@") || status=$?
    if [[ $actual != "$expected" || $status != 0 ]]; then
        printf 'Expected ownership %s and exit 0 for %s. Got %s and exit %s.\n' \
            "$expected" "$*" "$actual" "$status" >&2
        exit 1
    fi
}

expect_owner 1 fixture site.example.test web
expect_owner 1 fixture bücher.example.test web
expect_owner 1 fixture WWW.SITE.EXAMPLE.TEST.
expect_owner 1 fixture first.example.test
expect_owner 1 fixture second.example.test
expect_owner 1 fixture third.example.test
expect_owner 1 fixture dns.example.test
expect_owner 1 fixture mail.example.test

for name in reports.example.test missing.example.test example.test '*.example.test' 'site.example.test,first.example.test'; do
    expect_owner 0 fixture "$name"
    expect_owner 0 fixture "$name" web
done
for name in first.example.test www.site.example.test dns.example.test mail.example.test ambiguous.example.test failed.example.test; do
    expect_owner 0 fixture "$name" web
done
expect_owner 0 another site.example.test web
expect_owner 0 ../fixture site.example.test web

printf "DOMAIN='xn--bcher-kva.example.test'\n" > "$data/web.conf"
expect_owner 1 fixture bücher.example.test

printf 'OK: domain ownership scopes use the stored domain fields and web owner lookup\n'
