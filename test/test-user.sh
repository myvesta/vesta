#!/bin/bash

echo "============================="
echo "=== Starting test-user.sh ==="

# Includes
source /usr/local/vesta/func/main.sh || exit $?
source /usr/local/vesta/test/functions.sh || exit $?
source "/usr/local/vesta/conf/vesta.conf" || fail_test "Could not load /usr/local/vesta/conf/vesta.conf"
export PATH="$BIN:$PATH"

hostname=$(hostname)
password=$(generate_password) || fail_test 'Could not generate the test account password'
username="${1:-testacc}"
domain="${2:-$username.$hostname}"
ssl_mode=${4-}
ssl_type='self-signed'
contact="admin@$hostname"
account='info'

if [ -d "$HOMEDIR/$username" ]; then
    v-delete-user "$username"
    check_error "$?" 'v-delete-user' </dev/null
    check_user_deleted "$username"
fi

v-add-user "$username" "$password" "$contact" 'default' 'Test' 'Acc'
check_error "$?" 'v-add-user' </dev/null
check_user_created "$username" "$password" "$contact"

v-change-user-language "$username" 'en'
check_error "$?" 'v-change-user-language' </dev/null
check_user_language "$username" 'en'

v-add-domain "$username" "$domain"
check_error "$?" 'v-add-domain' </dev/null
check_if_web_domain_created "$username" "$domain"
check_dns_and_mail_domains_created "$username" "$domain"

if [[ "$ssl_mode" == "install-ssl" ]]; then
    v-add-letsencrypt-domain "$username" "$domain" "www.$domain"
    check_error "$?" 'v-add-letsencrypt-domain' </dev/null
    check_letsencrypt_installed "$username" "$domain"
    ssl_type="Let's Encrypt"
fi

v-install-wordpress "$domain" --SKIP_LE=1
check_error "$?" 'v-install-wordpress' </dev/null
check_wp_config_created "$username" "$domain"
wp_database=$(check_wp_database "$username" "$domain") || exit $?
check_wp_installed "$domain"

v-add-web-domain-ftp "$username" "$domain" 'ftp' "$password" ''
check_error "$?" 'v-add-web-domain-ftp' </dev/null
check_ftp_account_created "$username" "$domain" 'ftp'

v-add-dns-record "$username" "$domain" '@' 'TXT' "$TEST_USER_FIRST_TXT" ''
check_error "$?" 'v-add-dns-record' </dev/null
check_dns_txt_record "$domain" "$TEST_USER_FIRST_TXT"
txt_id=$(find_dns_txt_record_id "$username" "$domain" "$TEST_USER_FIRST_TXT") || exit $?

v-change-dns-record "$username" "$domain" "$txt_id" "$TEST_USER_CHANGED_TXT" ''
check_error "$?" 'v-change-dns-record' </dev/null
check_dns_txt_record "$domain" "$TEST_USER_CHANGED_TXT" "$TEST_USER_FIRST_TXT"

v-add-dns-record "$username" "$domain" '@' 'TXT' "$TEST_USER_SECOND_TXT" ''
check_error "$?" 'v-add-dns-record' </dev/null
check_dns_txt_record "$domain" "$TEST_USER_SECOND_TXT"

v-add-mail-account "$username" "$domain" "$account" "$password" '0'
check_error "$?" 'v-add-mail-account' </dev/null
check_mail_account_created "$username" "$domain" "$account"

v-add-cron-job "$username" "${TEST_USER_CRON_SCHEDULE[@]}" "$TEST_USER_CRON_COMMAND"
check_error "$?" 'v-add-cron-job' </dev/null
check_cron_job_added "$username" "${TEST_USER_CRON_SCHEDULE[*]}" "$TEST_USER_CRON_COMMAND"

new_password=${3-}
if [[ -z $new_password ]]; then
    new_password=$(generate_password) || fail_test 'Could not generate the replacement password'
fi
v-change-user-password "$username" "$new_password"
check_error "$?" 'v-change-user-password' </dev/null
check_user_password "$username" "$new_password"

v-add-user-favourites "$username" 'web' "$domain"
check_error "$?" 'v-add-user-favourites' </dev/null
check_web_favourite "$username" "$domain" present

v-delete-user-favourites "$username" 'web' "$domain"
check_error "$?" 'v-delete-user-favourites' </dev/null
check_web_favourite "$username" "$domain" absent

message_id=$(send_test_email "$domain" "$account") || exit $?
echo "$message_id" > /tmp/test-user-message-id
sleep 5
check_test_email_delivered "$username" "$domain" "$account" "$message_id"

# here add additional checks for the myvesta commands

v-backup-user "$username"
check_error "$?" 'v-backup-user' </dev/null
check_user_backup "$username" "$domain" "$wp_database"

printf 'Test user %s created successfully\n' "$username"
printf 'Password: %s\n' "$new_password"
printf 'Domain: %s\n' "$domain"
printf 'SSL: %s\n' "$ssl_type"
printf 'WordPress: installed\n'

echo "=== Test-user.sh completed successfully ==="
echo "==========================================="
echo ""
exit 0
