#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
fixture=$(mktemp -d)
reload_pid=
cleanup() {
    [[ -z "$reload_pid" ]] || kill "$reload_pid" 2>/dev/null || true
    rm -rf -- "$fixture"
}
trap cleanup EXIT

export VESTA="$fixture/vesta" fixture
mkdir -p "$VESTA/nginx/"{conf,sbin}
conf="$VESTA/nginx/conf/nginx.conf"

# Run only the migration block, with the pid file redirected to the fixture.
sed -n '/^# Fix backup download path for newer nginx versions$/,/^fi$/p' "$repo/src/deb/vesta/postinst" |
    sed 's@/var/run/vesta-nginx.pid@$fixture/nginx.pid@g' > "$fixture/migrate.sh"
grep -Fq 'panel_nginx_conf=' "$fixture/migrate.sh"

cat > "$VESTA/nginx/sbin/vesta-nginx" <<'EOF'
#!/usr/bin/env bash
[[ "$*" == -t ]] || exit 2
printf 'tested\n' >> "$fixture/nginx-tests"
exit "${nginx_status:-0}"
EOF
chmod +x "$VESTA/nginx/sbin/vesta-nginx"

for name in nginx.conf nginx-deb12.conf; do
    template="$repo/src/deb/for-download/nginx/$name"
    [[ $(grep -Fxc '            alias   /backup/;' "$template") == 1 ]]
    if grep -Eq '^[[:space:]]*root[[:space:]]+/;' "$template"; then
        echo "Unexpected root / in $name" >&2
        exit 1
    fi

    # An existing installation with a custom port and the previous location.
    sed 's/listen          8083/listen          12383/' "$template" > "$fixture/expected.conf"
    sed 's@alias   /backup/;@root    /;@' "$fixture/expected.conf" > "$fixture/legacy.conf"

    # A failed configuration test restores the original file.
    cp "$fixture/legacy.conf" "$conf"
    nginx_status=1 bash "$fixture/migrate.sh"
    cmp "$fixture/legacy.conf" "$conf"

    # A successful update changes only the backup location and reloads nginx.
    rm -f "$fixture/nginx-tests" "$fixture/reloaded" "$fixture/ready"
    bash -c 'trap "touch \"$fixture/reloaded\"; exit 0" HUP; touch "$fixture/ready"; while :; do sleep 0.1; done' &
    reload_pid=$!
    for _ in {1..50}; do [[ ! -e "$fixture/ready" ]] || break; sleep 0.1; done
    printf '%s\n' "$reload_pid" > "$fixture/nginx.pid"
    bash "$fixture/migrate.sh"
    wait "$reload_pid"
    reload_pid=
    [[ -e "$fixture/reloaded" ]]
    rm -f "$fixture/nginx.pid"
    cmp "$fixture/expected.conf" "$conf"

    # A repeat run leaves the configuration and service alone.
    bash "$fixture/migrate.sh"
    cmp "$fixture/expected.conf" "$conf"
    [[ $(wc -l < "$fixture/nginx-tests") -eq 1 ]]
done

rm -f "$conf"
bash "$fixture/migrate.sh"
[[ ! -e "$conf" ]]

echo 'Panel backup location tests passed'
