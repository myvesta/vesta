#!/bin/bash

TEST_USER_FIRST_TXT='"AAA BBB"'
TEST_USER_CHANGED_TXT='"AAA BBB CCC;"'
TEST_USER_SECOND_TXT='"AAA BBB CCC DDD"'
TEST_USER_CRON_SCHEDULE=('*' '*' '*' '*' '*')
TEST_USER_CRON_COMMAND='echo "AAA" > test1.txt; echo '\''BBB'\'' > test2.txt;'

fail_test() {
    printf 'Test failed: %s\n' "$1" >&2
    exit 1
}

check_directory_exists() {
    [[ -d $1 ]] || fail_test "Expected directory $1"
}

check_file_exists() {
    [[ -f $1 ]] || fail_test "Expected file $1"
}

check_path_absent() {
    [[ ! -e $1 && ! -L $1 ]] || fail_test "Expected $1 to be removed"
}

check_text_contains() {
    [[ $1 == *"$2"* ]] || fail_test "Expected $3 to contain: $2"
}

check_output_line() {
    grep -Fqx -- "$2" <<< "$1" ||
        fail_test "Expected an exact line in $3: $2"
}

check_file_contains() {
    local content
    check_file_exists "$1"
    content=$(< "$1") || fail_test "Could not read $1"
    check_text_contains "$content" "$2" "$1"
}

check_config_record() {
    local file=$1 line field
    shift
    check_file_exists "$file"
    while IFS= read -r line || [[ -n $line ]]; do
        for field in "$@"; do
            [[ " $line " == *" $field "* ]] || continue 2
        done
        return 0
    done < "$file"
    fail_test "Expected a record in $file with: $*"
}

check_account_home() {
    local entry actual_home
    entry=$(getent passwd "$1") || fail_test "Expected Unix account $1"
    IFS=: read -r _ _ _ _ _ actual_home _ <<< "$entry"
    [[ $actual_home == "$2" ]] ||
        fail_test "Expected home $2 for Unix account $1, got $actual_home"
    check_directory_exists "$2"
}

check_user_deleted() {
    local username=$1
    check_path_absent "$HOMEDIR/$username"
    check_path_absent "$VESTA/data/users/$username"
    if getent passwd "$username" >/dev/null; then
        fail_test "Unix account $username still exists"
    elif [[ $? -ne 2 ]]; then
        fail_test "Could not check whether Unix account $username was removed"
    fi
}

check_user_password() {
    "$BIN/v-check-user-password" "$1" "$2" >/dev/null ||
        fail_test "The myVesta password check rejected the expected password for $1"
}

check_user_profile() {
    local username=$1 email=$2
    local config="$VESTA/data/users/$username/user.conf"
    check_account_home "$username" "$HOMEDIR/$username"
    check_config_record "$config" "FNAME='Test'"
    check_config_record "$config" "LNAME='Acc'"
    check_config_record "$config" "CONTACT='$email'"
    check_config_record "$config" "PACKAGE='default'"
}

check_user_created() {
    check_user_profile "$1" "$3"
    check_user_password "$1" "$2"
}

check_restored_user_profile() {
    local username=$1 archive=$2 profile contact
    profile=$(tar -xOf "$archive" ./vesta/user.conf) ||
        fail_test "Could not read ./vesta/user.conf from $archive"
    contact=$(awk -F "'" '$1 == "CONTACT=" { print $2 }' <<< "$profile")
    [[ -n $contact ]] || fail_test "Expected a contact address in ./vesta/user.conf in $archive"
    check_user_profile "$username" "$contact"
}

check_user_language() {
    check_config_record "$VESTA/data/users/$1/user.conf" "LANGUAGE='$2'"
}

check_web_ssl_files() {
    local ssl="$HOMEDIR/$1/conf/web/ssl.$2"
    check_file_exists "$ssl.crt"
    check_file_exists "$ssl.key"
    check_file_exists "$ssl.pem"
}

check_https_content() {
    local domain=$1 expected=$2 address body
    shift 2
    local url="https://$domain/"

    # Resolve through the panel's DNS server so a local test zone is enough.
    address=$(dig @0 -t A "$domain" +short +time=5 +tries=1) ||
        fail_test "Could not query the local DNS server for an A record for $domain"
    address=${address%%$'\n'*}
    [[ $address =~ ^[0-9]+(\.[0-9]+){3}$ ]] ||
        fail_test "Expected an A record for $domain from the local DNS server, got: $address"
    body=$(curl --fail --silent --show-error --noproxy '*' --max-time 20 \
        --resolve "$domain:443:$address" "$@" "$url") ||
        fail_test "Could not fetch $url from $address"
    check_text_contains "$body" "$expected" "$url"
}

