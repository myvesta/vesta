#!/bin/bash

echo "================================"
echo "=== Starting test-restore.sh ==="

source /usr/local/vesta/func/main.sh || exit $?
source /usr/local/vesta/test/functions.sh || exit $?
source "/usr/local/vesta/conf/vesta.conf" || fail_test "Could not load /usr/local/vesta/conf/vesta.conf"
export PATH="$BIN:$PATH"

hostname=$(hostname)
username="${1:-testacc}"
domain="${2:-$username.$hostname}"
account='info'

if [ -d "$HOMEDIR/$username" ]; then
    v-delete-user "$username"
    check_error "$?" 'v-delete-user' </dev/null
    check_user_deleted "$username"
fi

archive=$(find_latest_user_backup "$username") || exit $?
lastbackup=${archive##*/}

v-restore-user "$username" "$lastbackup"
check_error "$?" 'v-restore-user' </dev/null

check_restored_user_profile "$username" "$archive"
check_user_language "$username" 'en'
check_dns_and_mail_domains_created "$username" "$domain"
check_wp_config_created "$username" "$domain"
check_wp_database "$username" "$domain" >/dev/null
check_wp_installed "$domain"
check_restored_web_domain "$username" "$domain" "$archive"
check_ftp_account_created "$username" "$domain" 'ftp'
check_dns_txt_record "$domain" "$TEST_USER_CHANGED_TXT" "$TEST_USER_FIRST_TXT"
check_dns_txt_record "$domain" "$TEST_USER_SECOND_TXT"
check_mail_account_created "$username" "$domain" "$account"
check_cron_job_added "$username" "${TEST_USER_CRON_SCHEDULE[*]}" "$TEST_USER_CRON_COMMAND"
message_id=$(cat /tmp/test-user-message-id) || fail_test "Could not read the message ID from /tmp/test-user-message-id"
check_test_email_delivered "$username" "$domain" "$account" "$message_id"

printf 'Test user %s restored successfully from %s\n' "$username" "$lastbackup"
printf 'Domain: %s\n' "$domain"

echo "=== Test-restore.sh completed successfully ==="
echo "==============================================="
echo ""
exit 0
