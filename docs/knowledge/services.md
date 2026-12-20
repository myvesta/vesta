# Account and service map

[Knowledge index](README.md) · [Records](records.md) · [Web hosting](hosting.md) · [Recovery](recovery.md)

## Accounts, packages and capacity

- [v-add-user](../../bin/v-add-user) creates a Unix user with a home and shell, initializes `$USER_DATA` and copies settings from `$VESTA/data/packages/<package>.pkg` into `user.conf`. It sets usage and suspension counters, handles optional quota and SFTP jail setup, updates the admin count and can run an executable package hook. An account can exist at the OS level while panel setup is incomplete. Check both layers.
- A package supplies defaults and limits. Changing the package file alone leaves copied values in existing accounts. Compare [v-change-user-package](../../bin/v-change-user-package) for a single account with [v-update-user-package](../../bin/v-update-user-package) for propagation. Preserve account-specific values when rewriting a profile.
- Distinguish a limit such as `WEB_DOMAINS` from `U_WEB_DOMAINS` and `SUSPENDED_WEB`. Look at [v-update-user-counters](../../bin/v-update-user-counters), [disk accounting](../../bin/v-update-user-disk), [quota](../../bin/v-update-user-quota) and [statistics](../../bin/v-update-user-stats) separately. Incremental changes and a recount should agree.
- [v-rebuild-user](../../bin/v-rebuild-user) calls `rebuild_user_conf` in [rebuild.sh](../../func/rebuild.sh). It can change shell, password, directories and multiple services. Prefer the narrowest subsystem rebuild for testing a feature. Compare suspend and unsuspend with delete. A suspended object retains state needed for reactivation.

## Domain ownership and IPs

[v-search-domain-owner](../../bin/v-search-domain-owner) returns the first matching account for a domain and accepts a service type such as `web`, `dns` or `mail`. [v-check-domain-owner](../../bin/v-check-domain-owner) examines the supplied account's web names and aliases, DNS and mail domains. Read its printed result (`1` for a match). Process status alone does not distinguish a match from a miss.

A name can participate in several independent services. [v-add-domain](../../bin/v-add-domain) calls web, DNS and mail creation for configured subsystems. The [web form](../../web/add/web/index.php) makes its own choices including aliases, TLS, FTP and statistics. Use the relevant subsystem and account when selecting records.

[IP helpers](../../func/ip.sh) consult `$VESTA/data/ips/<ip>`. Ownership, shared or dedicated status, NAT and the optional IP name affect selection. `get_user_ip` and `is_ip_valid` can distinguish the public address from `local_ip`. DNS should receive the intended public address while a listener binds to its local address. Verify web and alias records after an address change. Check [IP counter updates](../../bin/v-update-sys-ip-counters) when moving domains.

## DNS