check_if_web_domain_created() {
    local username=$1 domain=$2
    local root="$HOMEDIR/$username/web/$domain/public_html"
    check_directory_exists "$root"
    check_file_contains "$root/index.html" "<h1>$domain</h1>"
    check_web_ssl_files "$username" "$domain"
    check_https_content "$domain" "<h1>$domain</h1>" --insecure
}

check_dns_and_mail_domains_created() {
    local username=$1 domain=$2
    local user_data="$VESTA/data/users/$username"
    check_config_record "$user_data/dns.conf" "DOMAIN='$domain'"
    check_file_exists "$user_data/dns/$domain.conf"
    check_config_record "$user_data/mail.conf" "DOMAIN='$domain'"
    check_directory_exists "$HOMEDIR/$username/mail/$domain"
}

check_letsencrypt_installed() {
    local username=$1 domain=$2
    local expected=${3:-"<h1>$domain</h1>"}
    check_config_record "$VESTA/data/users/$username/web.conf" \
        "DOMAIN='$domain'" "SSL='yes'" "LETSENCRYPT='yes'"
    check_web_ssl_files "$username" "$domain"
    check_file_exists "$HOMEDIR/$username/conf/web/ssl.$domain.ca"
    check_https_content "$domain" "$expected"
}

check_restored_web_domain() {
    local username=$1 domain=$2 archive=$3 settings
    local member="./web/$domain/vesta/web.conf"
    local expected='name="generator" content="WordPress '

    settings=$(tar -xOf "$archive" "$member") || fail_test "Could not read $member from $archive"
    check_directory_exists "$HOMEDIR/$username/web/$domain/public_html"
    if [[ " $settings " == *" LETSENCRYPT='yes' "* ]]; then
        check_letsencrypt_installed "$username" "$domain" "$expected"
    else
        check_config_record "$VESTA/data/users/$username/web.conf" "DOMAIN='$domain'" "SSL='yes'"
        check_web_ssl_files "$username" "$domain"
        check_https_content "$domain" "$expected" --insecure
    fi
}

check_wp_config_created() {
    check_file_exists "$HOMEDIR/$1/web/$2/public_html/wp-config.php"
}

check_mysql_database() {
    local name=$1 actual
    actual=$(mysql --batch --skip-column-names --database="$name" \
        --execute='SELECT DATABASE()') || fail_test "Could not open MySQL database $name"
    [[ $actual == "$name" ]] ||
        fail_test "Expected MySQL database $name, got: $actual"
}

check_wp_database() {
    local username=$1 domain=$2 definition
    local config="$HOMEDIR/$username/web/$domain/public_html/wp-config.php"
    local pattern="^[[:space:]]*define[[:space:]]*\([[:space:]]*['\"]DB_NAME['\"][[:space:]]*,[[:space:]]*['\"]([^'\"]+)['\"][[:space:]]*\)[[:space:]]*;"

    check_file_exists "$config"
    definition=$(grep -E '^[[:space:]]*define[[:space:]]*\(.*DB_NAME' "$config") ||
        fail_test "Expected a DB_NAME definition in $config"
    [[ $definition != *$'\n'* && $definition =~ $pattern ]] ||
        fail_test "Could not read a single DB_NAME from $config"
    local name=${BASH_REMATCH[1]}
    check_mysql_database "$name"
    printf '%s\n' "$name"
}

check_wp_installed() {
    "$BIN/v-run-wp-cli" "$1" core is-installed ||
        fail_test "WP-CLI did not find an installed WordPress site at $1"
}

check_ftp_account_created() {
    local username=$1 domain=$2 ftp_user="${1}_${3}"
    check_account_home "$ftp_user" "$HOMEDIR/$username/web/$domain"
    check_config_record "$VESTA/data/users/$username/web.conf" \
        "DOMAIN='$domain'" "FTP_USER='$ftp_user'"
}

find_dns_txt_record_id() {
    local domain=$2 value=$3 line ID RECORD TYPE PRIORITY VALUE SUSPENDED TIME DATE
    local file="$VESTA/data/users/$1/dns/$domain.conf"
    check_file_exists "$file"
    while IFS= read -r line || [[ -n $line ]]; do
        parse_config_variables --dns-record "$line" || fail_test "Could not parse DNS record in $file"
        if [[ $RECORD == '@' && $TYPE == TXT && $VALUE == "$value" && $SUSPENDED == no ]]; then
            printf '%s\n' "$ID"
            return 0
        fi
    done < "$file"
    fail_test "Expected an active apex TXT record $value in $file"
}

check_dns_txt_record() {
    local domain=$1 expected=$2 previous=${3-} answer
    answer=$(dig @0 -t TXT "$domain" +short +time=5 +tries=1) ||
        fail_test "Could not query the local DNS server for TXT records for $domain"
    if ! grep -Fqx -- "$expected" <<< "$answer"; then
        fail_test "Expected TXT record $expected for $domain, got: ${answer:-<no TXT answers>}"
    fi
    if [[ -n $previous ]] && grep -Fqx -- "$previous" <<< "$answer"; then
        fail_test "Expected TXT record $previous for $domain to be replaced by $expected"
    fi
}

