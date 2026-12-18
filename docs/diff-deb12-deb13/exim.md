# Exim

[Inventory](README.md) · [Mailbox records](mail-accounts.md)

## Files from [`install/debian/13/exim/`](../../install/debian/13/exim/)

- `/etc/exim4/exim4.conf.template` with installer-selected SpamAssassin and ClamAV settings
- `/etc/exim4/system.filter` added for the template's `system_filter`

The installer also ships `deny_senders`, `dnsbl.conf` and `spam-blocks.conf`. Their formats did not change. The SRS secret, local lists, rate limits, DKIM material and `domains/` links belong to the installation.

## Debian package files

The compared installation has `dc_use_split_config='false'`. The separate fragments below differ in the package tree even though the main template is in use.

- `/etc/exim4/conf.d/main/03_exim4-config_tlsoptions`
- `/etc/exim4/conf.d/router/850_exim4-config_lowuid`
- `/etc/exim4/conf.d/auth/30_exim4-config_examples` and `/etc/exim4/conf.d/retry/30_exim4-config` (comments only)
- `/etc/exim4/passwd.client` and `/etc/exim4/update-exim4.conf.conf` (absent in the original example)

## Optional site data absent in the original example

- `/etc/exim4/smtp_authenticated_users_ip`
- `/etc/exim4/virtual/helo_data`
- `/etc/exim4/virtual/interfaces`

These are [outbound mail IP settings](../../bin/v-make-separated-ip-for-email). The examples use synthetic addresses. The per-domain `passwd` and `accounts` changes also apply under `/etc/exim4/domains/<domain_idn>/`.
