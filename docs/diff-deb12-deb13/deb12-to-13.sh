#!/bin/bash
# myVesta | Debian 12 (bookworm) -> Debian 13 (trixie)
# Manual walkthrough. Read to the end first. Copy one step at a time into
# an interactive root Bash shell. Skip absent services and optional examples.
# STOP on errors or unexpected output. A diff exit status of 1 means changes.
# A stopped service or an empty process search also returns a nonzero status.
printf '%s\n' 'Manual walkthrough only. Open this file and follow the comments.' >&2
return 1 2>/dev/null || exit 1

# 1. Before the maintenance window
# This assumes amd64, systemd, Debian MariaDB, nginx + Apache/PHP-FPM,
# myVesta Exim (single template) + Dovecot. See README.md for the file map.
# Rehearse on an isolated clone, including a reboot and a restore. Plan
# separately for clusters, vendor database packages, split Exim, custom auth,
# Dovecot replication, PostgreSQL clusters, RabbitMQ and legacy PHP apps.
# https://www.debian.org/releases/trixie/release-notes/upgrading.en.html
# https://www.debian.org/releases/trixie/release-notes/issues.en.html

# Test rescue console access and a second independent SSH login (no DSA).
# Keep the console and original session open. Use tmux or screen throughout.
# Take a verified off-host backup BEFORE updates. Include all mounted home
# volumes, mail, databases, DNS, /etc, /usr/local/vesta, /var and boot data.
# Agree on a rollback deadline and how to hold incoming mail during downtime.
# Keep authoritative DNS available via secondaries. Check local resolver
# fallback before changing BIND. Make sure outbound DNS and HTTPS still work.
cat /etc/os-release
dpkg --print-architecture
df -hT / /root /var /boot /home
df -ih
lsblk -f
# Separate /boot? Allow at least 768 MB total and about 300 MB free.
dpkg --audit
apt-get check
apt-mark showhold
systemctl --failed
systemctl list-timers --all
grep -hE '^(deb |Types:|URIs:|Suites:|Enabled:|Signed-By:)' \
    /etc/apt/sources.list{,.d/*.list,.d/*.sources} 2>/dev/null
apt-cache policy

# 2. Finish Debian 12 updates first. Check all suites still target bookworm
# (including security and updates). Resolve pins, holds and broken packages.
# Review removals before accepting either upgrade. Do not use -y.
apt update
apt upgrade
apt full-upgrade
/usr/local/vesta/bin/v-update-myvesta
dpkg --audit
dpkg --compare-versions "$(dpkg-query -W -f='${Version}' openssh-server)" ge '1:9.2p1-2+deb12u7' && echo 'SSH version OK'
sshd -t
# Require SSH version OK and a fresh login. Reboot into the updated Bookworm
# kernel if needed, then reconnect and start a fresh root session for step 3.

# 3. Check that the installed myVesta build really contains the migration.
# After an SSH disconnect, reattach to tmux. If the shell was lost, restore
# these variables and SAVE from the same run and recheck the service freeze.
export VESTA=/usr/local/vesta
export PATH="$VESTA/bin:$PATH"
D13=$VESTA/install/debian/13
CONVERT=$VESTA/upd/convert_mail_accounts_debian13.sh
HOST=$(hostname -f)
v-list-sys-services
dpkg-query -W vesta vesta-php vesta-nginx
ls -l "$D13"/{dovecot/dovecot.conf,exim/exim4.conf.template,exim/system.filter} "$CONVERT"
grep -H write_mail_account_records "$VESTA"/{func/domain.sh,func/rebuild.sh,bin/v-add-mail-account}
grep '^dc_use_split_config' /etc/exim4/update-exim4.conf.conf
ls -l /etc/exim4/
# Require 'false' and no overriding /etc/exim4/exim4.conf. Confirm all
# /home/*/conf/mail trees are mounted, including links to secondary storage.
# Install idn for internationalized domains. Allow space under /root for
# conversion work files and backups. See mail-accounts.md for limitations.
bash "$CONVERT" --dry-run
# STOP if files or writers are missing. Obtain a trusted matching myVesta
# build and test it first. An updater success banner alone proves nothing.

# Inventory sites, PHP versions, modules, sockets, special pools and aliases.
# Plan a supported Trixie source for every version that must remain installed.
v-list-web-domains admin
grep -ho "TPL='[^']*'" "$VESTA"/data/users/*/web.conf | sort | uniq -c
ls -l "$VESTA"/data/templates/web/apache2/{default,hosting}.*
dpkg-query -W 'php*' 'nginx*' 'mariadb*' 'exim4*' 'dovecot*'
systemctl list-unit-files --state=enabled
systemctl list-units --type=service --state=running
ip -br address
ip route
exim4 -bpc

# 4. Start downtime. Drain traffic at the upstream firewall/load balancer.
# Keep console, management SSH, outbound APT and DNS resolution available.
# Block panel/API access, web writes, SMTP, IMAP, POP, FTP and local writers
# (including sendmail callers). Pause backup jobs, watchdogs such as
# /home/scanps.php, workers, external monitors that restart services and
# scheduled updates. Wait for active jobs and dpkg transactions to finish.
# Record previous states. Only mask installed, previously unmasked units.
# Runtime masks disappear at reboot. Keep upstream isolation across reboots.
umask 077
SAVE=$(mktemp -d /root/bookworm-to-trixie.XXXXXXXX)
ls -ld "$SAVE"
# Record the private directory path. Require root ownership and mode 0700.
systemctl list-unit-files > "$SAVE/units"
systemctl list-units --all > "$SAVE/state"
dpkg --get-selections '*' > "$SAVE/packages"
systemctl stop apt-daily.timer apt-daily-upgrade.timer
systemctl stop vesta nginx apache2
systemctl mask --runtime --now cron.service exim4.service dovecot.service
systemctl is-enabled cron exim4 dovecot
systemctl is-active cron exim4 dovecot vesta
# Expect masked-runtime and inactive. Check sockets, timers and remaining
# processes too. A stopped daemon alone cannot prevent local submissions.
bash "$CONVERT" --dry-run

# Local safety copies supplement the full backup. Check space and exit codes.
tar --acls --xattrs --numeric-owner -C / -cpf "$SAVE/config.tar" \
    etc usr/local/vesta var/spool/cron
mariadb-dump --all-databases --single-transaction --routines --events --triggers > "$SAVE/all.sql"
# Keep writes and DDL stopped, including for non-transactional tables.
# Verify the dump and restore procedure on a separate instance.
mariadb -e 'SELECT VERSION(); SHOW PROCESSLIST;'
systemctl stop mariadb
systemctl show mariadb -p ActiveState -p Result
journalctl -u mariadb -n 40 --no-pager
# STOP unless shutdown completed cleanly. Check the database error log too.
# Recover a dirty 10.11 data directory with 10.11, then stop it cleanly.
# Take the final consistent snapshot of ALL volumes now, including the Exim
# spool. Record its ID outside the server. Keep the database stopped until
# its upgrade. Allow the new package to start it for schema migrations.
umask 022

# 5. Switch APT sources. Save the old files OUTSIDE /etc/apt.
# Example for standard Debian mirrors. Preserve the components you use.
# If a provider manages your mirrors, adapt its entries instead. Check
# /etc/apt/preferences* and cloud-init. Disable backports/proposed-updates.
# Prepare signed Trixie entries for required vendors (e.g. PHP, nginx.org)
# before moving anything. STOP if a required vendor has no upgrade path.
# If an older installation lacks the myVesta keyring, first verify the
# bundled key fingerprint against a trusted independent record. Only then
# create the missing keyring. Never bypass signature checks.
# gpg --show-keys --fingerprint "$D13/deb_signing.key"
# gpg --dearmor -o "$SAVE/myvesta-keyring.gpg" "$D13/deb_signing.key"
# install -m 0644 "$SAVE/myvesta-keyring.gpg" /usr/share/keyrings/
ls -l /usr/share/keyrings/{debian-archive-keyring,myvesta-keyring}.gpg
# Require trusted, independently verified keys readable by _apt.
mkdir "$SAVE/sources.list.d"
if [[ -e /etc/apt/sources.list ]]; then
    mv -- /etc/apt/sources.list "$SAVE/"
fi
for f in /etc/apt/sources.list.d/*.{list,sources}; do
    [[ -e $f ]] || continue
    mv -- "$f" "$SAVE/sources.list.d/" || break
done
ls -la /etc/apt/sources.list.d/
# Resolve any remaining active entries or broken links before continuing.

cat > /etc/apt/sources.list.d/debian.sources <<'EOF'
Types: deb
URIs: https://deb.debian.org/debian
Suites: trixie trixie-updates
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: https://security.debian.org/debian-security
Suites: trixie-security
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF

# Change BOTH the directory and suite for myVesta.
cat > /etc/apt/sources.list.d/vesta.list <<'EOF'
deb [arch=amd64 signed-by=/usr/share/keyrings/myvesta-keyring.gpg] https://apt.myvestacp.com/trixie/ trixie vesta
EOF

# Restore the reviewed vendor entries now. Example ONLY for nginx.org
# mainline with its verified key, as used by the installer.
# deb [arch=amd64 signed-by=/usr/share/keyrings/nginx-keyring.gpg] https://nginx.org/packages/mainline/debian/ trixie nginx
apt update
apt-cache policy vesta vesta-php vesta-nginx nginx mariadb-server \
    exim4-daemon-heavy dovecot-core php8.4-fpm
apt -s full-upgrade
# STOP on missing indexes, signature errors, old sources, unexpected
# removals, downgrades or insufficient space. Verify the panel, PHP stacks,
# kernel, SSH, DNS, mail and database packages will remain usable.

# 6. Before installing Trixie packages
# For BIND, compare the header and keep every generated zone and local include.
# Comment out the obsolete include "/etc/bind/named.conf.default-zones";
# as in the Trixie header. Confirm working DNS during named restarts.
cat "$D13/bind/named.conf"
editor /etc/bind/named.conf
named-checkconf -z
# Recheck the freeze. No old MariaDB process may still be running.
systemctl is-active mariadb cron exim4 dovecot vesta

# During BOTH APT passes, review the actual diff (D where offered).
# N = keep local for later merge. Choices below assume myVesta-managed files.
# Restart services automatically? Review individually. Maintain isolation.
# /etc/ssh/sshd_config, /etc/default/grub, network settings = keep local,
#     merge required changes before reload/reboot.
# /usr/local/vesta/nginx/conf/nginx.conf = N (panel port, TLS).
# /etc/exim4/exim4.conf.template, /etc/dovecot/dovecot.conf and myVesta
#     conf.d files = keep local temporarily, replace in step 8 BEFORE start.
# /etc/bind/named.conf, /etc/proftpd/proftpd.conf = keep local, merge below.
# Apache ports, nginx vhosts, SpamAssassin and ClamAV policy = keep local.
# Use Trixie defaults for unmodified package files, including ProFTPD modules.
# Keep local Roundcube and phpMyAdmin keys, access rules and database settings.
# If dbconfig-common manages them, back up and accept the schema upgrade
# with MariaDB available. Keep the existing web server integration. Resolve
# failures before continuing. Never skip an unsuccessful database migration.

apt upgrade --without-new-pkgs
# Check services again. If MariaDB 10.11 restarted, stop it cleanly again.
dpkg-query -W mariadb-server
systemctl is-active mariadb cron exim4 dovecot vesta
apt -s full-upgrade
# Review the new removal list before proceeding.
apt full-upgrade

# If dpkg stops, read /var/log/apt/term.log and the failing unit's journal.
# Keep access blocked. If old mail syntax blocks configuration, use step 8
# once the corresponding Trixie binaries have unpacked, then return here.
# After fixing the cause, run as needed and review dependency changes.
# dpkg --configure -a
# apt-get -s -f install
# apt-get -f install
# apt full-upgrade
# Do not reboot or start serving clients with a partial upgrade.

# 7. Verify Debian and refresh the Trixie panel packages
cat /etc/os-release
v-get-debian-version
apt-cache policy vesta vesta-php vesta-nginx
# Require 13 and candidates from the Trixie myVesta repository. Confirm
# origin even if the version numbers match the Bookworm packages.
apt install --reinstall vesta vesta-php vesta-nginx
# Maintainer scripts may start services or queue restart jobs.
systemctl stop vesta nginx apache2
systemctl is-active cron exim4 dovecot vesta
dpkg --audit
apt-get check
cat /etc/apt/sources.list.d/vesta.list
grep -H write_mail_account_records "$VESTA"/{func/domain.sh,func/rebuild.sh,bin/v-add-mail-account}
ls -l "$CONVERT" "$D13"
# Require empty audit, working dependencies and the same migration support.
systemctl start mariadb
journalctl -u mariadb -n 50 --no-pager
mariadb -e 'SELECT VERSION(); SHOW DATABASES;'
# For Debian MariaDB expect 11.8. Verify system table upgrades, application
# access and Roundcube/phpMyAdmin schemas. See mariadb.md and the package's
# /usr/share/doc/mariadb-server/README.Debian.gz if intervention is needed.
named-checkconf -z
systemctl restart named
# Test authoritative answers (SOA, NS, A/AAAA, MX, DKIM) from another host.

# 8. Switch the mail configuration while delivery and logins are frozen
# See exim.md and dovecot.md. Work on private copies. Do not run the fresh
# installer, replace whole /etc trees or publish diffs containing secrets.
dpkg-query -W exim4-daemon-heavy dovecot-core dovecot-imapd dovecot-pop3d
systemctl is-active exim4 dovecot
pgrep -a -x 'exim4|dovecot'
# Expect inactive services and no processes. Require Dovecot 2.4.
MAILSTAGE=$(mktemp -d "$SAVE/mail.XXXXXXXX")
ls -ld "$MAILSTAGE"
cp -a "$D13/dovecot" "$D13/exim" "$MAILSTAGE/"
diff -qr /etc/dovecot "$MAILSTAGE/dovecot"
diff -u /etc/exim4/exim4.conf.template "$MAILSTAGE/exim/exim4.conf.template"
grep -E '^(SPAMASSASSIN|CLAMD|SPAM_SCORE|SPAM_REJECT_SCORE)' /etc/exim4/exim4.conf.template

# ONLY if previously enabled, restore the appropriate feature(s) in staging.
# Check spamd on 127.0.0.1:783 and/or clamd on /run/clamav/clamd.ctl.
# With spamd, verify ANTISPAM_SYSTEM='spamd' in $VESTA/conf/vesta.conf.
# systemctl start spamd
# sed -i 's/^#SPAM/SPAM/' "$MAILSTAGE/exim/exim4.conf.template"
# systemctl start clamav-daemon
# sed -i 's/^#CLAMD/CLAMD/' "$MAILSTAGE/exim/exim4.conf.template"
# Merge custom thresholds, limits, TLS, relay and outbound IP settings.
# Keep domains/ links, DKIM keys, SRS secret, lists and per-account limits.
# Review an existing system.filter before replacing it.
editor "$MAILSTAGE/exim/exim4.conf.template"
id Debian-exim
id dovecot
# Both need mail group access. Verify existing secret and TLS permissions.
runuser -u Debian-exim -- test -r /etc/exim4/srs.conf && test -s /etc/exim4/srs.conf && echo 'SRS file OK'
install -m 0640 "$MAILSTAGE/exim/exim4.conf.template" /etc/exim4/
install -m 0644 "$MAILSTAGE/exim/system.filter" /etc/exim4/
# https://manpages.debian.org/trixie/exim4-config/update-exim4.conf.8.en.html
update-exim4.conf
exim4 -bV
exim4 -bP system_filter
# Expect the generated configuration and /etc/exim4/system.filter.

# Port local overrides to 2.4 syntax in staging. Review conf.d/domains/,
# SNI certificates, extra plugins and ALL remaining included *.conf files.
# Keep compatible package files. Move obsolete 2.3 snippets outside the
# include paths after review. Keep private keys out of public config files.
ls -l "$VESTA"/ssl/certificate.{crt,key} /usr/share/dovecot/dh.pem
ls -l /etc/dovecot/conf.d/
install -m 0644 "$MAILSTAGE/dovecot/dovecot.conf" /etc/dovecot/
install -m 0644 "$MAILSTAGE"/dovecot/conf.d/*.{conf,ext} /etc/dovecot/conf.d/
doveconf -n >/dev/null
# STOP on errors. If recovering from step 6, finish steps 6 and 7 and
# recheck both effective mail configurations before going on.

# 9. Convert BOTH passwd and accounts (mail-accounts.md)
# On Debian 13 only. Verify the preview covers the expected domains.
# Avoid v-rebuild-mail-domains. Suspended domains can lack Exim links.
bash "$CONVERT" --dry-run
# Resolve all validation errors first. Save the printed private backup path.
bash "$CONVERT" --apply
# If interrupted, compare with /root/myvesta-mail-deb13-*/ before retrying.
bash "$CONVERT" --dry-run
# Require success and "Changes: 0 files, 0 rows." No automatic service restart.
# Release only masks created in step 4. Keep public access blocked.
# Starting Exim can immediately deliver queued mail. Check the queue and
# account for those deliveries if you later restore the snapshot.
systemctl unmask --runtime dovecot.service exim4.service
systemctl start dovecot
systemctl start exim4
systemctl is-active dovecot exim4
exim4 -bpc
# Enter an existing test mailbox. Verify the home path, quota and router.
read -rp 'Test mailbox: ' MAILBOX
doveadm user "$MAILBOX"
exim4 -bt "$MAILBOX"
# Check actual TLS login and delivery later. Never put passwords on the CLI.

# 10. Apache sites behind nginx (apache.md, php-fpm.md, nginx.md, panel.md)
# For the Debian 13 default, add required extensions for your applications.
# Keep supported older stacks until every dependent site and job is migrated.
apt install php8.4-fpm php8.4-cli php8.4-mysql php8.4-mbstring php8.4-curl \
    php8.4-xml php8.4-intl php8.4-gd php8.4-zip
php8.4 -m
update-alternatives --display php
# Change the CLI default only if all CLI jobs support it.
# update-alternatives --set php /usr/bin/php8.4
# Merge local php.ini limits, OPcache and hardening into the 8.4 defaults.
# Check FPM extensions separately. Keep custom templates under unique names.
TPLDIR=$VESTA/data/templates/web/apache2
WEB13=$D13/templates/web/apache2
diff -qr "$TPLDIR" "$WEB13" | grep 'PHP-FPM-84'
# Install the six stock files after reviewing any local differences.
install -m 0644 "$WEB13"/PHP-FPM-84{,-public}.{tpl,stpl} "$TPLDIR/"
install -m 0755 "$WEB13"/PHP-FPM-84{,-public}.sh "$TPLDIR/"
# For installations using the separate PHP-FPM backend, also compare
# data/templates/web/php-fpm/socket.tpl with the release template.

# Change one compatible site at a time. First confirm HOST is the admin
# hostname vhost, using the ordinary document root and PHP-FPM template.
# The "no" defers the web restart. The hook can still remove old pools,
# remove www.conf and restart PHP-FPM. Save any custom pool settings first.
echo "$HOST"
v-list-web-domains admin
v-change-web-domain-tpl admin "$HOST" PHP-FPM-84 no
# Match the installer's worker group and timeouts ONLY for that hostname.
POOL=/etc/php/8.4/fpm/pool.d/$HOST.conf
grep -E '^(user|group|listen|request_terminate_timeout|php_admin_value\[max_execution_time\])' "$POOL"
sed -i -e 's/^group = .*/group = www-data/' \
       -e 's/^request_terminate_timeout = .*/request_terminate_timeout = 900s/' \
       -e 's/^php_admin_value\[max_execution_time\] = .*/php_admin_value[max_execution_time] = 900/' "$POOL"

# Repeat for approved sites using their real user/domain. Preserve -public,
# custom roots and other variants. A rebuild alone reuses the stored template.
# v-change-web-domain-tpl USER DOMAIN PHP-FPM-84 no
# v-change-web-domain-tpl USER DOMAIN PHP-FPM-84-public no
# Keep ordinary workers under the site user. Check HTTP and HTTPS configs.
v-ensure-poold-folders-not-empty
php-fpm8.4 -t
systemctl restart php8.4-fpm
stat -c '%U:%G %a %n' /run/php/php8.4-fpm-*.sock
# Expect www-data:www-data 600. Check all retained FPM services too.
grep -H 'php8.4-fpm' /home/admin/conf/web/"$HOST".apache2*.conf
# Keep the existing nginx proxy choice and extensions. For webmail and
# phpMyAdmin check the hostname's hosting-webmail-phpmyadmin locations.
apache2ctl configtest
nginx -t
systemctl restart apache2 nginx
# Test real PHP responses, certificates, database access, redirects and
# both hostname applications. Use the actual bind IP from the vhost.
read -rp 'HTTPS bind IPv4 address: ' WEBIP
curl -fsS --resolve "$HOST:443:$WEBIP" -o /dev/null -w '%{http_code}\n' "https://$HOST/"

# OPTIONAL new-site defaults. Only after migrating users of existing aliases.
# Merge WEB_TEMPLATE='PHP-FPM-84' without replacing nameservers or quotas.
diff -u "$VESTA/data/packages/default.pkg" "$D13/packages/default.pkg"
# editor "$VESTA/data/packages/default.pkg"
# v-change-user-template USER WEB PHP-FPM-84
# Only for verified stock symlinks, change all three parts together.
# for alias in default hosting; do
#     for ext in tpl stpl sh; do
#         ln -sfnT "PHP-FPM-84.$ext" "$TPLDIR/$alias.$ext"
#     done
# done

# 11. ProFTPD only (proftpd.md)
apt install proftpd-core proftpd-mod-crypto
diff -u /etc/proftpd/proftpd.conf "$D13/proftpd/proftpd.conf"
# Merge the new Include /etc/proftpd/modules.conf before the TLS include.
# Preserve passive ports, TLS paths and site restrictions. Load modules once.
editor /etc/proftpd/proftpd.conf
proftpd -t
# For the installer's standalone mode, disable the socket if present.
# systemctl disable --now proftpd.socket
# systemctl enable proftpd.service
systemctl restart proftpd
# Test FTPS login and a passive transfer with an isolated account.

# 12. Fail2ban and firewall (fail2ban.md, firewall.md)
# Merge the base jails, preserving local exceptions, real ports, log paths,
# backend and enabled services. Check custom filters before replacing them.
F2B=$D13/fail2ban
INSTALLER=$VESTA/install/vst-install-debian.sh
diff -u /etc/fail2ban/jail.local "$F2B/jail.local"
diff -qr /etc/fail2ban/filter.d "$F2B/filter.d" | grep -E 'dovecot|vesta'
install -m 0644 "$F2B"/filter.d/{dovecot.local,dovecot-missing-passwd.conf} /etc/fail2ban/filter.d/
# Read the installer additions for installed services. Never run the installer.
# Omit the old action = vesta[name=FTP] for ProFTPD on Debian 13.
sed -n '/^\[proftpd\]$/,/^EOF$/p; /^\[roundcube\]$/,/^EOF$/p' "$INSTALLER"
# For Roundcube, preview the generated filter. Require a [Definition] section
# with failregex, then install it and merge the [roundcube] jail above.
sed -n '/cat <<EOF > \/etc\/fail2ban\/filter.d\/roundcube-auth-deb13.conf$/,/^EOF$/p' \
    "$INSTALLER" | sed '1d;$d' > "$SAVE/roundcube-auth-deb13.conf"
cat "$SAVE/roundcube-auth-deb13.conf"
# install -m 0644 "$SAVE/roundcube-auth-deb13.conf" /etc/fail2ban/filter.d/
editor /etc/fail2ban/jail.local
fail2ban-client -t
systemctl restart fail2ban
fail2ban-client status
# Verify bans reach the active firewall. Check journal vs file logging.
# Debian defaults may use nftables alongside myVesta's iptables rules.
# Keep SSH reachable. Never copy a generated /etc/iptables.rules snapshot.
nft list ruleset
iptables-save
ip6tables-save

# 13. Before reboot
# Confirm a Trixie kernel, matching initramfs and working boot entry.
# Use the provider's kernel/bootloader procedure where applicable.
# For standard amd64 with GRUB, check linux-image-amd64 and GRUB output.
# apt install linux-image-amd64
# update-grub
ls -lh /boot/
"$VESTA/nginx/sbin/vesta-nginx" -t
"$VESTA/php/sbin/vesta-php" -t --fpm-config "$VESTA/php/etc/php-fpm.conf"
systemctl start vesta
v-list-sys-services
# Test restricted panel login and API. Review user crons and queued panel
# jobs before releasing cron. Keep clients blocked through reboot.
systemctl unmask --runtime cron.service
systemctl start cron
dpkg --audit
apt-get check
apt list --upgradable
find /etc -type f \( -name '*.dpkg-*' -o -name '*.ucf-*' \)
systemctl --failed
journalctl -b -p err --no-pager
# Resolve failed units and pending config merges. Compare enabled units
# with "$SAVE/units". Ensure cron, mail and other expected services boot.
systemctl is-enabled cron exim4 dovecot vesta
sshd -t
# After validating sshd and its port, reload and TEST A NEW LOGIN.
systemctl reload ssh
# Check interface naming against the network config and firewall rules.
ip -br link
ip route
# Replace NIC with the actual interface. Repeat for each physical link.
# udevadm test-builtin net_setup_link /sys/class/net/NIC
# Migrate required settings from /etc/sysctl.conf to /etc/sysctl.d/*.conf.
# Check /tmp space and cleanup expectations (may become tmpfs). Validate
# fstab, encrypted disks (systemd-cryptsetup), RAID and required drivers.
findmnt --verify
# STOP unless console access, snapshot, SSH, networking, boot and service
# checks are ready. Ensure upstream isolation will survive reboot.
reboot

# 14. Reconnect via SSH. Keep the console open.
cat /etc/os-release
uname -r
df -hT
swapon --show
ip -br address
ip route
systemctl --failed
journalctl -b -p err --no-pager
dpkg --audit
apt-get check
/usr/local/vesta/bin/v-list-sys-services
systemctl list-timers --all
ss -lntup
fail2ban-client status
mariadb-admin ping
exim4 -bpc
bash /usr/local/vesta/upd/convert_mail_accounts_debian13.sh --dry-run

# Require expected mounts, quotas, service states and zero pending mail rows.
# From a permitted client test DNS, panel, each PHP stack, webmail, phpMyAdmin,
# FTPS and certificate chains. Test IMAP, authenticated SMTP, local delivery,
# inbound/outbound mail, DKIM and quotas. Check suspended accounts stay blocked.
# Check queue growth, application logs, firewall and a scheduled task.
# Reopen traffic in stages. Resume paused monitors, timers and backups.
# Confirm a new backup succeeds and monitor through the next job cycle.
# Review obsolete packages later. Keep rollback kernels and required PHP
# versions. Protect then expire local dumps and mail backups per policy.
# apt -s autoremove

# Rollback at any failed checkpoint
# Keep traffic isolated. Stop writers. Preserve logs, queued mail and any
# writes since the snapshot. Restore the matching Bookworm system, database,
# home, panel, DNS and spool volumes together from the same recovery point.
# Boot via console, verify services and reconcile later data and deliveries
# before reopening access. Never point 10.11 at an upgraded 11.8 data directory.
# Restoring only passwd/accounts leaves the wrong mail configuration in use.
