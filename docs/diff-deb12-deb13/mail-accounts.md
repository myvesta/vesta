# Mailbox records on Debian 12 and 13

[Inventory](README.md) · [Exim](exim.md) · [Dovecot](dovecot.md)

[Mail account creation](../../bin/v-add-mail-account) selects the format using [the Debian major version](../../bin/v-get-debian-version). For Exim the branch below 13 writes seven fields. The branch for 13 and later writes eight. Both the eight-field row and the companion five-field row below match the structure observed on Debian 13.

## `/home/<user>/conf/mail/<domain>/passwd`

One line per mailbox, separated by colons. These synthetic rows describe the same mailbox with a 250 MB quota. `<hash>` stands for the entire stored password field, including its scheme prefix.

**Debian 12**

```text
info:<hash>:test:mail::/home/test:250
```

**Debian 13**

```text
info:<hash>:test:mail::/home/test/mail/site.example.test/info:250:userdb_quota_storage_size=250M
```

| Field | Debian 12 | Debian 13 |
| --- | --- | --- |
| 1 | Local part, here `info` | Same local part, without the domain |
| 2 | Password value, e.g. a hash prefixed with `{MD5}` | Preserve verbatim, including a `SUSPENDED` marker if present |
| 3 | Hosting account, here `test` | Same owner, distinct from the mailbox name |
| 4 | Group `mail` | Same group |
| 5 | Empty | Still empty. Preserve the double colon after `mail` |
| 6 | Hosting home `$HOMEDIR/<user>` | Full mailbox directory `$HOMEDIR/<user>/mail/<domain_idn>/<account>` |
| 7 | Numeric quota in MB | Same number without a unit |
| 8 | Absent | `userdb_quota_storage_size=<quota>M` with the same number and a literal uppercase `M` |

The panel stores `QUOTA='unlimited'` in `$VESTA/data/users/<user>/mail/<domain>.conf`. The service row ends in `:0` on Debian 12 and `:0:userdb_quota_storage_size=0M` on Debian 13. The path changes in both the limited and unlimited cases. The domain comes from the containing domain configuration. Creation uses its ASCII storage name for internationalized domains. The path is the logical mailbox directory even when storage is linked to a secondary disk.

## `/home/<user>/conf/mail/<domain>/accounts`

Five fields on both releases. The local part occurs twice, followed by the owner, group and path. Only field 5 changes. There is no empty field, password or quota here.

```text
info:info:test:mail:/home/test
info:info:test:mail:/home/test/mail/site.example.test/info
```

[Domain creation](../../bin/v-add-mail-domain) links `/etc/exim4/domains/<domain_idn>` to the domain's configuration directory. These are two views of the same records. The reference tree represents the links as matching copies. A domain with no mailboxes has empty files.

## Why the two formats must match the service configuration

- [Debian 12 Dovecot](../../install/debian/12/dovecot/conf.d/10-mail.conf) builds `maildir:%h/mail/%d/%n` from the hosting home. [Debian 13 Dovecot](../../install/debian/13/dovecot/conf.d/10-mail.conf) uses `mail_driver = maildir`, `mail_home = ~` and `mail_path = ~`. Its [passdb and userdb](../../install/debian/13/dovecot/conf.d/auth-passwdfile.conf.ext) read the same file. Field 6 already points to the Maildir, and field 8 supplies the quota setting.
- [Debian 12 Exim](../../install/debian/12/exim/exim4.conf.template) appends the domain and local part under `mail/`. [Debian 13 Exim](../../install/debian/13/exim/exim4.conf.template) uses field 6 directly for delivery and appends only `/.Spam` for spam. Exim's `lsearch` consumes the first field as the key, so `extract{5}` and `extract{6}` refer to fields 6 and 7 of the complete line. Exim still appends `M` to the numeric quota.
- Using a seven-field row with the new templates directs delivery to the hosting home. Applying the old path expansion to an eight-field row duplicates the mailbox suffix.

## Writers and existing installations

[`write_mail_account_records`](../../func/domain.sh) formats the two files for the destination release. Creation and [domain rebuild](../../func/rebuild.sh) append both records. [Rebuild](../../bin/v-rebuild-mail-domains) and [restore](../../bin/v-restore-user) use the same domain helper, which selects active accounts. [cPanel import](../../bin/v-import-cpanel-backup) changes the password hash after creation, preserving the generated paths and quota.

[Password changes](../../bin/v-change-mail-account-password), [quota changes](../../bin/v-change-mail-account-quota), [suspend](../../bin/v-suspend-mail-account) and [unsuspend](../../bin/v-unsuspend-mail-account) replace the selected `passwd` row. On Debian 13 and later they also repair a stale or missing `accounts` row. Earlier releases leave `accounts` alone on these updates. Suspension writes `SUSPENDED` in field 2 and keeps the hash in panel metadata for reactivation.

## Convert existing files after the upgrade

Installing the commands does not convert existing records. Run [the Bash migration](../../upd/convert_mail_accounts_debian13.sh) manually as root. It uses `awk`, GNU coreutils, `flock` and, for internationalized domains, `idn`. The default preview leaves the mail tables untouched. Both modes use a private temporary directory under `/root` for validation.

```sh
bash /usr/local/vesta/upd/convert_mail_accounts_debian13.sh --dry-run
```

Use the Debian 13 Exim and Dovecot configurations with the converted files. Keep delivery, authentication and panel mailbox changes paused during the switch. The migration locks out other runs of the same script. It does not stop services or lock out other writers.

```sh
bash /usr/local/vesta/upd/convert_mail_accounts_debian13.sh --apply
bash /usr/local/vesta/upd/convert_mail_accounts_debian13.sh --dry-run
```

`--apply` requires Debian 13. The final preview should report zero pending files and rows. The script scans `/home/*/conf/mail/*/` directly, including suspended domains without Exim links. It converts the existing rows independently, preserving hashes, suspension markers, numeric quotas and order. It also corrects the Unicode mailbox path left by earlier password or quota changes. Empty and already converted files stay untouched. It neither reconstructs missing mailboxes nor changes panel metadata, links or message storage.

Both tables must be present when either exists. Missing files, duplicate accounts within one table, inconsistent quota extensions, unexpected paths or linked tables stop validation before any writes. An error identifies the affected file without printing password fields. Review the reported problem and repeat the preview.

Before replacing any files, the script saves the originals that will change under a private `/root/myvesta-mail-deb13-*/home/<user>/conf/mail/<domain>/` tree. It prints the backup directory. Protect it as password material. Each replacement is atomic and retains the file owner, group and mode. The whole set is not atomic. On a write failure the script attempts to restore completed replacements and reports files requiring manual attention. If interrupted, compare the affected files with the backup before retrying. A manual rollback must use the matching service configuration and preserve file ownership and permissions.
