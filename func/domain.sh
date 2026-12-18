#----------------------------------------------------------#
#                        WEB                               #
#----------------------------------------------------------#

# Check each component before using an account-controlled directory as root.
check_web_directory() {
    local directory=$1 component path=
    local -a components
    IFS=/ read -r -a components <<< "${directory#/}"

    for component in "${components[@]}"; do
        path+=/$component
        if [ -L "$path" ]; then
            printf 'Error: refusing symbolic link %s\n' "$path" >&2
            return 1
        fi
    done
}

# Bash 5.0 can report failure for cd -P -e after a successful directory change.
enter_physical_directory() {
    local directory=$1 expected=$2 physical
    cd -P -- "$directory" || return 1
    if ! IFS= read -r -d '' physical < <(realpath -e -z -- .) ||
        [[ "$physical" != "$expected" ]]; then
        printf 'Error: physical directory does not match %s\n' "$expected" >&2
        return 1
    fi
}

enter_web_directory() {
    check_web_directory "$1" && enter_physical_directory "$1" "$1"
}

# Enter one component from a verified parent. Check both the literal link target
# and the physical working directory before operating on the opened directory.
enter_mail_storage_component() {
    local name=$1 hdd_directory=$2 target expected
    case "$name" in ''|.|..|*/*) return 1 ;; esac
    expected="$PWD/$name"

    if IFS= read -r -d '' target < <(readlink -z -- "./$name"); then
        if [[ -z "${ADDITIONAL_HOME_MOUNT_POINT%/}" ||
            ( "$target" != "$hdd_directory" && "$target" != "${3:-$hdd_directory}" ) ]]; then
            printf 'Error: refusing symbolic link %s\n' "$expected" >&2
            return 1
        fi
        expected=$hdd_directory
    fi

    enter_physical_directory "./$name" "$expected"
}

enter_mail_storage_root() {
    local home="${HOMEDIR%/}/$user" hdd_root="${ADDITIONAL_HOME_MOUNT_POINT%/}/$user/mail"
    enter_physical_directory "$home" "$home" &&
        enter_mail_storage_component mail "$hdd_root" "$hdd_root/"
}

enter_mail_domain_directory() {
    enter_mail_storage_root &&
        enter_mail_storage_component "$1" "${ADDITIONAL_HOME_MOUNT_POINT%/}/$user/mail/$1"
}

# The caller must already be inside the verified mail domain directory.
enter_mail_account_directory() {
    enter_mail_storage_component "$2" "${ADDITIONAL_HOME_MOUNT_POINT%/}/$user/mail/$1/$2"
}

# Create storage, or use an existing directory behind an approved HDD link.
# Rebuilds can also reuse an existing local directory.
prepare_mail_storage_directory() (
    local mode=$1 operation=$2 domain=$3 name=$3 hdd_directory="${ADDITIONAL_HOME_MOUNT_POINT%/}/$user/mail/$3"
    if (( $# == 4 )); then
        enter_mail_domain_directory "$domain" || return 1
        name=$4
        hdd_directory+=/$name
    else
        enter_mail_storage_root || return 1
    fi
    case "$name" in ''|.|..|*/*) return 1 ;; esac

    if [[ ! -L "./$name" ]] && { [[ "$operation" == new ]] || [[ ! -d "./$name" ]]; }; then
        umask 077
        mkdir -- "./$name" || return 1
    fi
    enter_mail_storage_component "$name" "$hdd_directory" &&
        chmod "$mode" -- . && chown -h -- "$user:mail" .
)

# Keep GNU tar's read warnings visible while archiving the readable files.
# GNU tar can also finish creating an archive with status 1 when a file changes.
# Handle that status inside sudo so a sudo failure still reaches the caller.
create_backup_tar_as_user() {
    sudo -u "$user" -- bash -c '
        status=0
        tar --ignore-failed-read "$@" || status=$?
        if (( status == 1 )); then
            exit 0
        fi
        exit "$status"
    ' bash "$@"
}

