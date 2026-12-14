#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
export fixture PATH="$fixture/bin:$PATH"

mkdir -p "$fixture"/{bin,func,php/8.2/{fpm,cli},php/8.3/fpm/extra}
sed -e 's@/usr/local/vesta/@"$fixture"/@' -e 's@/etc/php/disable_putenv.conf@$fixture/php/disable_putenv.conf@' \
    "$repo/bin/v-fix-php-ini-disable-functions" > "$fixture/bin/fix-php-ini"
sed 's@/etc/php/@"$fixture"/php/@' "$repo/func/change_ini.sh" > "$fixture/func/change_ini.sh"

cat > "$fixture/bin/id" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${fixture_uid:-0}"
EOF
cat > "$fixture/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case $1 in
    list-units)
        printf '%s\n' 'php8.2-fpm.service loaded active running' 'php8.3-fpm.service loaded failed failed'
        ;;
    restart)
        printf '%s\n' "$*" >> "$fixture/restarts"
        ;;
    *) exit 1 ;;
esac
EOF
chmod +x "$fixture/bin/"{id,systemctl}

existing="$fixture/php/8.2/fpm/php.ini"
missing="$fixture/php/8.3/fpm/php.ini"
protected="$fixture/php/8.3/fpm/extra/php.ini"
cli="$fixture/php/8.2/cli/php.ini"
marker=exec,system,passthru,shell_exec,proc_open,popen
printf 'disable_functions = old\nmemory_limit = 128M\n' > "$existing"
printf ';disable_functions = old\nmemory_limit = 128M' > "$missing"
printf 'disable_functions = protected\n' > "$protected"
touch "$protected.disable_patching"
printf 'disable_functions = cli\n' > "$cli"

if fixture_uid=1000 bash "$fixture/bin/fix-php-ini"; then
    echo 'Expected the php.ini command to reject a non-root user' >&2
    exit 1
fi
grep -Fxq 'disable_functions = old' "$existing"
[[ ! -e "$fixture/restarts" ]]

bash "$fixture/bin/fix-php-ini"
grep -Eq "^disable_functions = pcntl_alarm,.*,$marker\$" "$existing"
grep -Fxq "$(grep '^disable_functions =' "$existing")" "$missing"
grep -Fxq 'memory_limit = 128M' "$existing"
grep -Fxq 'memory_limit = 128M' "$missing"
if grep -Fq ';disable_functions' "$missing"; then
    echo 'Expected the obsolete commented directive to be cleared' >&2
    exit 1
fi
grep -Fxq 'disable_functions = protected' "$protected"
grep -Fxq 'disable_functions = cli' "$cli"
printf 'restart php8.2-fpm.service php8.3-fpm.service\n' > "$fixture/expected-restarts"
cmp "$fixture/expected-restarts" "$fixture/restarts"

bash "$fixture/bin/fix-php-ini"
cmp "$fixture/expected-restarts" "$fixture/restarts"

touch "$fixture/php/disable_putenv.conf"
bash "$fixture/bin/fix-php-ini"
grep -Eq "^disable_functions = .*,$marker,putenv\$" "$existing"
grep -Fxq "$(grep '^disable_functions =' "$existing")" "$missing"
[[ $(wc -l < "$fixture/restarts") -eq 2 ]]

source "$fixture/func/change_ini.sh"
directive='include.path ='
value='"/srv/site & /srv/other\cache"'
empty="$fixture/php/8.3/fpm/empty config/php.ini"
mkdir -p "$(dirname -- "$empty")"
touch "$empty"
printf '%s\n' 'includeXpath = keep' 'include.path = old' >> "$existing"
change_php_ini "$directive $value" "$directive" "$directive $value" 'Fixing include.path'
grep -Fxq "${directive} ${value}" "$existing"
grep -Fxq "${directive} ${value}" "$missing"
grep -Fxq "${directive} ${value}" "$empty"
grep -Fxq 'includeXpath = keep' "$existing"
[[ $(wc -l < "$fixture/restarts") -eq 3 ]]
change_php_ini "$directive $value" "$directive" "$directive $value" 'Fixing include.path'
[[ $(wc -l < "$fixture/restarts") -eq 3 ]]

printf 'OK: the PHP-FPM INI helper patches existing and missing directives and restarts services after changes\n'
