#!/usr/bin/env bash
set -eo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
source_dir=${VESTA_TEST_SOURCE:-$repo}
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
export VESTA="$fixture/vesta"
export PATH="$VESTA/bin:$PATH"

user=fixture
domain=site.example.test
data="$VESTA/data/users/$user"
templates="$VESTA/data/templates/web/nginx"
configs="$VESTA/home/$user/conf/web"
includes="$VESTA/etc/nginx/conf.d/vesta.conf"
mkdir -p "$VESTA"/{bin,conf,func,log,data/ips} "$data" "$templates" "$configs" "$(dirname "$includes")"

sed -e 's@^HOMEDIR=.*@HOMEDIR="$VESTA/home"@' \
    -e 's@^source /usr/local/vesta/func/error.sh$@source "$VESTA/func/error.sh"@' \
    "$source_dir/func/main.sh" > "$VESTA/func/main.sh"
sed 's@/etc/\$1/conf.d/vesta.conf@"$VESTA/etc/$1/conf.d/vesta.conf"@g' \
    "$source_dir/func/domain.sh" > "$VESTA/func/domain.sh"
cp "$source_dir/func/"{error,ip}.sh "$VESTA/func/"
for command in v-add-web-domain-proxy v-change-web-domain-proxy-tpl; do
    sed -E 's@^([[:blank:]]*source[[:blank:]]+"?)/usr/local/vesta/@\1$VESTA/@' \
        "$source_dir/bin/$command" > "$VESTA/bin/$command"
done
cat > "$VESTA/bin/v-restart-proxy" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$VESTA/log/restart.log"
EOF
printf '#!/usr/bin/env bash\nexit 0\n' > "$VESTA/bin/chown"
chmod +x "$VESTA/bin/"{chown,v-restart-proxy}

printf "CRON_SYSTEM='cron'\nPROXY_SYSTEM='nginx'\n" > "$VESTA/conf/vesta.conf"
printf "USER='%s' SUSPENDED='no'\n" "$user" > "$data/user.conf"
printf "DOMAIN='%s' IP='192.0.2.10' ALIAS='' SSL='yes' SUSPENDED='no' PROXY='' PROXY_EXT=''\n" \
    "$domain" > "$data/web.conf"
touch "$VESTA/data/ips/192.0.2.10" "$includes"
for template in hosting caching; do
    printf '%s HTTP %%proxy_extentions%%\n' "$template" > "$templates/$template.tpl"
    printf '%s HTTPS %%proxy_extentions%%\n' "$template" > "$templates/$template.stpl"
done

http="$configs/$domain.nginx.conf"
https="$configs/$domain.nginx.ssl.conf"
assert_configs() {
    local template=$1 extensions=$2
    cmp "$http" - <<< "$template HTTP ${extensions//,/|}"
    cmp "$https" - <<< "$template HTTPS ${extensions//,/|}"
    cmp "$includes" - < <(printf 'include %s;\n' "$http" "$https")
}

assert_proxy() {
    local template=$1 extensions=$2
    grep -Fq -- "PROXY='$template' PROXY_EXT='$extensions'" "$data/web.conf"
    assert_configs "$template" "$extensions"
    printf 'OK: %s, PROXY_EXT=%s, HTTP and HTTPS configs match\n' "$template" "${extensions:-<empty>}"
}

bash "$VESTA/bin/v-add-web-domain-proxy" "$user" "$domain" hosting jpg,png no
assert_proxy hosting jpg,png
bash "$VESTA/bin/v-change-web-domain-proxy-tpl" "$user" "$domain" caching svg,woff2,tar.gz no
assert_proxy caching svg,woff2,tar.gz
bash "$VESTA/bin/v-change-web-domain-proxy-tpl" "$user" "$domain" caching '' no
assert_proxy caching ''
bash "$VESTA/bin/v-change-web-domain-proxy-tpl" "$user" "$domain" hosting
assert_proxy hosting jpg,jpeg,gif,png,ico,svg,css,zip,tgz,gz,rar,bz2,doc,xls,exe,pdf,ppt,txt,odt,ods,odp,odf,tar,wav,bmp,rtf,js,mp3,avi,mpeg,flv,woff,woff2
cmp "$VESTA/log/restart.log" - < <(printf 'no\nno\nno\n\n')

if [[ ${1-} == --valid-only ]]; then
    exit 0
fi

snapshot=$(sha256sum "$data/web.conf" "$http" "$https" "$includes" "$VESTA/log/restart.log")
for invalid in 'jpg/png' 'jpg&png' $'jpg\npng' $'jpg\rpng'; do
    status=0
    output=$(bash "$VESTA/bin/v-change-web-domain-proxy-tpl" "$user" "$domain" caching "$invalid" no 2>&1) || status=$?
    if [[ $status != 2 || $output != 'Error: invalid extentions format'* ]]; then
        printf 'Expected invalid extension error and exit 2, got exit %s and %s\n' "$status" "$output" >&2
        exit 1
    fi
done
[[ $(sha256sum "$data/web.conf" "$http" "$https" "$includes" "$VESTA/log/restart.log") == "$snapshot" ]]
printf 'OK: invalid extensions return exit 2 before changing configs or restarting the proxy\n'

(
    source "$VESTA/func/main.sh"
    source "$VESTA/func/domain.sh"
    source "$VESTA/conf/vesta.conf"
    PROXY_EXT=$'jpg/png,svg&web\\font\nwoff2'
    add_web_config nginx hosting.tpl
    add_web_config nginx hosting.stpl
)
assert_configs hosting $'jpg/png,svg&web\\font\nwoff2'
printf 'OK: proxy extension replacement treats special characters literally\n'
