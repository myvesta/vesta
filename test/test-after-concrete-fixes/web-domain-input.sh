#!/usr/bin/env bash
set -eo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
source_dir=${VESTA_TEST_SOURCE:-$repo}
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
cd -- "$fixture"
export VESTA="$fixture/vesta"
export PATH="$VESTA/bin:$PATH"

user=fixture
domain=site.example.test
ip=192.0.2.10
data="$VESTA/data/users/$user"
ip_record="$VESTA/data/ips/$ip"
home="$VESTA/home/$user"
templates="$VESTA/data/templates/web"
logs="$VESTA/var/log/apache2/domains"
apache="$VESTA/etc/apache2/conf.d/vesta.conf"
nginx="$VESTA/etc/nginx/conf.d/vesta.conf"
mkdir -p "$VESTA"/{bin,conf,func,log} "$data" "$(dirname "$ip_record")" \
    "$home"/{conf/web,web} "$templates"/{apache2,nginx,skel/public_html,skel/public_shtml} \
    "$logs" "$(dirname "$apache")" "$(dirname "$nginx")"

# Redirect filesystem paths and stub the operations that need real accounts or services.
sed -e 's@^HOMEDIR=.*@HOMEDIR="$VESTA/home"@' \
    -e 's@^source /usr/local/vesta/func/error.sh$@source "$VESTA/func/error.sh"@' \
    "$source_dir/func/main.sh" > "$VESTA/func/main.sh"
sed 's@/etc/\$1/conf.d/vesta.conf@"$VESTA/etc/$1/conf.d/vesta.conf"@g' \
    "$source_dir/func/domain.sh" > "$VESTA/func/domain.sh"
cp "$source_dir/func/"{ip,error}.sh "$VESTA/func/"
sed 's@/var/log/@$VESTA/var/log/@g' "$source_dir/bin/v-add-web-domain" > "$VESTA/bin/v-add-web-domain"
for command in v-list-web-domain v-list-web-domains; do
    sed 's@^source /usr/local/vesta/func/main.sh$@source "$VESTA/func/main.sh"@' \
        "$source_dir/bin/$command" > "$VESTA/bin/$command"
done
printf '#!/usr/bin/env bash\n[[ $1 == -u && $2 == fixture ]] || exit 1\nshift 2\nexec "$@"\n' > "$VESTA/bin/sudo"
for command in chown v-install-unsigned-ssl v-restart-web v-restart-proxy; do
    printf '#!/usr/bin/env bash\nexit 0\n' > "$VESTA/bin/$command"
done
chmod +x "$VESTA/bin/"{sudo,chown,v-install-unsigned-ssl,v-restart-web,v-restart-proxy}

printf "WEB_SYSTEM='apache2'\nPROXY_SYSTEM='nginx'\nCRON_SYSTEM='cron'\n" > "$VESTA/conf/vesta.conf"
printf "USER='%s'\nSUSPENDED='no'\nWEB_DOMAINS='unlimited'\nWEB_TEMPLATE='default'\nPROXY_TEMPLATE='default'\nU_WEB_DOMAINS='0'\n" \
    "$user" > "$data/user.conf"
printf "OWNER='admin'\nSTATUS='shared'\nU_WEB_DOMAINS='0'\nU_SYS_USERS=''\n" > "$ip_record"
touch "$data/web.conf" "$apache" "$nginx"
printf '%%domain%%\n' | tee "$templates/skel/public_html/index.html" > "$templates/skel/public_shtml/index.html"
printf 'ServerName %%domain_idn%%\n' > "$templates/apache2/default.tpl"
printf 'server_name %%domain_idn%%;\n' > "$templates/nginx/default.tpl"

bash "$VESTA/bin/v-add-web-domain" "$user" WWW.Site.Example.Test. "$ip" no none '' > "$fixture/add.out" 2>&1
if [[ -s "$fixture/add.out" ]]; then
    cat "$fixture/add.out" >&2
    exit 1
fi
[[ $(wc -l < "$data/web.conf") -eq 1 ]]
grep -Fq "DOMAIN='$domain' IP='$ip' IP6='' ALIAS=''" "$data/web.conf"
grep -Fxq "U_WEB_DOMAINS='1'" "$data/user.conf"
grep -Fxq "U_WEB_DOMAINS='1'" "$ip_record"
cmp "$home/web/$domain/public_html/index.html" - <<< "$domain"
cmp "$apache" - <<< "Include $home/conf/web/$domain.apache2.conf"
cmp "$nginx" - <<< "include $home/conf/web/$domain.nginx.conf;"
cmp "$home/conf/web/$domain.apache2.conf" - <<< "ServerName $domain"
cmp "$home/conf/web/$domain.nginx.conf" - <<< "server_name $domain;"
for command in v-list-web-domain v-list-web-domains; do
    args=("$user")
    [[ $command != v-list-web-domain ]] || args+=("$domain")
    output=$(bash "$VESTA/bin/$command" "${args[@]}" json)
    [[ $output == *"\"$domain\": {"* && $output == *"\"IP\": \"$ip\""* ]]
done
printf 'OK: valid add and JSON listings exit 0, domain normalization and web configs verified\n'

if [[ ${1-} == --valid-only ]]; then
    exit 0
fi

assert_invalid_domain() {
    local status=0 output
    output=$(bash "$VESTA/bin/$1" "$user" "${@:2}" 2>&1) || status=$?
    if [[ $status != 2 || $output != 'Error: invalid domain format' ]]; then
        printf 'Expected %s to reject the domain with exit 2, got exit %s and %q\n' "$1" "$status" "$output" >&2
        exit 1
    fi
}

state=("$data/web.conf" "$data/user.conf" "$ip_record" "$apache" "$nginx")
checksums=$(sha256sum "${state[@]}")
paths=$(find "$home" "$logs" | sort)
for invalid in $'bad\nname.example.test' $'bad\rname.example.test' $'bad\tname.example.test' \
    $'bad\vname.example.test' $'bad\177name.example.test' $'WWW.Bad.Example.Test.\n'; do
    assert_invalid_domain v-add-web-domain "$invalid" "$ip" no none ''
    assert_invalid_domain v-list-web-domain "$invalid" json
done
[[ $(sha256sum "${state[@]}") == "$checksums" && $(find "$home" "$logs" | sort) == "$paths" ]]
printf 'OK: control characters return exit 2, with domain records, counters, configs and paths intact\n'
