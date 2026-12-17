#!/usr/bin/env bash
# Run as root in a disposable Debian container with fail2ban and exim4 installed.
# The test replaces /etc/fail2ban and writes a fail2ban systemd drop-in.
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
source_dir=${VESTA_TEST_SOURCE:-$repo}
release=$(cut -d . -f 1 /etc/debian_version)
dropin=/etc/systemd/system/fail2ban.service.d/vesta-exim-log.conf
log=/var/log/exim4/mainlog

[[ $(id -u) == 0 ]] || { echo 'Run as root' >&2; exit 1; }
command -v fail2ban-client > /dev/null || { echo 'Install fail2ban' >&2; exit 1; }
getent passwd Debian-exim > /dev/null || { echo 'Install exim4' >&2; exit 1; }

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

# Install the release's jail configuration as the installer does.
cp -Rf "$source_dir/install/debian/$release/fail2ban" /etc/
mkdir -p /var/log/vesta
touch /var/log/auth.log /var/log/dovecot.log /var/log/vesta/auth.log
rm -f -- "$dropin" "$log"

if fail2ban-client -t > /tmp/fail2ban-test.out 2>&1; then
    fail 'fail2ban-client -t passed without the exim log'
fi
grep -Fq 'exim-iptables' /tmp/fail2ban-test.out || {
    cat /tmp/fail2ban-test.out >&2
    fail 'fail2ban-client -t failed for another reason'
}
echo 'OK: fail2ban-client -t fails without the exim log'

bash "$source_dir/upd/fix_fail2ban_exim_log.sh"
before=$(stat -c %Y -- "$dropin")
output=$(bash "$source_dir/upd/fix_fail2ban_exim_log.sh")
[[ -z $output && $(stat -c %Y -- "$dropin") == "$before" ]] || fail 'second run rewrote the drop-in'
echo 'OK: drop-in written once'

old_line="ExecStartPre=-/bin/sh -c 'if [ -d /var/log/exim4 ] && [ ! -e /var/log/exim4/mainlog ] && getent passwd Debian-exim >/dev/null; then install -o Debian-exim -g adm -m 640 /dev/null /var/log/exim4/mainlog; fi'"
printf '[Service]\n%s\n' "$old_line" > "$dropin"
bash "$source_dir/upd/fix_fail2ban_exim_log.sh" > /dev/null
! grep -Fq 'install -o' "$dropin" || fail 'old drop-in was not replaced'
grep -Fq 'setpriv --reuid=Debian-exim' "$dropin" || fail 'new drop-in does not drop privileges'
echo 'OK: drop-in from the first version of the fix replaced'

# Run each ExecStartPre the way systemd would: a leading '-' means its
# failure is ignored. The last exit status is kept in $start_pre_status.
run_exec_start_pre() {
    local line
    start_pre_status=0
    while IFS= read -r line; do
        if [[ $line == -* ]]; then
            eval "${line#-}" || start_pre_status=$?
        else
            eval "$line"
        fi
    done < <(sed -n 's/^ExecStartPre=//p' "$dropin")
}

# The log must be created by the exim user, not by root: a file that root
# creates in the exim-owned directory can be swapped for a symlink.
# An install wrapper earlier in PATH records who runs it.
wrapper_dir=$(mktemp -d)
chmod 755 "$wrapper_dir"
# shellcheck disable=SC2016 # the wrapper expands these itself
printf '#!/bin/sh\necho "install uid=$(id -u) gid=$(id -g) groups=$(id -G)" >&2\nexec /usr/bin/install "$@"\n' > "$wrapper_dir/install"
chmod 755 "$wrapper_dir/install"
PATH="$wrapper_dir:$PATH" run_exec_start_pre 2> /tmp/fail2ban-test.out
adm_gid=$(getent group adm | cut -d : -f 3)
[[ $(cat /tmp/fail2ban-test.out) == "install uid=$(id -u Debian-exim) gid=$adm_gid groups=$adm_gid" ]] ||
    fail "log not created as Debian-exim:adm: $(cat /tmp/fail2ban-test.out)"
[[ $start_pre_status == 0 ]] || fail "ExecStartPre failed with status $start_pre_status"
rm -rf -- "$wrapper_dir"
echo 'OK: log created by Debian-exim with group adm only, not by root'

[[ $(stat -c '%U:%G %a %s' -- "$log") == 'Debian-exim:adm 640 0' ]] || fail "unexpected log $(stat -c '%U:%G %a %s' -- "$log")"
fail2ban-client -t > /tmp/fail2ban-test.out 2>&1 || {
    cat /tmp/fail2ban-test.out >&2
    fail 'fail2ban-client -t failed with the exim log created'
}
echo 'OK: empty Debian-exim:adm 640 log created, fail2ban-client -t passes'

printf 'existing line\n' > "$log"
chown root:root "$log"
chmod 600 "$log"
touch -d '2001-01-01' "$log"
expected=$(stat -c '%U:%G %a %Y %s' -- "$log")
run_exec_start_pre
[[ $(stat -c '%U:%G %a %Y %s' -- "$log") == "$expected" ]] || fail 'existing log changed'
echo 'OK: existing log left unchanged'

rm -f -- "$log"
setpriv_path=$(command -v setpriv)
mv -- "$setpriv_path" "$setpriv_path.moved"
run_exec_start_pre
mv -- "$setpriv_path.moved" "$setpriv_path"
[[ ! -e $log && $start_pre_status != 0 ]] || fail 'unexpected result without setpriv'
grep -q '^ExecStartPre=-' "$dropin" || fail 'ExecStartPre failure is not ignored'
echo "OK: without setpriv nothing is created and the ignored ExecStartPre exits $start_pre_status"

groupmod -n adm-moved adm
run_exec_start_pre
groupmod -n adm adm-moved
[[ ! -e $log ]] || fail 'log created without the adm group'
echo "OK: without the adm group nothing is created, ignored ExecStartPre exits $start_pre_status"

rm -rf /var/log/exim4
run_exec_start_pre
[[ ! -e /var/log/exim4 && $start_pre_status == 0 ]] || fail 'log directory created or error without exim'
mkdir /var/log/exim4
userdel Debian-exim
run_exec_start_pre
[[ ! -e $log && $start_pre_status == 0 ]] || fail 'log created or error without the Debian-exim user'
echo 'OK: nothing created and no error without exim'