# Archive the contents under the mailbox name without following nested links.
archive_linked_mail_account() (
    local domain=$1 account=$2 prefix=$2
    enter_mail_account_directory "$domain" "$account" || return 1
    prefix=${prefix//\\/\\\\}
    prefix=${prefix//&/\\&}
    prefix=${prefix//#/\\#}
    create_backup_tar_as_user --no-unquote --transform="flags=rh;s#^\\.#$prefix#" -cpf - -- .
)

restore_mail_accounts() (
    local domain=$1 archive=$2 account members member strip_count
    local -a linked=() exclusions=()
    enter_mail_domain_directory "$domain" || return 1
    shopt -s nullglob
    for account in *; do
        [[ -L "./$account" ]] && linked+=("$account")
    done

    if (( ${#linked[@]} > 0 )); then
        set -o pipefail
        members=$(tar --quoting-style=escape -tzf "$archive" | awk -F/ '
            $1 == "." && length($2) { print "./" $2; next }
            length($1) { print $1 }
        ' | sort -u) || return 1

        for account in "${linked[@]}"; do
            if grep -Fxq -- "$account" <<< "$members"; then
                member=$account
                strip_count=1
            elif grep -Fxq -- "./$account" <<< "$members"; then
                member=./$account
                strip_count=2
            else
                continue
            fi
            (
                enter_mail_account_directory "$domain" "$account" &&
                    sudo -u "$user" -- tar --no-unquote -xzpf - --strip-components="$strip_count" -- "$member" < "$archive"
            ) || return 1
            exclusions+=( "--exclude=$account" "--exclude=./$account" )
        done
    fi

    sudo -u "$user" -- bash -c 'chmod u+w . && exec tar -xzpf - "$@"' \
        bash --anchored --no-wildcards "${exclusions[@]}" < "$archive"
)

# Work in a verified stats directory and perform filesystem changes as its owner.
write_web_stats() (
    local directory=$1 script=$2
    shift 2
    enter_web_directory "$directory" || return 1
    sudo -u "$user" -- bash -c '
        exec 9< . && flock -w 10 9 || exit 1
        if [[ ! -w . ]]; then
            chmod u+w . || exit 1
            trap "chmod u-w ." EXIT
        fi
    '"$script" bash "$@"
)

# Use a file descriptor for chmod, since a find result can be replaced before chmod runs.
fix_web_modes() {
    local mode=$1
    shift
    find -P . "$@" ! -perm "$mode" -execdir /usr/bin/perl -MFcntl=:DEFAULT,:mode -MErrno=ELOOP,ENOENT -e '
        my $mode = oct(shift);
        for my $path (@ARGV) {
            my $entry;
            unless (sysopen($entry, $path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)) {
                next if $! == ELOOP || $! == ENOENT;
                die "Cannot open $path: $!\n";
            }
            my $type = (stat($entry))[2] // die "Cannot stat $path: $!\n";
            next unless S_ISREG($type) || S_ISDIR($type);
            chmod($mode, $entry) or die "Cannot chmod $path: $!\n";
        }
    ' "$mode" {} +
}

# Web template check
is_web_template_valid() {
    if [ ! -z "$WEB_SYSTEM" ]; then
        tpl="$WEBTPL/$WEB_SYSTEM/$WEB_BACKEND/$1.tpl"
        stpl="$WEBTPL/$WEB_SYSTEM/$WEB_BACKEND/$1.stpl"
        if [ ! -e "$tpl" ] || [ ! -e "$stpl" ]; then
            check_result $E_NOTEXIST "$1 web template doesn't exist"
        fi
    fi
}

# Proxy template check
is_proxy_template_valid() {
    if [ ! -z "$PROXY_SYSTEM" ]; then
        tpl="$WEBTPL/$PROXY_SYSTEM/$1.tpl"
        stpl="$WEBTPL/$PROXY_SYSTEM/$1.stpl"
        if [ ! -e "$tpl" ] || [ ! -e "$stpl" ]; then
            check_result $E_NOTEXIST "$1 proxy template doesn't exist"
        fi
    fi
}

# Backend template check
is_backend_template_valid() {
    if [ ! -z "$WEB_BACKEND" ]; then
        if [ ! -e "$WEBTPL/$WEB_BACKEND/$1.tpl" ]; then
            check_result $E_NOTEXIST "$1 backend template doesn't exist"
        fi
    fi
}

# Web domain existence check
is_web_domain_new() {
    web=$(grep -F -H "DOMAIN='$1'" $VESTA/data/users/*/web.conf)
    if [ ! -z "$web" ]; then
        if [ "$type" == 'web' ]; then
            check_result $E_EXISTS "Web domain $1 exist"
        fi
        web_user=$(echo "$web" |cut -f 7 -d /)
        if [ "$web_user" != "$user" ]; then
            check_result $E_EXISTS "Web domain $1 exist"
        fi
    fi
}

# Web alias existence check
is_web_alias_new() {
    web_alias=$(grep -wH "$1" $VESTA/data/users/*/web.conf)
    if [ ! -z "$web_alias" ]; then
        a1=$(echo "$web_alias" |grep -F "'$1'" |cut -f 7 -d /)
        if [ ! -z "$a1" ] && [ "$2" == "web"  ]; then
            check_result $E_EXISTS "Web alias $1 exists"
        fi
        if [ ! -z "$a1" ] && [ "$a1" != "$user" ]; then
            check_result $E_EXISTS "Web alias $1 exists"
        fi
        a2=$(echo "$web_alias" |grep -F "'$1," |cut -f 7 -d /)
        if [ ! -z "$a2" ] && [ "$2" == "web"  ]; then
            check_result $E_EXISTS "Web alias $1 exists"
        fi
        if [ ! -z "$a2" ] && [ "$a2" != "$user" ]; then
            check_result $E_EXISTS "Web alias $1 exists"
        fi
        a3=$(echo "$web_alias" |grep -F ",$1," |cut -f 7 -d /)
        if [ ! -z "$a3" ] && [ "$2" == "web"  ]; then
            check_result $E_EXISTS "Web alias $1 exists"
        fi
        if [ ! -z "$a3" ] && [ "$a3" != "$user" ]; then
            check_result $E_EXISTS "Web alias $1 exists"
        fi
        a4=$(echo "$web_alias" |grep -F ",$1'" |cut -f 7 -d /)
        if [ ! -z "$a4" ] && [ "$2" == "web"  ]; then
            check_result $E_EXISTS "Web alias $1 exists"
        fi
        if [ ! -z "$a4" ] && [ "$a4" != "$user" ]; then
            check_result $E_EXISTS "Web alias $1 exists"
        fi
    fi
}

# Prepare web backend
prepare_web_backend() {
    pool=$(find -L /etc/php* -type d \( -name "pool.d" -o -name "*fpm.d" \))
    if [ ! -e "$pool" ]; then
        check_result $E_NOTEXIST "php-fpm pool doesn't exist"
    fi

    backend_type="$domain"
    if [ "$WEB_BACKEND_POOL" = 'user' ]; then
        backend_type="$user"
    fi
    if [ -e "$pool/$backend_type.conf" ]; then
        backend_lsnr=$(grep "listen =" $pool/$backend_type.conf)
        backend_lsnr=$(echo "$backend_lsnr" |cut -f 2 -d = |sed "s/ //")
        if [ ! -z "$(echo $backend_lsnr |grep /)" ]; then
            backend_lsnr="unix:$backend_lsnr"
        fi
    fi
}

# Prepare web aliases
prepare_web_aliases() {
    i=1
    for tmp_alias in ${1//,/ }; do
        tmp_alias_idn="$tmp_alias"
        if [[ "$tmp_alias" = *[![:ascii:]]* ]]; then
            tmp_alias_idn=$(idn -t --quiet -a $tmp_alias)
        fi
        if [[ $i -eq 1 ]]; then
            aliases="$tmp_alias"
            aliases_idn="$tmp_alias_idn"
            alias_string="ServerAlias $tmp_alias_idn"
        else
            aliases="$aliases,$tmp_alias"
            aliases_idn="$aliases_idn,$tmp_alias_idn"
            if (( $i % 100 == 0 )); then
                alias_string="$alias_string\n    ServerAlias $tmp_alias_idn"
            else
                alias_string="$alias_string $tmp_alias_idn"
            fi
        fi
        alias_number=$i
        ((i++))
    done
}

# Update web domain values
prepare_web_domain_values() {
    if [[ "$domain" = *[![:ascii:]]* ]]; then
        domain_idn=$(idn -t --quiet -a $domain)
    else
        domain_idn=$domain
    fi
    group="$user"
    email="info@$domain"
    docroot="$HOMEDIR/$user/web/$domain/public_html"
    sdocroot="$docroot"
    if [ "$SSL_HOME" = 'single' ]; then
        sdocroot="$HOMEDIR/$user/web/$domain/public_shtml" ;
    fi

    if [ ! -z "$WEB_BACKEND" ]; then
        prepare_web_backend
    fi

    server_alias=''
    alias_string=''
    aliases_idn=''
    prepare_web_aliases $ALIAS

    ssl_crt="$HOMEDIR/$user/conf/web/ssl.$domain.crt"
    ssl_key="$HOMEDIR/$user/conf/web/ssl.$domain.key"
    ssl_pem="$HOMEDIR/$user/conf/web/ssl.$domain.pem"
    ssl_ca="$HOMEDIR/$user/conf/web/ssl.$domain.ca"
    if [ ! -e "$USER_DATA/ssl/$domain.ca" ]; then
        ssl_ca_str='#'
    fi
    if [ "$SUSPENDED" = 'yes' ]; then
        docroot="$VESTA/data/templates/web/suspend"
        sdocroot="$VESTA/data/templates/web/suspend"
    fi
}

# Add web config
add_web_config() {
    conf="$HOMEDIR/$user/conf/web/$domain.$1.conf"
    if [[ "$2" =~ stpl$ ]]; then
        conf="$HOMEDIR/$user/conf/web/$domain.$1.ssl.conf"
    fi

    domain_idn=$domain
    format_domain_idn

    # Rebuilds can also supply extension lists from existing records.
    local proxy_extensions=${PROXY_EXT//,/|}
    proxy_extensions=${proxy_extensions//\\/\\\\}
    proxy_extensions=${proxy_extensions//\//\\/}
    proxy_extensions=${proxy_extensions//&/'\&'}
    proxy_extensions=${proxy_extensions//$'\n'/$'\\\n'}

    cat $WEBTPL/$1/$WEB_BACKEND/$2 | \
        sed -e "s|%ip%|$local_ip|g" \
            -e "s|%domain%|$domain|g" \
            -e "s|%domain_idn%|$domain_idn|g" \
            -e "s|%alias%|${aliases//,/ }|g" \
            -e "s|%alias_idn%|${aliases_idn//,/ }|g" \
            -e "s|%alias_string%|$alias_string|g" \
            -e "s|%email%|info@$domain|g" \
            -e "s|%web_system%|$WEB_SYSTEM|g" \
            -e "s|%web_port%|$WEB_PORT|g" \
            -e "s|%web_ssl_port%|$WEB_SSL_PORT|g" \
            -e "s|%backend_lsnr%|$backend_lsnr|g" \
            -e "s|%rgroups%|$WEB_RGROUPS|g" \
            -e "s|%proxy_system%|$PROXY_SYSTEM|g" \
            -e "s|%proxy_port%|$PROXY_PORT|g" \
            -e "s|%proxy_ssl_port%|$PROXY_SSL_PORT|g" \
            -e "s/%proxy_extentions%/$proxy_extensions/g" \
            -e "s|%user%|$user|g" \
            -e "s|%group%|$user|g" \
            -e "s|%home%|$HOMEDIR|g" \
            -e "s|%docroot%|$docroot|g" \
            -e "s|%sdocroot%|$sdocroot|g" \
            -e "s|%ssl_crt%|$ssl_crt|g" \
            -e "s|%ssl_key%|$ssl_key|g" \
            -e "s|%ssl_pem%|$ssl_pem|g" \
            -e "s|%ssl_ca_str%|$ssl_ca_str|g" \
            -e "s|%ssl_ca%|$ssl_ca|g" \
    > $conf

    chown root:$user $conf
    chmod 640 $conf

    if [ -z "$(grep "$conf" /etc/$1/conf.d/vesta.conf)" ]; then
        if [ "$1" != 'nginx' ]; then
            echo "Include $conf" >> /etc/$1/conf.d/vesta.conf
        else
            echo "include $conf;" >> /etc/$1/conf.d/vesta.conf
        fi
    fi

    # Check if /usr/local/vesta/conf/vesta.conf is loaded
    if [ -z "$CRON_SYSTEM" ]; then
        source /usr/local/vesta/conf/vesta.conf
    fi
    # Execute VESTA_WEB_CONF_CHANGE_TRIGGER if it is set
    if [ ! -z "$VESTA_WEB_CONF_CHANGE_TRIGGER" ]; then
        eval "$VESTA_WEB_CONF_CHANGE_TRIGGER $user $domain $1 'add'"
    fi

    # Delete the pool.d config file of the previously selected PHP FPM version
    if [[ "$template" == "PHP-FPM-"* ]]; then
        get_fpm_paths_from_template "$domain" "$web_system" "$template"
        delete_pool_d_config_file_except "$domain" "$fpm_original_path"
    fi

    trigger="${2/%.tpl/.sh}"
    if [[ "$2" =~ stpl$ ]]; then
        trigger="${2/%.stpl/.sh}"
    fi

    if [ -x "$WEBTPL/$1/$WEB_BACKEND/$trigger" ]; then
        $WEBTPL/$1/$WEB_BACKEND/$trigger \
            $user $domain $local_ip $HOMEDIR \
            $HOMEDIR/$user/web/$domain/public_html
    fi

    if [[ "$2" =~ ^PHP-FPM ]]; then
        ensure_poold_folders_not_empty

        # Fix group=www-data in pool.d config file if domain is the same as hostname
        local hostname=$(hostname)
        if [ "$domain" = "$hostname" ]; then
            fix_group_ownership_for_pool_d_config_file "$user" "$domain" "$1" "$2"
        fi
    fi
}

fix_group_ownership_for_pool_d_config_file() {
    local user=$1
    local domain=$2
    local web_system=$3
    local template=$4

    if [[ "$template" == "PHP-FPM-"* ]]; then
        get_fpm_paths_from_template "$domain" "$web_system" "$template"
        if [ ! -z "$fpm_original_path" ] && [ -f "$fpm_original_path" ]; then
            sed -i "/^group =/c\group = www-data" $fpm_original_path
            if [ $fpm_ioncube -eq 0 ]; then
                systemctl reset-failed php$fpm_ver-fpm
                systemctl restart php$fpm_ver-fpm
            fi
            if [ $fpm_ioncube -eq 1 ]; then
                systemctl reset-failed php$fpm_ver-fpm-ioncube
                systemctl restart php$fpm_ver-fpm-ioncube
            fi
        fi
    fi
}

get_fpm_paths_from_template() {
    local domain=$1
    local web_system=$2
    local template=$3
    
    if [[ $template == "PHP-FPM-"* ]]; then
        fpm_tpl_ver=${template:8:2}
        fpm_ver="${template:8:1}.${template:9:1}"
        fpm_folder="$fpm_ver/fpm/pool.d"
        fpm_path="$fpm_ver/fpm/pool.d/$domain.conf"
        fpm_ioncube=0;
        if [[ $template == *"-ioncube" ]]; then
            fpm_ioncube=1;
            fpm_folder="$fpm_ver/fpm/pool.d-ioncube"
            fpm_path="$fpm_ver/fpm/pool.d-ioncube/$domain.conf"
        fi
        fpm_original_path="/etc/php/$fpm_path"
    fi
}

# Get config top and bottom line number
get_web_config_lines() {
    tpl_lines=$(egrep -ni "name %domain_idn%" $1 |grep -w %domain_idn%)
    tpl_lines=$(echo "$tpl_lines" |cut -f 1 -d :)
    tpl_last_line=$(wc -l $1 |cut -f 1 -d ' ')
    if [ -z "$tpl_lines" ]; then
        check_result $E_PARSING "can't parse template $1"
    fi

    domain_idn=$domain
    format_domain_idn
    vhost_lines=$(grep -niF "name $domain_idn" $2)
    vhost_lines=$(echo "$vhost_lines" |egrep "$domain_idn($| |;)") #"
    vhost_lines=$(echo "$vhost_lines" |cut -f 1 -d :)
    if [ -z "$vhost_lines" ]; then
        check_result $E_PARSING "can't parse config $2"
    fi

    top_line=$((vhost_lines + 1 - tpl_lines))
    bottom_line=$((top_line - 1 + tpl_last_line))
    multi=$(sed -n "$top_line,$bottom_line p" $2 |grep ServerAlias |wc -l)
    if [ "$multi" -ge 2 ]; then
        bottom_line=$((bottom_line + multi -1))
    fi
}

# Replace web config
replace_web_config() {
    conf="$HOMEDIR/$user/conf/web/$domain.$1.conf"
    if [[ "$2" =~ stpl$ ]]; then
        conf="$HOMEDIR/$user/conf/web/$domain.$1.ssl.conf"
    fi

    if [ -e "$conf" ]; then
        sed -i  "s|$old|$new|g" $conf
    else
        # fallback to old style configs
        conf="$HOMEDIR/$user/conf/web/$1.conf"
        if [[ "$2" =~ stpl$ ]]; then
            conf="$HOMEDIR/$user/conf/web/s$1.conf"
        fi
        get_web_config_lines $WEBTPL/$1/$WEB_BACKEND/$2 $conf
        sed -i  "$top_line,$bottom_line s|$old|$new|g" $conf
    fi
}

# Delete web configuration
del_web_config() {
    conf="$HOMEDIR/$user/conf/web/$domain.$1.conf"
    if [[ "$2" =~ stpl$ ]]; then
        conf="$HOMEDIR/$user/conf/web/$domain.$1.ssl.conf"
    fi

    if [ -e "$conf" ]; then
        sed -i "\|$conf|d" /etc/$1/conf.d/vesta.conf
        rm -f $conf
    else
        # fallback to old style configs
        conf="$HOMEDIR/$user/conf/web/$1.conf"
        if [[ "$2" =~ stpl$ ]]; then
            conf="$HOMEDIR/$user/conf/web/s$1.conf"
        fi
        if [ -e "$conf" ]; then
            get_web_config_lines $WEBTPL/$1/$WEB_BACKEND/$2 $conf
            sed -i "$top_line,$bottom_line d" $conf
        fi
    fi
    # clean-up for both config styles if there is no more domains
    web_domain=$(grep DOMAIN $USER_DATA/web.conf |wc -l)
    if [ "$web_domain" -eq '0' ]; then
        sed -i "/.*\/$user\/conf\/web\//d" /etc/$1/conf.d/vesta.conf
        if [ -f "$conf" ]; then
            rm -f $conf
        fi
    fi

    # Check if /usr/local/vesta/conf/vesta.conf is loaded
    if [ -z "$CRON_SYSTEM" ]; then
        source /usr/local/vesta/conf/vesta.conf
    fi
    # Execute VESTA_WEB_CONF_CHANGE_TRIGGER if it is set
    if [ ! -z "$VESTA_WEB_CONF_CHANGE_TRIGGER" ]; then
        eval "$VESTA_WEB_CONF_CHANGE_TRIGGER $user $domain $1 'delete'"
    fi
}

# SSL certificate verification
is_web_domain_cert_valid() {
    if [ ! -e "$ssl_dir/$domain.crt" ]; then
        check_result $E_NOTEXIST "$ssl_dir/$domain.crt not found"
    fi

    if [ ! -e "$ssl_dir/$domain.key" ]; then
        check_result $E_NOTEXIST "$ssl_dir/$domain.key not found"
    fi

    crt_vrf=$(openssl verify $ssl_dir/$domain.crt 2>&1)
    if [ ! -z "$(echo $crt_vrf |grep 'unable to load')" ]; then
        check_result $E_INVALID "SSL Certificate is not valid"
    fi

    if [ ! -z "$(echo $crt_vrf |grep 'unable to get local issuer')" ]; then
        if [ ! -e "$ssl_dir/$domain.ca" ]; then
            check_result $E_NOTEXIST "Certificate Authority not found"
        fi
    fi

    if [ -e "$ssl_dir/$domain.ca" ]; then
        s1=$(openssl x509 -text -in $ssl_dir/$domain.crt 2>/dev/null)
        s1=$(echo "$s1" |grep Issuer  |awk -F = '{print $6}' |head -n1)
        s2=$(openssl x509 -text -in $ssl_dir/$domain.ca 2>/dev/null)
        s2=$(echo "$s2" |grep Subject  |awk -F = '{print $6}' |head -n1)
        if [ "$s1" != "$s2" ]; then
            check_result $E_NOTEXIST "SSL intermediate chain is not valid"
        fi
    fi

    key_vrf=$(grep 'PRIVATE KEY' $ssl_dir/$domain.key |wc -l)
    if [ "$key_vrf" -ne 2 ]; then
        check_result $E_INVALID "SSL Key is not valid"
    fi
    if [ ! -z "$(grep 'ENCRYPTED' $ssl_dir/$domain.key)" ]; then
        check_result $E_FORBIDEN "SSL Key is protected (remove pass_phrase)"
    fi

    openssl s_server -port 654321 -quiet -cert $ssl_dir/$domain.crt \
        -key $ssl_dir/$domain.key >> /dev/null 2>&1 &
    pid=$!
    sleep 0.5
    disown &> /dev/null
    kill $pid &> /dev/null
    check_result $? "ssl certificate key pair is not valid" $E_INVALID
}


#----------------------------------------------------------#
#                        DNS                               #
#----------------------------------------------------------#

# DNS template check
is_dns_template_valid() {
    if [ ! -e "$DNSTPL/$1.tpl" ]; then
        check_result $E_NOTEXIST "$1 dns template doesn't exist"
    fi
}

# DNS domain existence check
is_dns_domain_new() {
    dns=$(ls $VESTA/data/users/*/dns/$1.conf 2>/dev/null)
    if [ ! -z "$dns" ]; then
        if [ "$2" == 'dns' ]; then
            check_result $E_EXISTS "DNS domain $1 exists"
        fi
        dns_user=$(echo "$dns" |cut -f 7 -d /)
        if [ "$dns_user" != "$user" ]; then
            check_result $E_EXISTS "DNS domain $1 exists"
        fi
    fi
}

# Only these fields belong to dns.conf. Older replicas wrote SERIAL unquoted.
dns_domain_field() {
    case "$1" in DOMAIN|IP|TPL|TTL|EXP|SOA|SERIAL|SRC|RECORDS|SUSPENDED|TIME|DATE) return 0 ;; *) return 1 ;; esac
}

parse_dns_domain() {
    local rest=$1 key value seen=' ' pair="^([A-Z]+)='([^']*)'( +|$)" serial='^SERIAL=([0-9]+)( +|$)'
    DOMAIN= IP= TPL= TTL= EXP= SOA= SERIAL= SRC= RECORDS= SUSPENDED= TIME= DATE=
    while [[ -n $rest ]]; do
        if [[ $rest =~ $pair ]]; then
            key=${BASH_REMATCH[1]} value=${BASH_REMATCH[2]}
        elif [[ $rest =~ $serial ]]; then
            key=SERIAL value=${BASH_REMATCH[1]}
        else
            return 1
        fi
        rest=${rest:${#BASH_REMATCH[0]}}
        dns_domain_field "$key" && [[ $seen != *" $key "* ]] || return 1
        seen+="$key "
        [[ $value != *[![:alnum:]_.:@-]* ]] || return 1
        printf -v "$key" '%s' "$value"
    done
    [[ -n $DOMAIN && $DOMAIN != .* && -n $SOA && $TTL =~ ^[0-9]+$ &&
       ( -z $SERIAL || $SERIAL =~ ^[0-9]+$ ) && ( -z $RECORDS || $RECORDS =~ ^[0-9]+$ ) &&
       ( $SUSPENDED == yes || $SUSPENDED == no ) ]]
}

# Write only validated fields. Encode literal apostrophes as panel writers do.
restore_dns_records() {
    local line ID RECORD TYPE PRIORITY VALUE SUSPENDED TIME DATE DNS_RECORD_TTL
    while IFS= read -r line || [[ -n $line ]]; do
        parse_dns_record "$line" || return 1
        write_dns_record || return 1
    done
}

# Update domain zone
update_domain_zone() {
    domain_param=$(grep "DOMAIN='$domain'" $USER_DATA/dns.conf)
    parse_config_variables "$domain_param"
    SOA=$(idn --quiet -a -t "$SOA")
    if [ -z "$SERIAL" ]; then
        SERIAL=$(date +'%Y%m%d01')
    fi
    if [[ "$domain" = *[![:ascii:]]* ]]; then
        domain_idn=$(idn -t --quiet -a $domain)
    else
        domain_idn=$domain
    fi
    zn_conf="$HOMEDIR/$user/conf/dns/$domain.db"
    echo "\$TTL $TTL
@    IN    SOA    $SOA.    root.$domain_idn. (
                                            $SERIAL
                                            7200
                                            3600
                                            1209600
                                            180 )
" > $zn_conf
    local domain_ttl=$TTL DNS_RECORD_TTL
    while IFS= read -r line || [[ -n $line ]]; do
        parse_dns_record "$line" || check_result "$E_PARSING" "Invalid DNS record"
        TTL=${DNS_RECORD_TTL:-$domain_ttl}

        RECORD=$(idn --quiet -a -t "$RECORD")
        if [ "$TYPE" = 'CNAME' ] || [ "$TYPE" = 'MX' ]; then
            VALUE=$(idn --quiet -a -t "$VALUE")
        fi

        # Split long TXT entries into 255 chunks
        if [ "$TYPE" = 'TXT' ]; then
            txtlength=${#VALUE}
            if [ $txtlength -gt 255 ]; then
                already_chunked=0
                if [[ $VALUE == *"\" \""* ]] || [[ $VALUE == *"\"\""* ]]; then
                    already_chunked=1
                fi
                if [ $already_chunked -eq 0 ]; then
                    if [[ ${VALUE:0:1} = '"' ]]; then
                        txtlength=$(( $txtlength - 2 ))
                        VALUE=${VALUE:1:txtlength}
                    fi
                    VALUE=$(echo $VALUE | fold -w 255 | xargs -I '$' echo -n '"$"')
                fi
            fi
        fi

        if [ "$SUSPENDED" != 'yes' ]; then
            printf '%s\t%s\tIN\t%s\t%s\t%s\n' "$RECORD" "$TTL" "$TYPE" "$PRIORITY" "${VALUE//%quote%/\'}" >> "$zn_conf"
        fi
    done < $USER_DATA/dns/$domain.conf
}

# Update zone serial
update_domain_serial() {
    zn_conf="$HOMEDIR/$user/conf/dns/$domain.db"
    if [ -e $zn_conf ]; then
        zn_serial=$(head $zn_conf |grep 'SOA' -A1 |tail -n 1 |sed "s/ //g")
        s_date=$(echo ${zn_serial:0:8})
        c_date=$(date +'%Y%m%d')
        if [ "$s_date" == "$c_date" ]; then
            cur_value=$(echo ${zn_serial:8} )
            new_value=$(expr $cur_value + 1 )
            len_value=$(expr length $new_value)
            if [ 1 -eq "$len_value" ]; then
                new_value='0'$new_value
            fi
            serial="$c_date""$new_value"
        else
            serial="$(date +'%Y%m%d01')"
        fi
    else
        serial="$(date +'%Y%m%d01')"
    fi
    add_object_key "dns" 'DOMAIN' "$domain" 'SERIAL' 'RECORDS'
    update_object_value 'dns' 'DOMAIN' "$domain" '$SERIAL' "$serial"
}

# Get next DNS record ID
get_next_dnsrecord(){
    if [ -z "$id" ]; then
        curr_str=$(grep "ID=" $USER_DATA/dns/$domain.conf | cut -f 2 -d \' |\
            sort -n|tail -n1)
        id="$((curr_str +1))"
    fi
}

# Sort DNS records
sort_dns_records() {
    conf="$USER_DATA/dns/$domain.conf"
    cat $conf |sort -n -k 2 -t \' >$conf.tmp
    mv -f $conf.tmp $conf
}

# Replace one record after the complete sorted file has been written.
replace_dns_record() {
    local conf="$USER_DATA/dns/$domain.conf" tmp
    tmp=$(mktemp "$conf.XXXXXX") || return 1
    if (
        set -o pipefail
        { awk -v prefix="ID='$ID'" 'index($0, prefix) != 1' "$conf" && write_dns_record; } |
            sort -n -k 2 -t \' > "$tmp"
    ) && chmod --reference="$conf" "$tmp" && mv -f -- "$tmp" "$conf"; then
        return 0
    fi
    rm -f -- "$tmp"
    return 1
}

# Check if this is a last record
is_dns_record_critical() {
    str=$(grep "^ID='$id'" "$USER_DATA/dns/$domain.conf")
    parse_config_variables --dns-record "$str" || check_result "$E_PARSING" "Invalid DNS record"
    if [ "$TYPE" = 'A' ] || [ "$TYPE" = 'NS' ]; then
        records=$(grep "TYPE='$TYPE'" $USER_DATA/dns/$domain.conf| wc -l)
        if [ $records -le 1 ]; then
            echo "Error: at least one $TYPE record should remain active"
            log_event "$E_INVALID" "$ARGUMENTS"
            exit $E_INVALID
        fi
    fi
}

# Check if dns record is valid
is_dns_fqnd() {
    t=$1
    r=$2
    fqdn_type=$(echo $t | grep "NS\|CNAME\|MX\|PTR\|SRV")
    tree_length=3
    if [ $t = 'CNAME' ]; then
        tree_length=2
    fi

    if [ ! -z "$fqdn_type" ]; then
        dots=$(echo $dvalue | grep -o "\." | wc -l)
        if [ "$dots" -lt "$tree_length" ]; then
            r=$(echo $r|sed -e "s/\.$//")
            msg="$t record $r should be a fully qualified domain name (FQDN)"
            echo "Error: $msg"
            log_event "$E_INVALID" "$ARGUMENTS"
            exit $E_INVALID
        fi
    fi
}

# Validate nameserver
is_dns_nameserver_valid() {
    d=$1
    t=$2
    r=$3
    if [ "$t" = 'NS' ]; then
        remote=$(echo $r |grep ".$domain.$")
        if [ ! -z "$remote" ]; then
            zone=$USER_DATA/dns/$d.conf
            a_record=$(echo $r |cut -f 1 -d '.')
            n_record=$(grep "RECORD='$a_record'" $zone| grep "TYPE='A'")
            if [ -z "$n_record" ]; then
                check_result $E_NOTEXIST "IN A $a_record.$d does not exist"
            fi
        fi
    fi
}



#----------------------------------------------------------#
#                       MAIL                               #
#----------------------------------------------------------#

# Mail domain existence check
is_mail_domain_new() {
    mail=$(ls $VESTA/data/users/*/mail/$1.conf 2>/dev/null)
    if [ ! -z "$mail" ]; then
        if [ "$2" == 'mail' ]; then
            check_result $E_EXISTS "Mail domain $1 exists"
        fi
        mail_user=$(echo "$mail" |cut -f 7 -d /)
        if [ "$mail_user" != "$user" ]; then
            check_result $E_EXISTS "Mail domain $1 exists"
        fi
    fi
}

# Select the destination's format before creating storage or clearing a domain.
get_mail_account_release() {
    mail_account_release=$("$BIN/v-get-debian-version") &&
        [[ $mail_account_release =~ ^[0-9]+$ ]]
}

# Append both records on creation/rebuild. An update on Debian 13+ also
# repairs an old or missing accounts row, e.g. after a suspended rebuild.
write_mail_account_records() {
    local operation=$1 hash=$2 quota=$3
    local directory="$HOMEDIR/$user/conf/mail/$domain" home="$HOMEDIR/$user"
    local extra='' account_pattern=${account//./[.]}
    if [[ -z $quota || $quota == unlimited ]]; then
        quota=0
    fi
    if (( mail_account_release >= 13 )); then
        [[ -n $domain_idn ]] || return 1
        home+="/mail/$domain_idn/$account"
        extra=":userdb_quota_storage_size=${quota}M"
    fi

    local account_row="$account:$account:$user:mail:$home"
    if [[ $operation == update ]]; then
        sed -i "/^$account_pattern:/d" "$directory/passwd" || return 1
    fi
    printf '%s\n' "$account:$hash:$user:mail::$home:$quota$extra" >> "$directory/passwd" || return 1
    if [[ $operation == update ]]; then
        if (( mail_account_release < 13 )) || grep -Fxq -- "$account_row" "$directory/accounts"; then
            return 0
        fi
        sed -i "/^$account_pattern:/d" "$directory/accounts" || return 1
    fi
    printf '%s\n' "$account_row" >> "$directory/accounts"
}

update_mail_account_records() {
    local mail_account_release
    get_mail_account_release || check_result "$E_PARSING" "Cannot determine Debian version"
    write_mail_account_records update "$1" "$2" ||
        check_result "$E_DISK" "Cannot write mail records for $account@$domain"
}

# Checking mail account existance
is_mail_new() {
    check_acc=$(grep "ACCOUNT='$1'" $USER_DATA/mail/$domain.conf)
    if [ ! -z "$check_acc" ]; then
        check_result $E_EXISTS "mail account $1 is already exists"
    fi
    check_als=$(awk -F "ALIAS='" '{print $2}' $USER_DATA/mail/$domain.conf )
    check_als=$(echo "$check_als" | cut -f 1 -d "'" | grep -w $1)
    if [ ! -z "$check_als" ]; then
        check_result $E_EXISTS "mail alias $1 is already exists"
    fi
}


#----------------------------------------------------------#
#                        CMN                               #
#----------------------------------------------------------#

# Checking domain existance
is_domain_new() {
    type=$1
    for object in ${2//,/ }; do
        if [ ! -z "$WEB_SYSTEM" ]; then
            is_web_domain_new $object $type
            is_web_alias_new $object $type
        fi
        if [ ! -z "$DNS_SYSTEM" ]; then
            is_dns_domain_new $object $type
        fi
        if [ ! -z "$MAIL_SYSTEM" ]; then
            is_mail_domain_new $object $type
        fi
    done
}

# Get domain variables
get_domain_values() {
    parse_config_variables "$(grep -F -- "DOMAIN='$domain'" "$USER_DATA/$1.conf")"
}

# Resolve the path before writing it to both passwd and web.conf.
resolve_web_ftp_path() {
    local web_root="$HOMEDIR/$user/web/$domain"
    is_ftp_path_format_valid "$1"
    if ! IFS= read -r -d '' ftp_path_a < <(readlink -fz -- "$web_root/$1") ||
        [[ $ftp_path_a != "$web_root" && $ftp_path_a != "$web_root/"* ]]; then
        check_result "$E_INVALID" 'FTP path must be inside the web domain'
    fi
    ftp_path_r=${ftp_path_a#"$web_root"}
    is_ftp_path_format_valid "$ftp_path_r"
}

# Ensure that pool.d folders are not empty
ensure_poold_folders_not_empty () {
    local D='';
    local BD='';
    local POOLD='';
    local ls='';
    
    for D in /etc/php/*; do
        if [ -d "${D}" ]; then
            BD=$(basename ${D})
            POOLD="${D}/fpm/pool.d"
            if [ -d "$POOLD" ]; then
                # echo $POOLD
                # service_to_check="php${BD}-fpm"
                # service_exists=$(check_if_service_exists $service_to_check)
                # if [ $service_exists -eq 1 ]; then
                    # echo "$BD = $service_to_check = $POOLD = $service_exists"
                    ls=$(ls $POOLD | grep -c '.conf')
                    if [ $ls -eq 0 ]; then
                        # echo "$BD = $POOLD = $ls"
                        if [ -f "/usr/local/vesta/src/deb/for-download/tools/default-pool.d/$BD/www.conf" ] && [ ! -f "/etc/php/$BD/fpm/pool.d/www.conf" ]; then
                            cp /usr/local/vesta/src/deb/for-download/tools/default-pool.d/$BD/www.conf /etc/php/$BD/fpm/pool.d/www.conf
                        fi
                    fi
                # fi
            fi
        fi
    done
}

# Delete the pool.d config file of the previously selected PHP FPM version
delete_pool_d_config_file_except() {
    local domain=$1
    local except=$2
    local D='';
    local BD='';
    local POOLD='';
    local file='';
    local service_name='';
    for D in /etc/php/*; do
        if [ -d "${D}" ]; then
            BD=$(basename ${D})
            POOLD="${D}/fpm/pool.d"
            if [ -d "$POOLD" ]; then
                file="/etc/php/$BD/fpm/pool.d/$domain.conf"
                if [ -f "$file" ] && [ "$file" != "$except" ]; then
                    rm $file
                    ensure_poold_folders_not_empty
                    service_name="php${BD}-fpm"
                    systemctl reset-failed $service_name
                    systemctl restart $service_name
                fi
            fi
            POOLD="${D}/fpm/pool.d-ioncube"
            if [ -d "$POOLD" ]; then
                file="/etc/php/$BD/fpm/pool.d-ioncube/$domain.conf"
                if [ -f "$file" ] && [ "$file" != "$except" ]; then
                    rm $file
                    ensure_poold_folders_not_empty
                    service_name="php${BD}-fpm-ioncube"
                    systemctl reset-failed $service_name
                    systemctl restart $service_name
                fi
            fi
        fi
    done
}