check_mail_account_created() {
    local username=$1 domain=$2 account=$3
    check_directory_exists "$HOMEDIR/$username/mail/$domain/$account"
    check_config_record "$VESTA/data/users/$username/mail/$domain.conf" \
        "ACCOUNT='$account'" "SUSPENDED='no'"
}

send_test_email() {
    local domain=$1 account=$2 token message_id
    local recipient="$account@$domain"
    IFS= read -r token < /proc/sys/kernel/random/uuid ||
        fail_test "Could not generate a message ID for $recipient"
    message_id="<myvesta-test.$token@$domain>"

    printf 'From: %s\nTo: %s\nMessage-ID: %s\nSubject: myVesta mail delivery test\n\nThis is a test message.\n' \
        "$recipient" "$recipient" "$message_id" |
        /usr/sbin/sendmail -t -i -f "$recipient" >&2 ||
        fail_test "Could not submit test email to $recipient"
    printf '%s\n' "$message_id"
}

check_test_email_delivered() {
    local username=$1 domain=$2 account=$3 message_id=$4 message
    local maildir="$HOMEDIR/$username/mail/$domain/$account/new"
    check_directory_exists "$maildir"
    for message in "$maildir"/*; do
        [[ -f $message && ! -L $message ]] || continue
        if awk -v expected="$message_id" '
            { sub(/\r$/, "") }
            /^$/ { exit }
            tolower($1) == "message-id:" && $2 == expected { found = 1; exit }
            END { exit !found }
        ' "$message"; then
            return 0
        fi
    done
    fail_test "Expected test email with Message-ID $message_id in $maildir"
}

check_cron_job_added() {
    local username=$1 schedule=$2 command=$3 actual
    actual=$(crontab -u "$username" -l) ||
        fail_test "Could not read the installed crontab for $username"
    check_output_line "$actual" "$schedule $command" "the crontab for $username"
}

check_web_favourite() {
    local username=$1 domain=$2 expected=$3 entry list
    local file="$VESTA/data/users/$username/favourites.conf"
    check_file_exists "$file"
    entry=$(grep '^WEB=' "$file") || fail_test "Expected the WEB favourites list in $file"
    [[ $entry =~ ^WEB=\'([^\']*)\'$ ]] || fail_test "Could not read the WEB favourites list in $file"
    list=${BASH_REMATCH[1]}
    case $expected in
        present)
            [[ ,$list, == *",$domain,"* ]] ||
                fail_test "Expected $domain in the WEB favourites for $username, got: $list"
            ;;
        absent)
            [[ ,$list, != *",$domain,"* ]] ||
                fail_test "Expected $domain to be removed from the WEB favourites for $username"
            ;;
    esac
}

find_latest_user_backup() {
    local username=$1 directory="${OVERRIDE_BACKUP_PATH:-/backup}" archive name newest=
    local timestamp='^[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}\.tar$'

    check_directory_exists "$directory"
    for archive in "$directory/$username".*.tar; do
        [[ -f $archive ]] || continue
        name=${archive##*/}
        [[ ${name#"$username."} =~ $timestamp ]] || continue
        if [[ -z $newest || $archive -nt $newest ]]; then
            newest=$archive
        fi
    done
    [[ -n $newest ]] || fail_test "No backup archive found for $username in $directory"
    printf '%s\n' "$newest"
}

check_user_backup() {
    local username=$1 domain=$2 database=$3 name archive contents
    local file="$VESTA/data/users/$username/backup.conf"
    check_file_exists "$file"
    name=$(awk -F "'" '$1 == "BACKUP=" { name = $2 } END { print name }' "$file") ||
        fail_test "Could not read $file"
    [[ $name == "$username."*.tar && $name != */* ]] ||
        fail_test "Expected a registered backup for $username in $file, got: $name"
    archive="${OVERRIDE_BACKUP_PATH:-/backup}/$name"
    check_file_exists "$archive"
    contents=$(tar -tf "$archive") || fail_test "Could not list the contents of $archive"
    check_output_line "$contents" './vesta/user.conf' "$archive"
    check_output_line "$contents" "./web/$domain/domain_data.tar.gz" "$archive"
    check_output_line "$contents" "./dns/$domain/vesta/$domain.conf" "$archive"
    check_output_line "$contents" "./mail/$domain/accounts.tar.gz" "$archive"
    check_output_line "$contents" "./db/$database/$database.mysql.sql.gz" "$archive"
    check_output_line "$contents" './cron/cron.conf' "$archive"
}
