#!/usr/bin/env bash

myvesta_main_sh_loaded=1
export myvesta_main_sh_loaded

# Internal variables
export VESTA="${VESTA:-/usr/local/vesta}"
HOMEDIR='/home'
ADDITIONAL_HOME_MOUNT_POINT='/hdd/home'
BACKUP='/backup'
BACKUP_GZIP=9
BACKUP_DISK_LIMIT=95
BACKUP_LA_LIMIT=5
RRD_STEP=300
BIN=$VESTA/bin
USER_DATA=$VESTA/data/users/$user
WEBTPL=$VESTA/data/templates/web
DNSTPL=$VESTA/data/templates/dns
RRD=$VESTA/web/rrd
SENDMAIL="$VESTA/web/inc/mail-wrapper.php"
i_am_in_backup_all_users=0
if [ -z "$REDIRECT_ERROR_TO_STDERR" ]; then
    REDIRECT_ERROR_TO_STDERR=0
fi

# Return codes
OK=0
E_ARGS=1
E_INVALID=2
E_NOTEXIST=3
E_EXISTS=4
E_SUSPENDED=5
E_UNSUSPENDED=6
E_INUSE=7
E_LIMIT=8
E_PASSWORD=9
E_FORBIDEN=10
E_DISABLED=11
E_PARSING=12
E_DISK=13
E_LA=14
E_CONNECT=15
E_FTP=16
E_DB=17
E_RRD=18
E_UPDATE=19
E_RESTART=20
E_TEAPOT=418

source /usr/local/vesta/func/error.sh

# Event string for logger
for ((I=1; I <= $# ; I++)); do
    if [[ "$HIDE" != $I ]]; then
        # Keep carriage returns and newlines from splitting the log entry.
        ARGUMENTS="$ARGUMENTS '${!I//[$'\r\n']/ }'"
    else
        ARGUMENTS="$ARGUMENTS '******'"
    fi
done

# Log event function
log_event() {
    if [ -z "$time" ]; then
        LOG_TIME="$(date +'%F %T') $(basename $0)"
    else
        LOG_TIME="$date $time $(basename $0)"
    fi
    if ! [[ "$1" =~ ^-?[0-9]+$ ]]; then
        echo "$LOG_TIME $2 [Error $1]" >> $VESTA/log/error.log
        return
    fi
    if [ "$1" -eq 0 ]; then
        echo "$LOG_TIME $2" >> $VESTA/log/system.log
    else
        echo "$LOG_TIME $2 [Error $1]" >> $VESTA/log/error.log
    fi
}

# Log user history
log_history() {
    cmd=$1
    undo=${2-no}
    log_user=${3-$user}
    log=$VESTA/data/users/$log_user/history.log
    touch $log
    if [ '999' -lt "$(wc -l $log |cut -f 1 -d ' ')" ]; then
        log_archive="$log.`date +%Y%m%d%H%M%S`"
        cp $log $log_archive
        tail -n 499 $log > $log.moved
        mv -f $log.moved $log
        chmod 660 $log
        chmod 660 $log_archive
    fi
    if [ -z "$date" ]; then
        time_n_date=$(date +'%T %F')
        time=$(echo "$time_n_date" |cut -f 1 -d \ )
        date=$(echo "$time_n_date" |cut -f 2 -d \ )
    fi
    curr_str=$(grep "ID=" $log | cut -f 2 -d \' | sort -n | tail -n1)
    id="$((curr_str +1))"
    cmd=$(echo "$cmd" | sed "s/'/\"/g")
    cmd=$(printf "%q" "$cmd")
    cmd=$(echo "$cmd" | sed 's/\\ / /g')
    echo "ID='$id' DATE='$date' TIME='$time' CMD='$cmd' UNDO='$undo'" >> $log
}

# Result checker
check_result() {
    if [ $1 -ne 0 ]; then
        if [ -z "$SILENT_MODE" ]; then
            if [ "$REDIRECT_ERROR_TO_STDERR" -eq 1 ]; then
                echo "Error: $2" >&2
            else
                echo "Error: $2"
            fi
        fi
        if [ ! -z "$3" ]; then
            log_event "$3" "$ARGUMENTS"
            exit $3
        else
            log_event "$1" "$ARGUMENTS"
            exit $1
        fi
    fi
}

# Argument list checker
check_args() {
    if [ "$1" -gt "$2" ]; then
        if [ -z "$SILENT_MODE" ]; then
            if [ "$REDIRECT_ERROR_TO_STDERR" -eq 1 ]; then
                echo "Usage: $(basename $0) $3" >&2
            else
                echo "Usage: $(basename $0) $3"
            fi
        fi
        check_result $E_ARGS "not enought arguments" >/dev/null
    fi
}

# Subsystem checker
is_system_enabled() {
    if [ -z "$1" ] || [ "$1" = no ]; then
        check_result $E_DISABLED "$2 is not enabled"
    fi
}


# User package check
is_package_full() {
    case "$1" in
        WEB_DOMAINS) used=$(wc -l $USER_DATA/web.conf);;
        WEB_ALIASES) used=$(echo $aliases |tr ',' '\n' |wc -l);;
        DNS_DOMAINS) used=$(wc -l $USER_DATA/dns.conf);;
        DNS_RECORDS) used=$(wc -l $USER_DATA/dns/$domain.conf);;
        MAIL_DOMAINS) used=$(wc -l $USER_DATA/mail.conf);;
        MAIL_ACCOUNTS) used=$(wc -l $USER_DATA/mail/$domain.conf);;
        DATABASES) used=$(wc -l $USER_DATA/db.conf);;
        CRON_JOBS) used=$(wc -l $USER_DATA/cron.conf);;
    esac
    used=$(echo "$used"| cut -f 1 -d \ )
    limit=$(grep "^$1=" $USER_DATA/user.conf |cut -f 2 -d \')
    if [ "$limit" != 'unlimited' ] && [[ "$used" -ge "$limit" ]]; then
        check_result $E_LIMIT "$1 limit is reached :: upgrade user package"
    fi
}

