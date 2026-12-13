#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
export VESTA=$fixture
export PATH="$VESTA/bin:$PATH"

user=fixture
domain=example.test
data="$VESTA/data/users/$user"
records="$data/dns/$domain.conf"
mkdir -p "$VESTA"/{bin,conf,func,log} "$data/dns"

# Use the production scripts and libraries with their fixed includes redirected
# to the temporary installation. No DNS service is needed for these checks.
sed 's@^source /usr/local/vesta/func/error.sh$@source "$VESTA/func/error.sh"@' \
    "$repo/func/main.sh" > "$VESTA/func/main.sh"
cp "$repo/func/"{domain,error}.sh "$VESTA/func/"
for script in v-list-dns-records v-suspend-dns-record v-unsuspend-dns-record v-change-dns-record; do
    sed 's@^source /usr/local/vesta/func/main.sh$@source "$VESTA/func/main.sh"@' \
        "$repo/bin/$script" > "$VESTA/bin/$script"
done
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${@: -1}"\n' > "$VESTA/bin/idn"
printf '#!/usr/bin/env bash\nexit 0\n' > "$VESTA/bin/v-restart-dns"
chmod +x "$VESTA/bin/"{idn,v-restart-dns}

printf "DNS_SYSTEM='test'\n" > "$VESTA/conf/vesta.conf"
printf "USER='%s' SUSPENDED='no'\n" "$user" > "$data/user.conf"
printf "DOMAIN='%s' SUSPENDED='no'\n" "$domain" > "$data/dns.conf"

legacy_value=$(cat <<'EOF'
owner's ' SUSPENDED='yes' note with "quotes" and a backslash\
EOF
)
legacy_row="ID='1' RECORD='txt' TYPE='TXT' PRIORITY='' VALUE='$legacy_value' TTL='300' SUSPENDED='no' TIME='01:02:03' DATE='2020-01-02'"
modern_row="ID='2' RECORD='new' TYPE='TXT' PRIORITY='' VALUE='it%quote%s new' SUSPENDED='no' TIME='02:03:04' DATE='2020-01-02'"
printf '%s\n%s' "$legacy_row" "$modern_row" > "$records"

check_listing() {
    local value=$1 suspended=$2 listing expected
    listing=$(bash "$VESTA/bin/v-list-dns-records" "$user" "$domain" plain)
    printf -v expected '1\ttxt\tTXT\t\t%s\t%s\t' "$value" "$suspended"
    [[ $listing == "$expected"* && $listing == *"it's new"* ]]
}

check_listing "$legacy_value" no
json=$(bash "$VESTA/bin/v-list-dns-records" "$user" "$domain" json)
json_value=${legacy_value//\\/\\\\}
json_value=${json_value//\"/\\\"}
[[ $json == *"\"VALUE\": \"$json_value\""* && $json == *"\"VALUE\": \"it's new\""* ]]

bash "$VESTA/bin/v-suspend-dns-record" "$user" "$domain" 1
check_listing "$legacy_value" yes
grep -qF "TTL='300' SUSPENDED='yes'" "$records"

bash "$VESTA/bin/v-unsuspend-dns-record" "$user" "$domain" 1
check_listing "$legacy_value" no

bash "$VESTA/bin/v-change-dns-record" "$user" "$domain" 1 "updated owner's TXT" '' no
check_listing "updated owner's TXT" no
grep -qF "VALUE='updated owner%quote%s TXT' TTL='300'" "$records"

printf 'OK: legacy DNS records can be listed, suspended, unsuspended and changed\n'