1. [v-add-dns-domain](../../bin/v-add-dns-domain) fills a template from `$DNSTPL`, writes `dns/<domain>.conf` and records zone settings such as `SOA`, `TTL`, `SERIAL` and `RECORDS` in `dns.conf`. For BIND it registers the zone in the named configuration, normally `/etc/bind/named.conf`.
2. [v-add-dns-record](../../bin/v-add-dns-record) stores a record, sorts records, updates the serial and zone, handles a possible cluster queue entry and updates counts. [v-change-dns-record](../../bin/v-change-dns-record) addresses a record by **ID**, not by row number. Respect [legacy quoting and TTL](records.md#formats-with-their-own-rules).
3. `update_domain_zone` in [domain.sh](../../func/domain.sh) renders `/home/<user>/conf/dns/<domain>.db`. It handles IDN conversion, record TTL fallback, long TXT values and suspension. Compare [single-zone rebuild](../../bin/v-rebuild-dns-domain), [all zones for a user](../../bin/v-rebuild-dns-domains) and `restore_dns_records`. Check serial handling on each path.
4. Compare the panel list, the generated zone and a query to the local DNS service. Verify the whole TXT value, removal of the previous value, and the surrounding records. For a cluster check `dns-cluster.pipe` and [synchronization](../../bin/v-sync-dns-cluster) separately.

## Mail

| Layer | Where to look |
| --- | --- |
| Domain | [v-add-mail-domain](../../bin/v-add-mail-domain) records `mail.conf`, initializes `mail/<domain>.conf` and can create DKIM key material and DNS records. Check antispam, antivirus and DKIM choices independently |
| Routing and authentication | `/home/<user>/conf/mail/<domain>/` contains service files including `aliases`, `passwd`, `accounts` and `fwd_only`. The Exim domain directory references this tree. Compare Exim and Dovecot configurations for the target Debian release |
| Mailbox | [v-add-mail-account](../../bin/v-add-mail-account) creates the account directory, updates service files, writes account metadata and updates both domain and user counts. [`write_mail_account_records`](../../func/domain.sh) selects the [mailbox format](../diff-deb12-deb13/mail-accounts.md) for creation, edits, suspension and rebuild. Debian 13 and later use the full Maildir path in both files and an eighth `passwd` field |
| Messages | `/home/<user>/mail/<domain>/<account>/` holds mail data. The storage helpers in [domain.sh](../../func/domain.sh) verify each mail path component before entering it. Follow the configured Maildir location for the release |

For existing Debian 12 installations, the [Debian 13 mail migration](../diff-deb12-deb13/mail-accounts.md#convert-existing-files-after-the-upgrade) converts service tables in place, including suspended rows. It runs manually and defaults to a preview. A domain rebuild selects active accounts from panel metadata and can produce a different set of rows.

The storage helpers accept direct links from `mail`, a domain directory, or a mailbox directory to the matching directory under [the configured secondary home](runtime.md#which-file-matters). The targets are `$ADDITIONAL_HOME_MOUNT_POINT/<user>/mail`, `$ADDITIONAL_HOME_MOUNT_POINT/<user>/mail/<domain>` and `$ADDITIONAL_HOME_MOUNT_POINT/<user>/mail/<domain>/<account>`, respectively. The `mail` link can include a trailing slash. Use the ASCII storage name for an internationalized domain. Each link must point to the same user, domain and account at its level. The physical working directory must also match the expected location.

The shared `enter_physical_directory` helper uses `cd -P` and checks the physical path with `realpath` from the entered directory. Debian 10 ships a Bash 5.0 build where `cd -P -e` can return a failure after a successful directory change.

`v-add-mail-domain`, `v-add-mail-account` and `v-rebuild-mail-domains` apply modes `770` for domains and `700` for newly registered mailboxes, with ownership `<user>:mail`, from inside the verified directory. Registration accepts an existing directory behind an approved HDD link. An existing unlinked directory stops registration with `E_FORBIDEN`. Rebuilds can reuse an existing unlinked domain directory.

When adding a mailbox property, compare the add/change/list commands with `rebuild_mail_domain_conf` and [restore](../../bin/v-restore-user). Check delivery as well as the account list. Alias, forwarding, forward-only and autoreply settings have different effects. For message operations see [doveadm search](../../bin/v-search-mails-doveadm) and [move](../../bin/v-move-mails-doveadm) for date, folder and preview options.

## Databases

[v-add-database](../../bin/v-add-database) takes unprefixed database and database-user suffixes. It constructs `<user>_<suffix>` for each. Stored `DB` and `DBUSER` are full names. Check each downstream command's naming convention before adding a prefix again. The default type here is `mysql`. [db.sh](../../func/db.sh) handles MySQL/MariaDB and PostgreSQL selection, connection, creation, password changes, grants, suspension, space, dump and deletion.

Database creation, [password changes](../../bin/v-change-database-password) and [database user changes](../../bin/v-change-database-user) use the same password validation for MySQL/MariaDB and PostgreSQL. The commands accept a direct password or the first line of a `/tmp/` password file as used by the panel. Apostrophes, backslashes and control characters in the resulting password cause exit `2` before the commands send SQL or change database records. A database user change still accepts an omitted password.

The host registry lives in `$VESTA/conf/<type>.conf`. Host capacity and account database limits are distinct. The database row in `db.conf` identifies the host and type. Rebuilding database definitions and importing SQL are separate steps in [rebuild.sh](../../func/rebuild.sh). For a working application, verify that the configured database exists, accepts the intended account and contains the expected data.

## Cron, firewall and system services

- [v-add-cron-job](../../bin/v-add-cron-job) takes the five schedule fields, command, optional job ID, restart and initial suspension. [v-rebuild-cron-jobs](../../bin/v-rebuild-cron-jobs) and `sync_cron_jobs` produce the user's system crontab, normally under `/var/spool/cron/crontabs/`. Check report settings and active jobs with `crontab -u <user> -l` on the test installation. Admin jobs also drive [panel queues](cli.md#deferred-work-and-reloads). After [panel account migration](runtime.md#panel-service-account), the admin records still supply schedules and suspension state. `is_panel_cron_command` in [main.sh](../../func/main.sh) matches exact maintenance commands and arguments. Only those active jobs run as root in `/etc/cron.d/myvesta-panel`. Other commands stay in the hosting crontab. When adding maintenance jobs, update this list and the cron fixture.
- [v-update-firewall](../../bin/v-update-firewall) reads `data/firewall/` files including `rules.conf`, `ports.conf`, `chains.conf` and `banlist.conf`. Separate configured rules from temporary bans. Check release branches in related commands, e.g. [v-add-firewall-chain](../../bin/v-add-firewall-chain) returns early after Debian 12. Test network changes only on an isolated system with a recovery path.
- [v-list-sys-services](../../bin/v-list-sys-services) feeds status displays and monitoring. See `translate_service_name` and alternate-name helpers in [main.sh](../../func/main.sh), [service change detection](../../bin/v-cron-detect-services-state-change) and [service helpers](../../func/services-state-change.sh). Installed, running and enabled are separate states. Check the `v-update-sys-rrd-*` family for graph data and `v-df-snapshot-*` for disk snapshots.

## Notifications and service events

For panel notifications, follow [creation](../../bin/v-add-user-notification), [listing](../../bin/v-list-user-notifications), [acknowledgement](../../bin/v-acknowledge-user-notification) and `top_panel` in [main.php](../../web/inc/main.php). System events use a separate [message center](../../bin/v-message-center-add) with severity, type, component and message in `data/message-center.log`. Service change detection compares snapshots of the first two columns from `v-list-sys-services`. Preserve those columns when changing the human-readable table. The [pre-upgrade](../../bin/v-unattended-upgrades-pre-hook) and [post-upgrade](../../bin/v-unattended-upgrades-post-hook) hooks also consume that output.