# User owner for reseller plugin
get_user_owner() {
    if [ -z "$RESELLER_KEY" ]; then
        owner='admin'
    else
        owner=$(grep "^OWNER" $USER_DATA/user.conf| cut -f 2 -d \')
        if [ -z "$owner" ]; then
            owner='admin'
        fi
    fi
}

# Random password generator
generate_password() {
    matrix=$1
    lenght=$2
    if [ -z "$matrix" ]; then
        matrix=0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz
    fi
    if [ -z "$lenght" ]; then
        lenght=16
    fi
    i=1
    while [ $i -le $lenght ]; do
        pass="$pass${matrix:$(($RANDOM%${#matrix})):1}"
       ((i++))
    done
    echo "$pass"
}

# Package existence check
is_package_valid() {
    if [ -z "$1" ]; then
        pkg_dir="$VESTA/data/packages"
    fi
    if [ ! -e "$pkg_dir/$package.pkg" ]; then
        check_result $E_NOTEXIST "package $package doesn't exist"
    fi
}

# Validate system type
is_type_valid() {
    if [[ -z $2 || $2 == *,* || ,$1, != *",$2,"* ]]; then
        check_result "$E_INVALID" "$2 type is invalid"
    fi
}

# Check user backup settings
is_backup_enabled() {
    BACKUPS=$(grep "^BACKUPS=" $USER_DATA/user.conf | cut -f2 -d \')
    if [ -z "$BACKUPS" ] || [[ "$BACKUPS" -le '0' ]]; then
        check_result 0 "user backup is disabled"
        exit 0
    fi
}

# Check user backup settings
is_backup_scheduled() {
    if [ -e "$VESTA/data/queue/backup.pipe" ]; then
        check_q=$(grep " $user " $VESTA/data/queue/backup.pipe | grep $1)
        if [ ! -z "$check_q" ]; then
            check_result $E_EXISTS "$1 is already scheduled"
        fi
    fi
}

# Serialize changes to backup.pipe even when a writer replaces the file.
with_backup_queue_lock() (
    flock -x 9 || exit
    "$@"
) 9>>"$VESTA/data/queue/backup.pipe.lock"

# Check for duplicates and append while the queue lock is held.
append_backup_queue_task() {
    is_backup_scheduled "$1"
    printf '%s\n' "$2" >> "$VESTA/data/queue/backup.pipe"
}

# Direct backup and restore invocations still clean up their pending tasks.
remove_backup_queue_task() {
    if [ "${VESTA_BACKUP_QUEUE_WORKER:-}" = 1 ]; then
        return 0
    fi
    with_backup_queue_lock sed -i "$1" "$VESTA/data/queue/backup.pipe"
}

# Check if object is new
is_object_new() {
    if [ $2 = 'USER' ]; then
        if [ -d "$USER_DATA" ]; then
            object="OK"
        fi
    else
        object=$(grep "$2='$3'" $USER_DATA/$1.conf)
    fi
    if [ ! -z "$object" ]; then
        check_result $E_EXISTS "$2=$3 is already exists"
    fi
}

# Check if object is valid
is_object_valid() {
    if [ $2 = 'USER' ]; then
        is_user_format_valid $3 'user'
        user_vst_dir=$(basename $3)
        if [ ! -d "$VESTA/data/users/$user_vst_dir" ]; then
            check_result $E_NOTEXIST "$1 $3 doesn't exist"
        fi
    else
        object=$(grep -F -- "$2='$3'" "$VESTA/data/users/$user/$1.conf")
        if [ -z "$object" ]; then
            arg1=$(basename $1)
            arg2=$(echo $2 |tr '[:upper:]' '[:lower:]')
            check_result $E_NOTEXIST "$arg1 $arg2 $3 doesn't exist"
        fi
    fi
}

# Check if object is supended
is_object_suspended() {
    if [ $2 = 'USER' ]; then
        spnd=$(cat $USER_DATA/$1.conf|grep "SUSPENDED='yes'")
    else
        spnd=$(grep -F -- "$2='$3'" "$USER_DATA/$1.conf" | grep "SUSPENDED='yes'")
    fi
    if [ -z "$spnd" ]; then
        check_result $E_UNSUSPENDED "$(basename $1) $3 is not suspended"
    fi
}

# Check if object is unsupended
is_object_unsuspended() {
    if [ $2 = 'USER' ]; then
        spnd=$(cat $USER_DATA/$1.conf |grep "SUSPENDED='yes'")
    else
        spnd=$(grep -F -- "$2='$3'" "$USER_DATA/$1.conf" | grep "SUSPENDED='yes'")
    fi
    if [ ! -z "$spnd" ]; then
        if [ ! -z "$VERBOSE_MODE" ]; then
            echo "Error: $(basename $1) $3 is suspended"
        fi
        check_result $E_SUSPENDED "$(basename $1) $3 is suspended"
    fi
}

# Validate a field name before indirect expansion or substitution.
validate_object_field() {
    if [[ ! $1 =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]]; then
        check_result "$E_INVALID" "Invalid object field [$1]"
    fi
}

# Check if object value is empty
is_object_value_empty() {
    local _object_field=${4#\$}
    validate_object_field "$_object_field"
    str=$(grep "$2='$3'" $USER_DATA/$1.conf)
    parse_config_variables "$str"
    value=${!_object_field-}
    if [ ! -z "$value" ] && [ "$value" != 'no' ]; then
        check_result $E_EXISTS "$_object_field=$value is already exists"
    fi
}

# Check if object value is empty
is_object_value_exist() {
    local _object_field=${4#\$}
    validate_object_field "$_object_field"
    str=$(grep "$2='$3'" $USER_DATA/$1.conf)
    parse_config_variables "$str"
    value=${!_object_field-}
    if [ -z "$value" ] || [ "$value" = 'no' ]; then
        check_result $E_NOTEXIST "$_object_field=$value doesn't exist"
    fi
}

# Check if password is transmitted via file
is_password_valid() {
    if [[ "$password" =~ ^/tmp/ ]]; then
        if [ -f "$password" ]; then
            password="$(head -n1 $password)"
        fi
    fi
}

# Check if hash is transmitted via file
is_hash_valid() {
    if [[ "$hash" =~ ^/tmp/ ]]; then
        if [ -f "$hash" ]; then
            hash="$(head -n1 $hash)"
        fi
    fi
}

# Check if directory is a symlink
is_dir_symlink() {
    if [[ -L "$1" ]]; then
        check_result $E_FORBIDEN "$1 directory is a symlink"
    fi
}

# Check if file exists
if_file_exists() {
    if [[ -f "$1" ]]; then
        check_result $E_FORBIDEN "$1 file exists"
    fi
}

# Check if directory exists
if_dir_exists() {
    if [[ -d "$1" ]]; then
        check_result $E_FORBIDEN "$1 directory exists"
    fi
}

# Get object value
get_object_value() {
    local _object_field=${4#\$}
    validate_object_field "$_object_field"
    object=$(grep -F -- "$2='$3'" "$USER_DATA/$1.conf")
    parse_config_variables "$object"
    printf '%s\n' "${!_object_field-}"
}

# Update object value
update_object_value() {
    local _object_field=${4#\$}
    validate_object_field "$_object_field"
    row=$(grep -nm1 -F -- "$2='$3'" "$USER_DATA/$1.conf") || return
    lnr=${row%%:*}
    object=${row#*:}
    parse_config_variables "$object"
    old=${!_object_field-}
    old=$(printf '%s\n' "$old" | sed 's/[][\\.^$*/]/\\&/g')
    new=$(printf '%s\n' "$5" | sed -e 's/\\/\\\\/g' -e 's/&/\\&/g' -e 's/\//\\\//g')
    sed -i "$lnr s/$_object_field='$old'/$_object_field='$new'/g" \
        "$USER_DATA/$1.conf"
}

# Add object key
add_object_key() {
    validate_object_field "$4"
    validate_object_field "$5"
    row=$(grep -nm1 -F -- "$2='$3'" "$USER_DATA/$1.conf") || return
    lnr=${row%%:*}
    object=${row#*:}
    if ! grep -qF -- "$4=" <<< "$object"; then
        sed -i "$lnr s/$5='/$4='' $5='/" "$USER_DATA/$1.conf"
    fi
}

# Search objects
search_objects() {
    local _object_field=$4
    validate_object_field "$_object_field"
    OLD_IFS="$IFS"
    IFS=$'\n'
    for line in $(grep "$2='$3'" "$USER_DATA/$1.conf"); do
        parse_config_variables "$line"
        printf '%s\n' "${!_object_field-}"
    done
    IFS="$OLD_IFS"
}

# List objects
list_objects() {
    local _object_field=$2
    validate_object_field "$_object_field"
    OLD_IFS="$IFS"
    IFS=$'\n'
    for line in $(cat "$USER_DATA/$1.conf"); do
        parse_config_variables "$line"
        printf '%s\n' "${!_object_field-}"
    done
    IFS="$OLD_IFS"
}

# Get user value
get_user_value() {
    grep "^${1//$/}=" $USER_DATA/user.conf |awk -F "'" '{print $2}'
}

# Update user value in user.conf
update_user_value() {
    key="${2//$}"
    lnr=$(grep -n "^$key='" $VESTA/data/users/$1/user.conf |cut -f 1 -d ':')
    if [ ! -z "$lnr" ]; then
        sed -i "$lnr d" $VESTA/data/users/$1/user.conf
        sed -i "$lnr i\\$key='${3}'" $VESTA/data/users/$1/user.conf
    fi
}

# Increase user counter
increase_user_value() {
    key="${2//$}"
    factor="${3-1}"
    conf="$VESTA/data/users/$1/user.conf"
    old=$(grep "$key=" $conf | cut -f 2 -d \')
    if [ -z "$old" ]; then
        old=0
    fi
    new=$((old + factor))
    sed -i "s/$key='$old'/$key='$new'/g" $conf
}

# Decrease user counter
decrease_user_value() {
    key="${2//$}"
    factor="${3-1}"
    conf="$VESTA/data/users/$1/user.conf"
    old=$(grep "$key=" $conf | cut -f 2 -d \')
    if [ -z "$old" ]; then
        old=0
    fi
    if [ "$old" -le 1 ]; then
        new=0
    else
        new=$((old - factor))
    fi
    if [ "$new" -lt 0 ]; then
        new=0
    fi
    sed -i "s/$key='$old'/$key='$new'/g" $conf
}

# Notify user
send_notice() {
    topic=$1
    notice=$2

    if [ "$notify" = 'yes' ]; then
        touch $USER_DATA/notifications.conf
        chmod 660 $USER_DATA/notifications.conf

        time_n_date=$(date +'%T %F')
        time=$(echo "$time_n_date" |cut -f 1 -d \ )
        date=$(echo "$time_n_date" |cut -f 2 -d \ )

        nid=$(grep "NID=" $USER_DATA/notifications.conf |cut -f 2 -d \')
        nid=$(echo "$nid" |sort -n |tail -n1)
        if [ ! -z "$nid" ]; then
            nid="$((nid +1))"
        else
            nid=1
        fi

        str="NID='$nid' TOPIC='$topic' NOTICE='$notice' TYPE='$type'"
        str="$str ACK='no' TIME='$time' DATE='$date'"

        echo "$str" >> $USER_DATA/notifications.conf

        if [ -z "$(grep NOTIFICATIONS $USER_DATA/user.conf)" ]; then
            sed -i "s/^TIME/NOTIFICATIONS='yes'\nTIME/g" $USER_DATA/user.conf
        else
            update_user_value "$user" '$NOTIFICATIONS' "yes"
        fi
    fi
}

# Recalculate U_DISK value
recalc_user_disk_usage() {
    u_usage=0
    if [ -f "$USER_DATA/web.conf" ]; then
        usage=0
        dusage=$(grep 'U_DISK=' $USER_DATA/web.conf |\
            awk -F "U_DISK='" '{print $2}' | cut -f 1 -d \')
        for disk_usage in $dusage; do 
                usage=$((usage + disk_usage))
        done
        d=$(grep "U_DISK_WEB='" $USER_DATA/user.conf | cut -f 2 -d \')
        sed -i "s/U_DISK_WEB='$d'/U_DISK_WEB='$usage'/g" $USER_DATA/user.conf
        u_usage=$((u_usage + usage))
    fi

    if [ -f "$USER_DATA/mail.conf" ]; then
        usage=0
        dusage=$(grep 'U_DISK=' $USER_DATA/mail.conf |\
            awk -F "U_DISK='" '{print $2}' | cut -f 1 -d \')
        for disk_usage in $dusage; do 
                usage=$((usage + disk_usage))
        done
        d=$(grep "U_DISK_MAIL='" $USER_DATA/user.conf | cut -f 2 -d \')
        sed -i "s/U_DISK_MAIL='$d'/U_DISK_MAIL='$usage'/g" $USER_DATA/user.conf
        u_usage=$((u_usage + usage))
    fi

    if [ -f "$USER_DATA/db.conf" ]; then
        usage=0
        dusage=$(grep 'U_DISK=' $USER_DATA/db.conf |\
            awk -F "U_DISK='" '{print $2}' | cut -f 1 -d \')
        for disk_usage in $dusage; do 
                usage=$((usage + disk_usage))
        done
        d=$(grep "U_DISK_DB='" $USER_DATA/user.conf | cut -f 2 -d \')
        sed -i "s/U_DISK_DB='$d'/U_DISK_DB='$usage'/g" $USER_DATA/user.conf
        u_usage=$((u_usage + usage))
    fi
    usage=$(grep 'U_DISK_DIRS=' $USER_DATA/user.conf | cut -f 2 -d "'")
    u_usage=$((u_usage + usage))
    old=$(grep "U_DISK='" $USER_DATA/user.conf | cut -f 2 -d \')
    sed -i "s/U_DISK='$old'/U_DISK='$u_usage'/g" $USER_DATA/user.conf
}

# Recalculate U_BANDWIDTH value
recalc_user_bandwidth_usage() {
    usage=0
    bandwidth_usage=$(grep 'U_BANDWIDTH=' $USER_DATA/web.conf |\
        awk -F "U_BANDWIDTH='" '{print $2}'|cut -f 1 -d \')
    for bandwidth in $bandwidth_usage; do 
        usage=$((usage + bandwidth))
    done
    old=$(grep "U_BANDWIDTH='" $USER_DATA/user.conf | cut -f 2 -d \')
    sed -i "s/U_BANDWIDTH='$old'/U_BANDWIDTH='$usage'/g" $USER_DATA/user.conf
}

# Get next cron job id
get_next_cronjob() {
    if [ -z "$job" ]; then
        curr_str=$(grep "JOB=" $USER_DATA/cron.conf|cut -f 2 -d \'|\
                 sort -n|tail -n1)
        job="$((curr_str +1))"
    fi
}

# Sort cron jobs by id
sort_cron_jobs() {
    cat $USER_DATA/cron.conf |sort -n -k 2 -t \' > $USER_DATA/cron.tmp
    mv -f $USER_DATA/cron.tmp $USER_DATA/cron.conf
}

# Match the legacy on-disk format without running it as shell input.
read_cron_record() {
    local schedule="([0-9*/,-]+)" pattern
    pattern="^JOB='([0-9]+)' MIN='$schedule' HOUR='$schedule' DAY='$schedule' MONTH='$schedule' WDAY='$schedule'"
    pattern+=" CMD='([^']*)' SUSPENDED='(yes|no)' TIME='[0-9:]+' DATE='[0-9-]+'$"
    [[ $1 != *$'\r'* && $1 != *$'\n'* && $1 =~ $pattern ]] || return 1
    MIN=${BASH_REMATCH[2]} HOUR=${BASH_REMATCH[3]} DAY=${BASH_REMATCH[4]}
    MONTH=${BASH_REMATCH[5]} WDAY=${BASH_REMATCH[6]}
    CMD=${BASH_REMATCH[7]} SUSPENDED=${BASH_REMATCH[8]}
}

# Only the exact maintenance commands shipped by myVesta can leave admin's
# unprivileged crontab. Never copy arbitrary commands or arguments to cron.d.
is_panel_cron_command() {
    [[ $1 == 'sudo /usr/local/vesta/bin/'* ]] || return 1
    case "${1#sudo /usr/local/vesta/bin/}" in
        'v-update-sys-queue disk'|'v-update-sys-queue traffic'|'v-update-sys-queue webstats'|\
        'v-update-sys-queue backup'|'v-update-sys-queue restart'|'v-update-sys-queue letsencrypt'|\
        'v-update-sys-queue dns-cluster'|'v-cron-detect-services-state-change 1'|\
        v-backup-users|v-update-user-stats|v-update-sys-rrd|v-cron-system-fixes|\
        v-fix-website-permissions-for-all-websites-only-php|v-df-snapshot-make|\
        v-df-snapshot-logs-cleaner|v-update-sys-vesta-all|v-update-letsencrypt-ssl|\
        v-update-sys-bunnycdn-ips|v-add-vesta-softaculous) return 0 ;;
        *) return 1 ;;
    esac
}

# Render from parsed panel records, never from the hosting user's crontab.
# During migration also collect the exact lines to retire from that crontab.
render_panel_cron() {
    local line MIN HOUR DAY MONTH WDAY CMD SUSPENDED schedule
    printf '%s\n' '# Managed by myVesta' 'VESTA=/usr/local/vesta'
    while IFS= read -r line || [[ -n $line ]]; do
        read_cron_record "$line" || return 1
        [[ $SUSPENDED == no ]] && is_panel_cron_command "$CMD" || continue
        schedule="$MIN $HOUR $DAY $MONTH $WDAY"
        printf '%s root %s\n' "$schedule" "${CMD#sudo }" || return 1
        if [[ -n ${2:-} ]]; then
            printf '%s %s\n' "$schedule" "$CMD" >> "$2" || return 1
        fi
    done < "$1"
}

# Sync cronjobs with system cron
sync_cron_jobs() {
    local panel_cron=false tmp
    source $USER_DATA/user.conf
    if [[ $user == admin && -f $VESTA/data/upgrades/panel-account ]]; then
        panel_cron=true
        tmp=$(mktemp /etc/cron.d/.myvesta-panel.XXXXXX) || check_result "$E_DISK" "Cannot stage panel cron"
        if ! render_panel_cron "$USER_DATA/cron.conf" > "$tmp" ||
            ! chmod 0644 "$tmp" || ! mv -f "$tmp" /etc/cron.d/myvesta-panel; then
            rm -f "$tmp"
            check_result "$E_PARSING" "Cannot install panel cron"
        fi
    fi
    if [ -e "/var/spool/cron/crontabs" ]; then
        crontab="/var/spool/cron/crontabs/$user"
    else
        crontab="/var/spool/cron/$user"
    fi
    rm -f $crontab
    touch "$crontab"
    if [ "$CRON_REPORTS" = 'yes' ]; then
        echo "MAILTO=$CONTACT" > $crontab
        echo 'CONTENT_TYPE="text/plain; charset=utf-8"' >> $crontab
    fi
    while IFS= read -r line || [[ -n $line ]]; do
        read_cron_record "$line" || check_result "$E_PARSING" "Invalid cron record"
        if [ "$SUSPENDED" = 'no' ]; then
            if $panel_cron && is_panel_cron_command "$CMD"; then
                continue
            fi
            echo "$MIN $HOUR $DAY $MONTH $WDAY $CMD" |\
                sed -e "s/%quote%/'/g" -e "s/%dots%/:/g" \
                >> $crontab
        fi
    done < $USER_DATA/cron.conf
    chown $user:$user $crontab
    chmod 600 $crontab
}

# User format validator
is_user_format_valid() {
    if [ ${#1} -eq 1 ]; then
        if ! [[ "$1" =~ ^^[[:alnum:]]$ ]]; then
            check_result $E_INVALID "invalid $2 format :: $1"
        fi
    else
        if ! [[ "$1" =~ ^[[:alnum:]][-|\.|_[:alnum:]]{0,64}[[:alnum:]]$ ]]
            then
            check_result $E_INVALID "invalid $2 format :: $1"
        fi
    fi
}

# Reject control characters before a domain is normalized or used as data.
check_domain_control_characters() {
    [[ $1 != *[[:cntrl:]]* ]] || check_result "$E_INVALID" "invalid ${2-domain} format"
}

# Domain format validator
is_domain_format_valid() {
    object_name=${2-domain}
    check_domain_control_characters "$1" "$object_name"
    exclude="[!|@|#|$|^|&|*|(|)|+|=|{|}|:|,|<|>|?|_|/|\|\"|'|;|%|\`| ]"
    if [[ $1 =~ $exclude ]] || [[ $1 =~ ^[0-9]+$ ]] || [[ $1 =~ \.\. ]]; then
        check_result $E_INVALID "invalid $object_name format :: $1"
    fi
}

# Alias format validator
is_alias_format_valid() {
    local name='(\*\.)?[[:alnum:]-]+(\.[[:alnum:]-]+)*'
    [[ $1 =~ ^$name(,$name)*$ ]] || check_result "$E_INVALID" "invalid alias format :: $1"
}

# IP format validator (supports IPv4 and IPv6)
is_ip_format_valid() {
    object_name=${2-ip}
    ip_input="$1"
    ip_clean="${ip_input%/*}"
    cidr="${ip_input#*/}"

    ipv4_regex='^([1-9]?[0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])(\.([0-9]?[0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])){3}$'
    ipv6_regex_full='^([0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}$'
    ipv6_regex_short='^(([0-9a-fA-F]{1,4}:){1,7}|:):(([0-9a-fA-F]{1,4}:){1,7}|:)|^([0-9a-fA-F]{1,4}:){1,7}:$'

    valid_ip=0
    valid_cidr=1

    ip_is_ipv6=0

    # Check for IPv4
    if [[ "$ip_clean" =~ $ipv4_regex ]]; then
        valid_ip=1
        if [[ "$ip_input" == *"/"* ]]; then
            if ! [[ "$cidr" =~ ^[0-9]+$ ]] || [[ "$cidr" -lt 0 ]] || [[ "$cidr" -gt 32 ]]; then
                valid_cidr=0
            fi
        fi
    fi

    # Check for IPv6
    if [[ "$valid_ip" -eq 0 ]]; then
        # Check full form or compressed
        if [[ "$ip_clean" =~ $ipv6_regex_full ]] || [[ "$ip_clean" =~ $ipv6_regex_short ]]; then
            valid_ip=2
            ip_is_ipv6=1
            if [[ "$ip_input" == *"/"* ]]; then
                if ! [[ "$cidr" =~ ^[0-9]+$ ]] || [[ "$cidr" -lt 0 ]] || [[ "$cidr" -gt 128 ]]; then
                    valid_cidr=0
                fi
            fi
        fi
    fi

    if [[ "$valid_ip" -eq 0 ]] || [[ "$valid_cidr" -eq 0 ]]; then
        check_result $E_INVALID "invalid $object_name format :: $ip_input"
    fi
}

# Proxy extention format validator
is_extention_format_valid() {
    exclude="[!|#|$|^|&|(|)|+|=|{|}|:|@|<|>|?|/|\|\"|'|;|%|\`| ]"
    if [[ "$1" =~ $exclude ]]; then
        check_result $E_INVALID "invalid proxy extention format :: $1"
    fi
}

# Number format validator
is_number_format_valid() {
    object_name=${2-number}
    if ! [[ "$1" =~ ^[0-9]+$ ]] ; then
        check_result $E_INVALID "invalid $object_name format :: $1"
    fi
}

# Autoreply format validator
is_autoreply_format_valid() {
    if [[ "$1" =~ [$|\`] ]] || [ 10240 -le ${#1} ]; then
        check_result $E_INVALID "invalid autoreply format :: $1"
    fi
}

# Boolean format validator
is_boolean_format_valid() {
    if [ "$1" != 'yes' ] && [ "$1" != 'no' ]; then
        check_result $E_INVALID "invalid $2 format :: $1"
    fi
}

# Common format validator
is_common_format_valid() {
    exclude="[!|#|$|^|&|(|)|+|=|{|}|:|<|>|?|/|\|\"|'|;|%|\`| ]"
    if [[ "$1" =~ $exclude ]]; then
        check_result $E_INVALID "invalid $2 format :: $1"
    fi
    if [ 400 -le ${#1} ]; then
        check_result $E_INVALID "invalid $2 format :: $1"
    fi
    if [[ "$1" =~ @ ]] && [ ${#1} -gt 1 ] ; then
        check_result $E_INVALID "invalid $2 format :: $1"
    fi
    if [[ $1 =~ \* ]]; then
        if [[ "$(echo $1 | grep -o '\*\.' |wc -l)" -eq 0 ]] && [[ $1 != '*' ]] ; then
                        check_result $E_INVALID "invalid $2 format :: $1"
        fi
    fi
    if [[ $(echo -n "$1" | tail -c 1) =~ [^a-zA-Z0-9_*@] ]]; then
           check_result $E_INVALID "invalid $2 format :: $1"
    fi
    if [[ $(echo -n "$1" | grep -c '\.\.') -gt 0 ]];then
           check_result $E_INVALID "invalid $2 format :: $1"
    fi
    if [[ $(echo -n "$1" | head -c 1) =~ [^a-zA-Z0-9_*@] ]]; then
           check_result $E_INVALID "invalid $2 format :: $1"
    fi
    if [[ $(echo -n "$1" | grep -c '\-\-') -gt 0 ]]; then
           check_result $E_INVALID "invalid $2 format :: $1"
    fi
    if [[ $(echo -n "$1" | grep -c '\_\_') -gt 0 ]]; then
           check_result $E_INVALID "invalid $2 format :: $1"
    fi
}

# Database format validator
is_database_format_valid() {
    exclude="[!|@|#|$|^|&|*|(|)|+|=|{|}|:|,|<|>|?|/|\|\"|'|;|%|\`| ]"
    if [[ "$1" =~ $exclude ]] || [ 65 -le ${#1} ]; then
        check_result $E_INVALID "invalid $2 format :: $1"
    fi
}

# Date format validator
is_date_format_valid() {
    if ! [[ "$1" =~ ^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$ ]]; then
        check_result $E_INVALID "invalid date format :: $1"
    fi
}

# Database user validator
is_dbuser_format_valid() {
    exclude="[!|@|#|$|^|&|*|(|)|+|=|{|}|:|,|<|>|?|/|\|\"|'|;|%|\`| ]"
    my_max_dbuser_len=16
    if [ ! -z "$MAX_DBUSER_LEN" ]; then
        my_max_dbuser_len=$MAX_DBUSER_LEN
    fi    
    if [ ${#1} -ge $my_max_dbuser_len ]; then
        check_result $E_INVALID "mysql username can be up to $my_max_dbuser_len characters long"
    fi
    if [[ "$1" =~ $exclude ]]; then
        check_result $E_INVALID "invalid $2 format :: $1"
    fi
}

# DNS record type validator
is_dns_type_format_valid() {
    case "$1" in
        A|AAAA|NS|CNAME|MX|TXT|SRV|DNSKEY|KEY|IPSECKEY|PTR|SPF|TLSA|CAA) ;;
        *) check_result "$E_INVALID" "invalid dns record type" ;;
    esac
}

# DNS record validator
is_dns_record_format_valid() {
    if [ "$rtype" = 'A' ]; then
        is_ip_format_valid "$1"
    fi
    if [ "$rtype" = 'NS' ]; then
        is_domain_format_valid "${1::-1}" 'ns_record'
    fi
    if [ "$rtype" = 'MX' ]; then
        is_domain_format_valid "${1::-1}" 'mx_record'
        is_int_format_valid "$priority" 'priority_record'
    fi

}

# Email format validator
is_email_format_valid() {
    if [[ ! "$1" =~ ^[A-Za-z0-9._%+-]+@[[:alnum:].-]+\.[A-Za-z]{2,63}$ ]] ; then
        check_result $E_INVALID "invalid email format :: $1"
    fi
}

# Firewall action validator
is_fw_action_format_valid() {
    if [ "$1" != "ACCEPT" ] && [ "$1" != 'DROP' ] ; then
        check_result $E_INVALID "invalid action format :: $1"
    fi
}

# Firewall protocol validator
is_fw_protocol_format_valid() {
    if [ "$1" != "ICMP" ] && [ "$1" != 'UDP' ] && [ "$1" != 'TCP' ] ; then
        check_result $E_INVALID "invalid protocol format :: $1"
    fi
}

# Firewall port validator
is_fw_port_format_valid() {
    if [ "${#1}" -eq 1 ]; then
        if ! [[ "$1" =~ [0-9] ]]; then
            check_result $E_INVALID "invalid port format :: $1"
        fi
    else
        if ! [[ "$1" =~ ^[0-9][-|,|:|0-9]{0,30}[0-9]$ ]]
        then
            check_result $E_INVALID "invalid port format :: $1"
        fi
    fi
}

# Integer validator
is_int_format_valid() {
    if ! [[ "$1" =~ ^[0-9]+$ ]] ; then 
        check_result $E_INVALID "invalid $2 format :: $1"
    fi
}

# Interface validator
is_interface_format_valid() {
    netdevices=$(cat /proc/net/dev |grep : |cut -f 1 -d : |tr -d ' ')
    if [ -z $(echo "$netdevices" |grep -x $1) ]; then
        check_result $E_INVALID "invalid interface format :: $1"
    fi
}

# IP status validator
is_ip_status_format_valid() {
    if [ -z "$(echo shared,dedicated | grep -w $1 )" ]; then
        check_result $E_INVALID "invalid status format :: $1"
    fi
}

# Cron validator
is_cron_format_valid() {
    local lower=0 upper=59 item first last number='0*[0-9]{1,2}'
    local part="($number|(\*|$number-$number)(/0*[1-9][0-9]*)?)"
    local -a items
    case $2 in
        hour)  upper=23 ;;
        day)   lower=1 upper=31 ;;
        month) lower=1 upper=12 ;;
        wday)  upper=7 ;;
    esac

    [[ $1 =~ ^$part(,$part)*$ ]] || check_result "$E_INVALID" "invalid $2 format :: $1"
    IFS=, read -r -a items <<< "$1"
    for item in "${items[@]}"; do
        [[ $item == '*'* ]] && continue
        item=${item%%/*}
        first=${item%%-*}
        last=${item##*-}
        if (( 10#$first < lower || 10#$last > upper || 10#$first > 10#$last )); then
            check_result "$E_INVALID" "invalid $2 format :: $1"
        fi
    done
}

# FTP paths are stored in a colon-separated list in a single-quoted field.
is_ftp_path_format_valid() {
    if [[ $1 == *["'\"\\:"]* || $1 == *[[:cntrl:]]* ]]; then
        check_result "$E_INVALID" 'Invalid FTP path'
    fi
}

# Name validator
is_name_format_valid() {
    if ! [[ "$1" =~ ^[[:alnum:]][-|\ |\.|_[:alnum:]]{0,28}[[:alnum:]]$ ]]; then
        check_result $E_INVALID "invalid $2 format :: $1"
    fi
}

# Object validator
is_object_format_valid() {
    if ! [[ "$1" =~ ^[[:alnum:]][-|\.|_[:alnum:]]{0,64}[[:alnum:]]$ ]]; then
        check_result $E_INVALID "invalid $2 format :: $1"
    fi
}

# Password validator
is_password_format_valid() {
    if [ "${#1}" -lt '6' ]; then
        check_result $E_INVALID "invalid password format :: $1"
    fi
}
# Missing function - 
# Before: validate_format_shell 
# After: is_format_valid_shell
is_format_valid_shell() {	
    if [ -z "$(grep -w $1 /etc/shells)" ]; then	
        if [ "$REDIRECT_ERROR_TO_STDERR" -eq 1 ]; then
            echo "Error: shell $1 is not valid" >&2
        else
            echo "Error: shell $1 is not valid"
        fi
        log_event "$E_INVALID" "$EVENT"	
        exit $E_INVALID	
    fi	
}

format_no_quotes() {
    exclude="['|\"]"
    if [[ "$1" =~ $exclude ]]; then
       check_result "$E_INVALID" "Invalid $2 contains qoutes (\" or ') :: $1"
    fi
    is_no_new_line_format "$1"
}

is_no_new_line_format() {
    test=$(echo "$1" | head -n1 );
    if [[ "$test" != "$1" ]]; then
      check_result "$E_INVALID" "invalid value :: $1"
    fi
}

# Format validation controller
is_format_valid() {
    local arg_name arg
    for arg_name in "$@"; do
        if [[ ! $arg_name =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]]; then
            check_result "$E_INVALID" "Invalid argument name [$arg_name]"
        fi
        arg=${!arg_name-}
        case $arg_name in
            min|hour|day|month|wday) is_cron_format_valid "$arg" "$arg_name"; continue ;;
        esac
        if [ -n "$arg" ]; then
            case $arg_name in
                account)        is_user_format_valid "$arg" "$arg_name";;
                action)         is_fw_action_format_valid "$arg";;
                alias)          is_alias_format_valid "$arg" ;;
                aliases)        is_alias_format_valid "$arg" ;;
                antispam)       is_boolean_format_valid "$arg" 'antispam' ;;
                antivirus)      is_boolean_format_valid "$arg" 'antivirus' ;;
                autoreply)      is_autoreply_format_valid "$arg" ;;
                backup)         is_object_format_valid "$arg" 'backup' ;;
                charset)        is_object_format_valid "$arg" "$arg_name" ;;
                charsets)       is_common_format_valid "$arg" 'charsets' ;;
                command)        [[ $arg != *$'\n'* && $arg != *$'\r'* ]] ||
                                    check_result "$E_INVALID" 'Multiline cron command' ;;
                comment)        is_object_format_valid "$arg" 'comment' ;;
                database)       is_database_format_valid "$arg" 'database';;
                dbpass)         is_password_format_valid "$arg" ;;
                dbuser)         is_dbuser_format_valid "$arg" 'dbuser';;
                dkim)           is_boolean_format_valid "$arg" 'dkim' ;;
                dkim_size)      is_int_format_valid "$arg" ;;
                domain)         is_domain_format_valid "$arg" ;;
                dvalue)         is_dns_record_format_valid "$arg";;
                email)          is_email_format_valid "$arg" ;;
                exp)            is_date_format_valid "$arg" ;;
                extentions)     [[ $arg != *[[:cntrl:]]* ]] ||
                                    check_result "$E_INVALID" 'invalid extentions format'
                                is_common_format_valid "$arg" 'extentions' ;;
                fname)          is_name_format_valid "$arg" "first name" ;;
                ftp_password)   is_password_format_valid "$arg" ;;
                ftp_user)       is_user_format_valid "$arg" "$arg_name" ;;
                host)           is_object_format_valid "$arg" "$arg_name" ;;
                id)             is_int_format_valid "$arg" 'id' ;;
                interface)      is_interface_format_valid "$arg" ;;
                ip)             is_ip_format_valid "$arg" ;;
                ip_name)        is_domain_format_valid "$arg" 'IP name';;
                ip_status)      is_ip_status_format_valid "$arg" ;;
                job)            is_int_format_valid "$arg" 'job' ;;
                key)            is_user_format_valid "$arg" "$arg_name" ;;
                lname)          is_name_format_valid "$arg" "last name" ;;
                malias)         is_user_format_valid "$arg" "$arg_name" ;;
                max_db)         is_int_format_valid "$arg" 'max db';;
                nat_ip)         is_ip_format_valid "$arg" ;;
                netmask)        is_ip_format_valid "$arg" 'netmask' ;;
                newid)          is_int_format_valid "$arg" 'id' ;;
                ns1)            is_domain_format_valid "$arg" 'ns1' ;;
                ns2)            is_domain_format_valid "$arg" 'ns2' ;;
                ns3)            is_domain_format_valid "$arg" 'ns3' ;;
                ns4)            is_domain_format_valid "$arg" 'ns4' ;;
                ns5)            is_domain_format_valid "$arg" 'ns5' ;;
                ns6)            is_domain_format_valid "$arg" 'ns6' ;;
                ns7)            is_domain_format_valid "$arg" 'ns7' ;;
                ns8)            is_domain_format_valid "$arg" 'ns8' ;;
                object)         is_name_format_valid "$arg" 'object';;
                package)        is_object_format_valid "$arg" "$arg_name" ;;
                password)       is_password_format_valid "$arg" ;;
                port)           is_int_format_valid "$arg" 'port' ;;
                port_ext)       is_fw_port_format_valid "$arg";;
                protocol)       is_fw_protocol_format_valid "$arg" ;;
                proxy_ext)      is_extention_format_valid "$arg" ;;
                quota)          is_int_format_valid "$arg" 'quota' ;;
                record)         is_common_format_valid "$arg" 'record';;
                restart)        is_boolean_format_valid "$arg" 'restart' ;;
                rtype)          is_dns_type_format_valid "$arg" ;;
                rule)           is_int_format_valid "$arg" "rule id" ;;
                soa)            is_domain_format_valid "$arg" 'SOA' ;;	
                #missing command: is_format_valid_shell
                shell)          is_format_valid_shell "$arg" ;;
                stats_pass)     is_password_format_valid "$arg" ;;
                stats_user)     is_user_format_valid "$arg" "$arg_name" ;;
                template)       is_object_format_valid "$arg" "$arg_name" ;;
                ttl)            is_int_format_valid "$arg" 'ttl';;
                user)           is_user_format_valid "$arg" $arg_name;;
            esac
        fi
    done
}

# Domain argument formatting
format_domain() {
    check_domain_control_characters "$domain"
    if [[ "$domain" = *[![:ascii:]]* ]]; then
        if [[ "$domain" =~ [[:upper:]] ]]; then
            domain=$(echo "$domain" |sed 's/[[:upper:]].*/\L&/')
        fi
    else
        if [[ "$domain" =~ [[:upper:]] ]]; then
            domain=$(echo "$domain" |tr '[:upper:]' '[:lower:]')
        fi
    fi
    if [[ "$domain" =~ ^www\..* ]]; then
        domain=$(echo "$domain" |sed -e "s/^www.//")
    fi
    if [[ "$domain" =~ .*\.$ ]]; then
        domain=$(echo "$domain" |sed -e "s/[.]*$//g")
    fi
    if [[ "$domain" =~ ^\. ]]; then
        domain=$(echo "$domain" |sed -e "s/^[.]*//")
    fi
}

format_domain_idn() {
    if [ -z "$domain_idn" ]; then
        domain_idn=$domain
    fi
    if [[ "$domain_idn" = *[![:ascii:]]* ]]; then
        domain_idn=$(idn -t --quiet -a $domain_idn)
    fi
}

format_aliases() {
    if [ ! -z "$aliases" ] && [ "$aliases" != 'none' ]; then
        [[ $aliases != *[[:cntrl:]]* ]] || check_result "$E_INVALID" 'Invalid web alias'
        aliases=$(printf '%s\n' "$aliases" |tr '[:upper:]' '[:lower:]' |tr ',' '\n')
        aliases=$(echo "$aliases" |sed -e "s/\.$//" |sort -u)
        aliases=$(echo "$aliases" |tr -s '.')
        aliases=$(echo "$aliases" |sed -e "s/[.]*$//g")
        aliases=$(echo "$aliases" |sed -e "s/^[.]*//")
        aliases=$(echo "$aliases" |sed -e "/^$/d")
        aliases=$(echo "$aliases" |tr '\n' ',' |sed -e "s/,$//")
    fi
}


wait_for_backup_if_it_is_not_time_for_backup() {
    # Checking load average
    la=$(cat /proc/loadavg |cut -f 1 -d ' ' |cut -f 1 -d '.')
    # i=0
    while [ "$la" -ge "$BACKUP_LA_LIMIT" ]; do
        if [ "$i_am_in_backup_all_users" -eq 0 ]; then
            echo -e "$(date "+%F %T") Load Average $la"
        else
            echo -e "$(date "+%F %T") Load Average $la" >> $log
        fi
        sleep 60
        # if [ "$i" -ge "15" ]; then
            # la_error="LoadAverage $la is above threshold"
            # echo "$la_error" |$SENDMAIL -s "$subj" $email $notify
            # sed -i "/ $user /d" $VESTA/data/queue/backup.pipe
            # check_result $E_LA "$la_error"
        # fi
        la=$(cat /proc/loadavg |cut -f 1 -d ' ' |cut -f 1 -d '.')
        # (( ++i))
    done

    # block backup if current hour is after 6 AM
    if [ -z "$ALLOW_BACKUP_ANYTIME" ]; then
        WAIT_LOOP_ENTERED=0
        hour=$(date +"%H");
        while [ "$hour" -gt "6" ] || [ "$hour" -lt "1" ]; do
            # if [ "$WAIT_LOOP_ENTERED" -eq 0 ]; then
                # do something when enter sleeping state
                # $BIN/v-restart-web-backend
            # fi
            WAIT_LOOP_ENTERED=1
            current_date_time="`date "+%Y-%m-%d %H:%M:%S"`";
            if [ "$i_am_in_backup_all_users" -eq 0 ]; then
                echo "$current_date_time - wait to backup user $user - current hour is $hour"
            else
                echo "$current_date_time - wait to backup user $user - current hour is $hour" >> $log
            fi
            sleep 300
            hour=$(date +"%H");
        done
    fi
}

alter_web_counter() {
    user=$1
    domain=$2
    USER_DATA=$VESTA/data/users/$user
    
    varc=$3
    vard="\$${varc}"
    counter=$(get_object_value 'web' 'DOMAIN' "$domain" "$vard")
    
    if [ -z "$counter" ]; then
        add_object_key "web" 'DOMAIN' "$domain" "$varc" "TIME"
        counter=0
    fi
    
    ((counter++))
    backup_counter=$counter
    
    update_object_value 'web' 'DOMAIN' "$domain" "$vard" "$counter"
    counter=$backup_counter
    
    echo $counter
}

reset_web_counter() {
    user=$1
    domain=$2
    USER_DATA=$VESTA/data/users/$user
    
    varc=$3
    vard="\$${varc}"

    update_object_value 'web' 'DOMAIN' "$domain" "$vard" "0"
}

get_web_counter() {
    user=$1
    domain=$2
    USER_DATA=$VESTA/data/users/$user
    
    varc=$3
    vard="\$${varc}"
    counter=$(get_object_value 'web' 'DOMAIN' "$domain" "$vard")

    if [ -z "$counter" ]; then
        counter=0
    fi

    echo $counter
}

escape_shell_quote() { 
    local escape_shell_quoted=${1//\'/\'\\\'\'};
    printf "'%s'" "$escape_shell_quoted"
}

replace_php_config_value() {
    if [ ! -z "$4" ]; then
        if [ "$4" = "yes" ] || [ "$4" = "true" ] || [ "$4" = "1" ] || [ $4 -eq 1 ]; then
            echo "=== Replacing $1 to $2 in $3"
        fi
    fi
    sed -i "s|'$1'|'$2'|g" $3
    sed -i "s|\"$1\"|\"$2\"|g" $3
    sed -i "s|=$1$|=$2|g" $3
    sed -i "s|= $1$|= $2|g" $3
}

# Defining password-gen function
vesta_generate_pass() {
    MATRIX='0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'
    LENGTH=32
    if [ $# -gt 0 ] && [ $1 != "" ]; then
        LENGTH=$1
    fi
    while [ ${n:=1} -le $LENGTH ]; do
        PASS="$PASS${MATRIX:$(($RANDOM%${#MATRIX})):1}"
        let n+=1
    done
    echo "$PASS"
}

# Simple chmod wrapper that skips symlink files after glob expand
# Taken from HestiaCP
no_symlink_chmod() {
    local filemode=$1; shift;

    for i in "$@"; do
        [[ -L ${i} ]] && continue

        chmod "${filemode}" "${i}"
    done
}

# Resolve PHP and .env mode overrides from least to most specific.
get_php_chmod() {
    local user_home="/home/$1"
    local mode=600
    local override candidate
    local LC_ALL=C

    if [ "$WEB_SYSTEM" = 'nginx' ]; then
        mode=644
    fi

    for override in /home/php_chmod "$user_home/php_chmod" \
        "$user_home/web/php_chmod" "$user_home/web/$2/php_chmod"; do
        [[ ! -L $override && -f $override ]] || continue

        candidate=$(
            set -o pipefail
            # GNU tar opens without following the final symlink and streams only file data.
            TAR_OPTIONS= tar -c --no-recursion -f - -C "${override%/*}" -- php_chmod 2>/dev/null |
                TAR_OPTIONS= tar -xO -f - -- php_chmod 2>/dev/null |
                {
                    # A NUL or six bytes makes the override invalid, even after a valid prefix.
                    if IFS= read -r -d '' -n 6 candidate; then
                        exit 1
                    fi
                    candidate=${candidate%$'\n'}
                    [[ $candidate =~ ^[0-7]{3,4}$ ]] && printf '%s\n' "$candidate"
                }
        ) || continue

        mode=$candidate
    done

    printf '%s\n' "$mode"
}

# $1 = subject
# $2 = body
send_email_to_admin() {
    email=$(grep CONTACT /usr/local/vesta/data/users/admin/user.conf)
    email=$(echo "$email" | cut -f 2 -d "'")
    if [ -z "$email" ]; then
        if [ ! -z "$NOTIFY_ADMIN_FULL_BACKUP" ]; then
            email=$NOTIFY_ADMIN_FULL_BACKUP
        fi
    fi
    if [ -z "$email" ]; then
        return;
    fi
    echo "$2" | $SENDMAIL -s "$1" "$email" 'yes'
}

translate_service_name() {
    service=$1
    if [ "$service" = "mysql" ]; then
        service="mariadb"
    fi
    if [ "$service" = "spamassassin" ]; then
        service="spamd"
    fi
    echo "$service"
}

check_if_service_exists() {
    if [ $(systemctl list-units --all -t service --full --no-legend | grep -c "$1") -gt 0 ]; then
        echo "1"
    else
        echo "0"
    fi
}

check_if_service_is_running() {
    if [ $(systemctl is-active "$1") = "active" ]; then
        echo "1"
    else
        echo "0"
    fi
}

check_if_service_is_enabled() {
    if [ $(systemctl is-enabled "$1") = "enabled" ]; then
        echo "1"
    else
        echo "0"
    fi
}

check_if_service_exists_with_alternate_name() {
    service_name="$1"
    alternate_service_name=$(translate_service_name "$service_name")
    if [ "$alternate_service_name" == "$service_name" ]; then
        value=$(check_if_service_exists "$alternate_service_name")
        echo "$value"
        return 0;
    else
        value1=$(check_if_service_exists "$service_name")
        value2=$(check_if_service_exists "$alternate_service_name")
        if [ "$value1" == "1" ] || [ "$value2" == "1" ]; then
            echo "1"
        else
            echo "0"
        fi
        return 0;
    fi
}

check_if_service_is_running_with_alternate_name() {
    service_name="$1"
    alternate_service_name=$(translate_service_name "$service_name")
    if [ "$alternate_service_name" == "$service_name" ]; then
        value=$(check_if_service_is_running "$alternate_service_name")
        echo "$value"
        return 0;
    else
        value1=$(check_if_service_is_running "$service_name")
        value2=$(check_if_service_is_running "$alternate_service_name")
        if [ "$value1" == "1" ] || [ "$value2" == "1" ]; then
            echo "1"
        else
            echo "0"
        fi
        return 0;
    fi
}

check_if_service_is_enabled_with_alternate_name() {
    service_name="$1"
    alternate_service_name=$(translate_service_name "$service_name")
    if [ "$alternate_service_name" == "$service_name" ]; then
        value=$(check_if_service_is_enabled "$alternate_service_name")
        echo "$value"
        return 0;
    else
        value1=$(check_if_service_is_enabled "$service_name")
        value2=$(check_if_service_is_enabled "$alternate_service_name")
        if [ "$value1" == "1" ] || [ "$value2" == "1" ]; then
            echo "1"
        else
            echo "0"
        fi
        return 0;
    fi
}

# Read a DNS record, including literal apostrophes from older writers.
parse_dns_record() {
    local rest=$1 key value seen=' ' prefix="^([A-Z]+)='" boundary="^ +[A-Z]+='"
    local tail_fields="SUSPENDED='(yes|no)' +TIME='[0-9:]+' +DATE='[0-9-]+'$"
    local value_with_ttl="^(.*)' +TTL='[0-9]+' +$tail_fields"
    local value_without_ttl="^(.*)' +$tail_fields"
    ID= RECORD= TYPE= PRIORITY= VALUE= SUSPENDED= TIME= DATE= DNS_RECORD_TTL=
    [[ $rest != *[[:cntrl:]]* ]] || return 1
    while [[ -n $rest ]]; do
        [[ $rest =~ $prefix ]] || return 1
        key=${BASH_REMATCH[1]} value=''
        rest=${rest:${#BASH_REMATCH[0]}}
        # The standard record suffix identifies the end of a legacy VALUE.
        if [[ $key == VALUE ]] && { [[ $rest =~ $value_with_ttl ]] || [[ $rest =~ $value_without_ttl ]]; }; then
            value=${BASH_REMATCH[1]}
            rest=${rest:${#value}}
        fi
        while :; do
            [[ $rest == *\'* ]] || return 1
            value+=${rest%%\'*}
            rest=${rest#*\'}
            if [[ -z $rest ]]; then break; fi
            if [[ $rest =~ $boundary ]]; then
                rest=${rest#"${rest%%[! ]*}"}
                break
            fi
            # Older writers allowed a literal apostrophe inside VALUE.
            [[ $key == VALUE ]] || return 1
            value+="'"
        done
        [[ $seen != *" $key "* ]] || return 1
        seen+="$key "
        case $key in
            ID|RECORD|TYPE|PRIORITY|VALUE|SUSPENDED|TIME|DATE) printf -v "$key" '%s' "$value" ;;
            TTL) DNS_RECORD_TTL=$value ;;
            *) return 1 ;;
        esac
    done
    for key in ID RECORD TYPE PRIORITY VALUE SUSPENDED TIME DATE; do
        [[ $seen == *" $key "* ]] || return 1
    done
    [[ $ID =~ ^[0-9]+$ && $PRIORITY =~ ^[0-9]*$ && ( $SUSPENDED == yes || $SUSPENDED == no ) &&
       ( $seen != *' TTL '* || $DNS_RECORD_TTL =~ ^[0-9]+$ ) ]] || return 1
    [[ $RECORD =~ ^[[:alnum:]_@*.-]+$ && $TYPE =~ ^(A|AAAA|NS|CNAME|MX|TXT|SRV|DNSKEY|KEY|IPSECKEY|PTR|SPF|TLSA|CAA)$ &&
       $TIME =~ ^[0-9:]+$ && $DATE =~ ^[0-9-]+$ ]]
}

write_dns_record() {
    printf "ID='%s' RECORD='%s' TYPE='%s' PRIORITY='%s' VALUE='%s' " \
        "$ID" "$RECORD" "$TYPE" "$PRIORITY" "${VALUE//\'/%quote%}" || return 1
    if [[ -n $DNS_RECORD_TTL ]]; then
        printf "TTL='%s' " "$DNS_RECORD_TTL" || return 1
    fi
    printf "SUSPENDED='%s' TIME='%s' DATE='%s'\n" "$SUSPENDED" "$TIME" "$DATE"
}

# Read literal config assignments in order. Double quotes are opt-in.
parse_config_variables() {
    if [[ $1 == --dns-record ]]; then
        parse_dns_record "$2"
        return $?
    fi

    local str="$*" key val part
    local separators='^[[:space:];]+'
    local assignment='^([A-Za-z][[:alnum:]_]*)='
    local plain="^[^[:space:];'\"\\\\]+"
    # Vesta also accepts backslash-escaped quotes inside quoted fields.
    local single_quoted="^'(([^']|\\\\')*)'"
    local double_quoted='^"(([^"]|\\")*)"'

    while [[ -n $str ]]; do
        if [[ $str =~ $separators ]]; then
            str=${str:${#BASH_REMATCH[0]}}
            continue
        fi
        if [[ $str == '#'* ]]; then
            [[ $str == *$'\n'* ]] || break
            str=${str#*$'\n'}
            continue
        fi

        key=
        val=
        if [[ $str =~ $assignment ]]; then
            key=${BASH_REMATCH[1]}
            str=${str:${#BASH_REMATCH[0]}}
        fi

        # Consume a whole word, including quoted text inside it, so that an
        # assignment-looking substring in a value cannot become a new key.
        while [[ -n $str && ! $str =~ $separators ]]; do
            case $str in
                \'*)
                    [[ $str =~ $single_quoted ]] || return 0
                    part=${BASH_REMATCH[0]}
                    val+=${BASH_REMATCH[1]//$'\n'/ }
                    ;;
                \"*)
                    [[ $str =~ $double_quoted ]] || return 0
                    part=${BASH_REMATCH[0]}
                    val+=${BASH_REMATCH[1]//$'\n'/ }
                    [[ -n $PARSE_DOUBLE_QUOTES_VAR ]] || key=
                    ;;
                \\*)
                    part=${str:0:2}
                    [[ $part == $'\\\n' ]] || val+=${part:1}
                    ;;
                *)
                    [[ $str =~ $plain ]] || return 1
                    part=${BASH_REMATCH[0]}
                    val+=$part
                    ;;
            esac
            str=${str:${#part}}
        done

        [[ -n $key ]] || continue
        if ! [[ $key =~ ^[[:alnum:]][_[:alnum:]]{0,64}[[:alnum:]]$ ]]; then
            check_result "$E_INVALID" "Invalid key format [$key]"
        fi
        declare -g "$key=$val"
    done
    return 0
}

# Return OK (0) if domain is unsupended
# Parameters:
# $1 - user
# $2 - domain
return_ok_if_domain_is_unsuspended() {
    spnd=$(grep "DOMAIN='$2'" /usr/local/vesta/data/users/$1/web.conf | grep "SUSPENDED='yes'")
    if [ ! -z "$spnd" ]; then
        return $E_SUSPENDED
    fi
    return $OK
}

# Return OK (0) if user is unsupended
# Parameters:
# $1 - user
return_ok_if_user_is_unsuspended() {
    spnd=$(cat /usr/local/vesta/data/users/$1/user.conf | grep "SUSPENDED='yes'")
    if [ ! -z "$spnd" ]; then
        return $E_SUSPENDED
    fi
    return $OK
}

# Function to recursively list all child PIDs of a given PID
list_child_pids() {
    local parent_pid=$1
    local children
    children=$(pgrep -P $parent_pid)
    for child in $children; do
        echo $child
        list_child_pids $child
    done
}

press_enter_to_continue() {
    read -p "= Press Enter to continue..."
}
