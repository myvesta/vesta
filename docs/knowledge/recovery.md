# Backups, restoration and transfers

[Knowledge index](README.md) · [Records](records.md) · [Test workflow](development.md)

## Choosing a path

| Goal | Entry point |
| --- | --- |
| Queue one account | [v-schedule-user-backup](../../bin/v-schedule-user-backup) or [v-schedule-user-restore](../../bin/v-schedule-user-restore) via `data/queue/backup.pipe` |
| Back up directly | [v-backup-user](../../bin/v-backup-user) for one account, [v-backup-users](../../bin/v-backup-users) for the account loop |
| Change timing or data volume | Compare [immediate](../../bin/v-backup-user-now) and [empty](../../bin/v-backup-user-empty) wrappers. Empty mode omits or substitutes payloads and is unsuitable as a full data backup |
| Restore account data | [v-restore-user](../../bin/v-restore-user) plus [rebuild helpers](../../func/rebuild.sh) |
| Move between installations | [v-transfer](../../bin/v-transfer) and [SSH/rsync helpers](../../func/remote-ssh-rsync.sh). Check [normalization](../../bin/v-normalize-restored-user) for nameservers and IPs |
| Move within a server | Compare [site clone](../../bin/v-clone-website) and [domain and database move](../../bin/v-move-domain-and-database-to-account) |

After [panel account migration](runtime.md#panel-service-account), local archives are owned by `adminmyvesta:<user>` with mode 0640. The panel nginx serves downloads through its internal `/backup/` location. That location must use `alias /backup/;`, because `root /;` resolves to the nginx prefix on nginx 1.31.11. The `vesta` package postinst updates existing configurations. Migration transfers matching single-link archives owned by `admin` there and preserves the account group. Check separate storage paths manually.

The default local directory is `/backup`. Check `BACKUP`, `OVERRIDE_BACKUP_PATH`, storage target, package retention (`BACKUPS`), exclusions, disk and load checks, and any allowed time window. A queued job, a registered backup and an available archive are three separate facts. The scripts have local and remote storage branches. The test suite expects a local archive.

The `backup.pipe` queue stores one Bash command per line. [v-update-sys-queue backup](../../bin/v-update-sys-queue) runs one job at a time and removes its entry as soon as the command returns, regardless of exit status. Check `log/backup.log` or `log/restore.log` for the outcome. Queue changes use a shared file lock, and the worker marks the current entry so it can distinguish it from an identical job added later. If the worker is interrupted before removing the entry, a later run can resume it.

## Read the archive as a set of containers

[v-backup-user](../../bin/v-backup-user) creates a staging tree, assembles a timestamped `<user>.YYYY-MM-DD_HH-MM-SS.tar`, handles configured storage, registers a row in `backup.conf` and updates counts. It selects files explicitly. Adding an account file does not automatically include it.

| Typical member or subtree | Purpose |
| --- | --- |
| `./vesta/user.conf`, `./vesta/ssl/`, `./pam/` | Profile, TLS material and authentication-related data. Optional history, statistics and exclusions can also be present |
| `./web/<domain>/vesta/web.conf`, `conf/` and `domain_data.tar.gz` under that domain | Per-site record, service configuration and site payload |
| `./dns/<domain>/vesta/` | Zone row and the domain's record file |
| `./mail/<domain>/vesta/` and `./mail/<domain>/accounts.tar.gz` | Domain and account settings, related keys and mailbox data where included |

Mail backups store data from an approved HDD mailbox link under the mailbox name in `accounts.tar.gz`. Restore into an existing approved link writes inside its verified destination and preserves the link. On a fresh layout the same archive can restore into ordinary local directories. See the [secondary mail storage rules](services.md#mail).
| `./db/<database>/vesta/db.conf` and `<database>.<type>.sql.gz` under that database | Database definition and SQL dump |
| `./cron/cron.conf` | Stored jobs for subsequent synchronization |
| `./user_dir/<name>.tar.gz` | Additional selected home entries |

The outer tar and its compressed members have separate formats and failure modes. Keep archive member names literal, check errors through pipelines, and distinguish empty, excluded and absent payloads. Mail backup selects real account directories. Home and mail payload operations use the hosting identity inside verified directories. Preserve the secondary mail disk layout, spaces and literal punctuation in filenames. Do not copy real archives or extracted account data into fixtures.

When creating web, mailbox or home-entry archives, GNU tar warns about unreadable or missing input and continues with the readable files. A home entry with no readable contents can have an empty tar inside the account backup. Files modified during the read can differ from their live versions. Directory verification failures, fatal tar errors and compression failures still abort the backup.

## Restore order and checks

`v-restore-user USER BACKUP [WEB] [DNS] [MAIL] [DB] [CRON] [UDIR] [NOTIFY]` can create a missing account or work with an existing one. Inspect selectors for each subsystem. For example, web and mail support an empty value or `*` for all, `no` to skip or a comma-separated selection. Keep positions when selecting later components.

1. Resolve local or remote storage, check availability and capacity, and create temporary workspace. A missing account uses the stored profile, SSL data and `rebuild_user_conf`.
2. Follow the web, DNS and mail branches separately. They restore metadata and invoke subsystem rebuild helpers. DNS uses a dedicated record reader. Mail rebuild generates [`passwd` and `accounts`](../diff-deb12-deb13/mail-accounts.md) from the restored panel records using the destination Debian release. Mailbox contents are restored separately.
3. Database restore reconstructs the engine-specific definition and imports the dump. Cron restore synchronizes the installed crontab. Extra home entries are extracted under the account identity. The script also prepares `tmp/`, handles notification and cleanup and refreshes counters.
4. For a new feature, compare source state, archive membership and the restored result. Test a clean restore and a selective restore that leaves unrelated data intact. Retain compatibility with older archives missing the new field. See [test-restore.sh](../../test/test-restore.sh) and [archive checks](../../test/functions.sh).
