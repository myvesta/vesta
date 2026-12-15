#!/bin/bash

# Debian rotates /var/log/exim4/mainlog with 'nocreate', so the file can be
# missing until exim logs again. fail2ban refuses to start when the
# exim-iptables jail has no log file, so create it before fail2ban starts.
# The command does nothing without exim and never touches an existing log.
# The log is created as the exim user, because a file that root creates in
# the exim-owned /var/log/exim4 can be swapped for a symlink.

if [ ! -f "/etc/fail2ban/jail.local" ]; then
    exit 0
fi

dropin_dir='/etc/systemd/system/fail2ban.service.d'
dropin="$dropin_dir/vesta-exim-log.conf"
content="[Service]
ExecStartPre=-/bin/sh -c 'if [ -d /var/log/exim4 ] && [ ! -e /var/log/exim4/mainlog ] && getent passwd Debian-exim >/dev/null; then setpriv --reuid=Debian-exim --regid=adm --clear-groups install -m 640 /dev/null /var/log/exim4/mainlog; fi'"

if [ -f "$dropin" ] && [ "$(cat "$dropin")" = "$content" ]; then
    exit 0
fi

echo "== Creating exim log before Fail2Ban starts"
mkdir -p "$dropin_dir"
echo "$content" > "$dropin"
if [ -d "/run/systemd/system" ]; then
    systemctl daemon-reload
fi

exit 0
