# Debian 12 to 13 configuration inventory

This compares the original Debian 12.10 [reference tree](../../example-of-linux-root-folder/) with a running Debian 13.8 myVesta installation. The tree now illustrates Debian 13. Hostnames, IPs, ports, account data, certificates, timestamps and local policy vary by installation. A difference between these two systems alone does not establish a Debian requirement.

## Inputs supplied by myVesta

Paths on the left are relative to [`/usr/local/vesta/install/debian/13/`](../../install/debian/13/). The [installer](../../install/vst-install-debian.sh) also selects features, renders settings and creates links. Existing installations can have local changes.

| Source | Installed path or output |
| --- | --- |
| [`dovecot/`](dovecot.md) | `/etc/dovecot/dovecot.conf` and the supplied files in `/etc/dovecot/conf.d/` |
| [`exim/exim4.conf.template` and `exim/system.filter`](exim.md) | `/etc/exim4/exim4.conf.template` and `/etc/exim4/system.filter` |
| [`proftpd/proftpd.conf`](proftpd.md) | `/etc/proftpd/proftpd.conf` |
| [`bind/named.conf`](bind.md) | `/etc/bind/named.conf` with the site's generated zones |
| [`fail2ban/jail.local`](fail2ban.md) | `/etc/fail2ban/jail.local` with enabled services and their filters |
| [`templates/web/apache2/PHP-FPM-84*`](apache.md) | `/usr/local/vesta/data/templates/web/apache2/` and generated vhosts |
| [`packages/default.pkg`](panel.md) | `/usr/local/vesta/data/packages/default.pkg` for new accounts |

**Mail compatibility requires the [per-domain passwd and accounts formats](mail-accounts.md) as well.** The [manual conversion](mail-accounts.md#convert-existing-files-after-the-upgrade) handles existing rows after the Debian 13 upgrade. Replacing whole configuration directories would risk losing domain links, credentials and local settings.

## Other differences

- [PHP-FPM](php-fpm.md), [nginx](nginx.md) and [phpMyAdmin](phpmyadmin.md)
- [MariaDB](mariadb.md), [Roundcube](roundcube.md) and [SpamAssassin](spamassassin.md)
- [OpenSSH](openssh.md), [firewall](firewall.md) and [system files](system.md)

The comparison covered all 466 original paths, mapping the hostname, equivalent hosted sites and the default PHP version. Only Dovecot and Exim were inventoried for additional files. For credentials and account databases the comparison used structure, and for logs, keys, queues and other runtime state it used presence only. Missing optional services and differences in site selections are separate from syntax changes. Package files, local data and generated output have no direct replacement in the release tree unless listed above.
