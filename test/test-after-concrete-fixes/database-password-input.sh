#!/usr/bin/env bash
set -eo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
source_dir=${VESTA_TEST_SOURCE:-$repo}
fixture=$(mktemp -d /tmp/vesta-db-password.XXXXXXXX)
trap 'rm -rf -- "$fixture"' EXIT
export VESTA="$fixture/vesta"
export PATH="$fixture/clients:$PATH"
export sql_log="$fixture/sql.log"

user=fixture
data="$VESTA/data/users/$user"
password_file="$fixture/password"
mkdir -p "$VESTA"/{bin,conf,func,log} "$fixture/clients" "$data" "$fixture/tmp"
export TMPDIR="$fixture/tmp"

sed 's@^source /usr/local/vesta/func/error.sh$@source "$VESTA/func/error.sh"@' \
    "$source_dir/func/main.sh" > "$VESTA/func/main.sh"
sed 's@/tmp/e.psql@"$TMPDIR/e.psql"@g' "$source_dir/func/db.sh" > "$VESTA/func/db.sh"
cp "$source_dir/func/"{error,rebuild}.sh "$VESTA/func/"
for command in v-add-database v-change-database-password v-change-database-user; do
    sed -E 's@^([[:blank:]]*source[[:blank:]]+"?)/usr/local/vesta/@\1$VESTA/@' \
        "$source_dir/bin/$command" > "$VESTA/bin/$command"
done

cat > "$fixture/clients/mysql" <<'EOF'
#!/usr/bin/env bash
if [[ $2 == -e ]]; then
    printf '%s\n' "$3" >> "$sql_log"
    printf 'VERSION()\n%s\n' "$mysql_version"
    exit
fi
sql=$(cat)
printf '%s\n' "$sql" >> "$sql_log"
case "$sql" in
    'SHOW GRANTS FOR '*) printf "GRANT USAGE ON *.* IDENTIFIED BY PASSWORD '*FIXTURE'\n" ;;
    'SHOW CREATE USER '*) printf "CREATE USER 'fixture' IDENTIFIED WITH 'native_password' AS '*FIXTURE'\n" ;;
esac
EOF

cat > "$fixture/clients/psql" <<'EOF'
#!/usr/bin/env bash
case "$5" in
    -c) printf '%s\n' "$6" >> "$sql_log" ;;
    -f)
        sql=$(cat -- "$6")
        printf '%s\n' "$sql" >> "$sql_log"
        if [[ $sql == 'SELECT rolpassword '* ]]; then
            printf ' md5fixture\n'
        fi
        ;;
    *) exit 1 ;;
esac
EOF
chmod +x "$fixture/clients/"{mysql,psql}

printf "DB_SYSTEM='mysql,pgsql'\n" > "$VESTA/conf/vesta.conf"

run_command() {
    bash "$VESTA/bin/$1" "$user" "${@:2}"
}

assert_invalid() {
    local status=0 output
    output=$(run_command "$@" 2>&1) || status=$?
    if [[ $status != 2 || $output != 'Error: invalid database password format' ]]; then
        printf 'Expected %s to reject the password with exit 2, got exit %s and %q\n' \
            "$1" "$status" "$output" >&2
        exit 1
    fi
}

for variant in mariadb mysql8 pgsql; do
    type=mysql
    case "$variant" in
        mariadb) export mysql_version=10.11.19-MariaDB ;;
        mysql8) export mysql_version=8.0.45 ;;
        pgsql) type=pgsql ;;
    esac
    host_record="$VESTA/conf/$type.conf"
    printf "HOST='localhost' USER='admin' PASSWORD='fixture' TPL='template1' MAX_DB='10' U_DB_BASES='0' U_SYS_USERS='' SUSPENDED='no'\n" > "$host_record"
    printf "USER='%s'\nSUSPENDED='no'\nDATABASES='unlimited'\nU_DATABASES='0'\n" "$user" > "$data/user.conf"
    : > "$data/db.conf"
    : > "$sql_log"

    database="${user}_app"
    password='Fixture+42!'
    run_command v-add-database app login "$password" "$type" localhost
    grep -Fq "DB='$database' DBUSER='${user}_login'" "$data/db.conf"
    grep -Fxq "U_DATABASES='1'" "$data/user.conf"
    grep -Fq "'$password'" "$sql_log"

    password='New "pass" !#$;42'
    printf '%s\n%s\n' "$password" 'ignored second line' > "$password_file"
    run_command v-change-database-password "$database" "$password_file"
    grep -Fq "'$password'" "$sql_log"

    run_command v-change-database-user "$database" renamed
    grep -Fq "DBUSER='${user}_renamed'" "$data/db.conf"
    password='Rename+42!'
    run_command v-change-database-user "$database" updated "$password"
    grep -Fq "DBUSER='${user}_updated'" "$data/db.conf"
    grep -Fq "'$password'" "$sql_log"
    printf 'OK %s: add, password change and user change with and without a password exit 0\n' "$variant"

    [[ ${1-} != --valid-only ]] || continue

    state=("$data/db.conf" "$data/user.conf" "$host_record" "$sql_log")
    checksums=$(sha256sum "${state[@]}")
    for invalid in "bad'word" 'bad\word' $'bad\tword' $'bad\rword' $'bad\nword'; do
        assert_invalid v-add-database other login "$invalid" "$type" localhost
        assert_invalid v-change-database-password "$database" "$invalid"
        assert_invalid v-change-database-user "$database" deny "$invalid"
    done
    for invalid in "bad'word" 'bad\word' $'bad\tword' $'bad\rword'; do
        printf '%s\n' "$invalid" > "$password_file"
        assert_invalid v-add-database other login "$password_file" "$type" localhost
        assert_invalid v-change-database-password "$database" "$password_file"
        assert_invalid v-change-database-user "$database" deny "$password_file"
    done
    [[ $(sha256sum "${state[@]}") == "$checksums" ]]
    printf 'OK %s: unsupported characters exit 2, with SQL log and records intact\n' "$variant"
done
