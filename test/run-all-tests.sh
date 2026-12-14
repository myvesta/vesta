#!/bin/bash

if [ $# -gt 0 ]; then
    username=$1
fi

if [ $# -gt 1 ]; then
    domain=$2
fi

if [ $# -gt 2 ]; then
    new_password=$3
fi

if [ $# -gt 3 ]; then
    ssl_mode=$4
fi

source /usr/local/vesta/func/main.sh || exit $?

cd /usr/local/vesta/test

bash test-user.sh "$username" "$domain" "$new_password" "$ssl_mode"
check_error "$?" 'test-user.sh' </dev/null

bash test-restore.sh
check_error "$?" 'test-restore.sh' </dev/null

exit 0