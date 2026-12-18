# Debian 12 to 13 configuration inventory

**[Open the myVesta upgrade walkthrough (deb12-to-13.sh)](deb12-to-13.sh)**. Read it before scheduling downtime. Run the relevant commands one step at a time in a root Bash session. The file exits immediately if executed or sourced.

| Steps | Checkpoint |
| --- | --- |
| 1–3 | Verify recovery access, the Bookworm updates, site requirements and the [mail converter](mail-accounts.md#convert-existing-files-after-the-upgrade). |
| 4–7 | Pause writers, verify a clean MariaDB shutdown, take a consistent snapshot and complete both APT passes. |
| 8–9 | Check Exim and Dovecot together, convert both mail tables and require zero pending changes before starting mail. |
| 10–12 | Migrate selected PHP sites and check FTP, Fail2ban and the firewall. |
| 13–14 | Verify boot and SSH access, reboot, test the services and reopen traffic in stages. The rollback procedure is at the end of the file. |

Use the [Debian upgrade instructions](https://www.debian.org/releases/trixie/release-notes/upgrading.en.html) and [Trixie release issues](https://www.debian.org/releases/trixie/release-notes/issues.en.html) for the base system and any additional services.

## Scope of the comparison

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
