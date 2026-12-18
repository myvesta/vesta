# Fail2ban

[Inventory](README.md)

## myVesta configuration

- [`install/debian/13/fail2ban/jail.local`](../../install/debian/13/fail2ban/jail.local) → `/etc/fail2ban/jail.local`

The [installer](../../install/vst-install-debian.sh) copies the release's [Dovecot filter overrides](../../install/debian/13/fail2ban/filter.d/) with the jail file and adds service-specific sections for ProFTPD and Roundcube. The Dovecot and Roundcube jails depend on filters outside the original example's file list. The release supplies `dovecot.local` and `dovecot-missing-passwd.conf`, while the installer generates `roundcube-auth-deb13.conf`.

## Changed Debian package files

- `/etc/fail2ban/action.d/iptables-ipset-proto4.conf`
- `/etc/fail2ban/action.d/iptables-ipset.conf`
- `/etc/fail2ban/filter.d/exim-common.conf`
- `/etc/fail2ban/filter.d/exim.conf`
- `/etc/fail2ban/filter.d/named-refused.conf`
- `/etc/fail2ban/filter.d/sshd.conf`
- `/etc/fail2ban/jail.conf`
- `/etc/fail2ban/jail.d/defaults-debian.conf`
- `/etc/fail2ban/paths-debian.conf`

Only comments or spacing changed in `/etc/fail2ban/action.d/iptables.conf` and `/etc/fail2ban/paths-common.conf`.
