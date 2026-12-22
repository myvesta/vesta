# myVesta tests

## Fix-specific regression tests

Keep standalone tests for specific fixes in [`test/test-after-concrete-fixes/`](test-after-concrete-fixes/). Run these individually when working on the affected behavior. The routine integration runner is [`test/run-all-tests.sh`](run-all-tests.sh).

From the repository root, run the DNS test to verify that legacy TXT records with literal apostrophes can be listed, suspended, unsuspended and changed in a temporary installation.

```bash
bash test/test-after-concrete-fixes/dns-config-variables.sh
```

Run `bash test/test-after-concrete-fixes/database-password-input.sh` to check that database creation, password changes and database user changes reject unsupported password characters before invoking the SQL client or writing panel records. The fixture also checks accepted passwords and an omitted password on user changes.

Run `bash test/test-after-concrete-fixes/backup-tar-status.sh` to check that changing or missing files in web, home and mailbox archives leave readable backups, and that fatal tar, gzip and sudo failures still abort. The fixture covers both local and linked mailboxes.

Run `bash test/test-after-concrete-fixes/domain-owner.sh` to check domain ownership scopes in an isolated fixture with a stubbed web owner lookup.

Run `bash test/test-after-concrete-fixes/mail-domain-directory.sh` to check direct links under a secondary home configured in `vesta.conf` at the mail, domain and mailbox levels, rejection of mismatched and indirect targets, and archive round trips for linked mailboxes in an isolated fixture.

Run `bash test/test-after-concrete-fixes/mail-account-records.sh` to compare exact Exim and Dovecot records on simulated Debian 12 and 13 installations. It covers creation, cPanel hash import, password and quota changes, suspension, reactivation, rebuild, unknown releases and internationalized domain paths.

On Debian with `idn` installed, run `bash test/test-after-concrete-fixes/mail-account-migration.sh` to check the Debian 13 converter against temporary tables. The tests cover mixed formats, suspension, IDN paths, backups, repeat runs, malformed input, links and rollback after concurrent edits. Running as root also exercises preservation of a different file owner.

Run `bash test/test-after-concrete-fixes/proxy-extensions.sh` to check proxy extension validation and HTTP and HTTPS template rendering in an isolated fixture.

Run `bash test/test-after-concrete-fixes/php-ini-disable-functions.sh` to check PHP-FPM INI edits, the `putenv` marker, skipped files and restart behavior with fixture configurations and a stubbed `systemctl`.

Run `bash test/test-after-concrete-fixes/web-domain-input.sh` to check valid web domain creation and listing, disk accounting under a secondary home configured in `vesta.conf`, and rejection of control characters before records or web server configuration change.

Run `bash test/test-after-concrete-fixes/wordpress-install-directory.sh` to verify that the WordPress installer rejects redirected document roots before setup and clears only the intended entries in an isolated fixture.

On Debian, run `bash test/test-after-concrete-fixes/website-clone-directory.sh` as root to check same-account and cross-account clones with real `rsync` permissions and fixture database commands. The test also checks that redirected destinations are rejected before import. Pass `--normal-only` to compare successful clones against an earlier version without running the rejection cases.

Run `bash test/test-after-concrete-fixes/panel-account.sh` to check panel worker configuration, sudoers templates, maintenance cron routing, archive selection and the rollback handler in a temporary tree. Test the actual account migration only on a disposable Debian installation.

Run `bash test/test-after-concrete-fixes/panel-backup-location.sh` on Debian to check the panel nginx `/backup/` location in both templates and the postinst update of existing configurations, including repeat runs and restoration after a failed nginx test. The fixture uses a stubbed `vesta-nginx`.

## PHP web tests

Keep PHP panel tests in [`test/web/`](web/). Run `php test/web/test-edit-web-letsencrypt.php` from the repository root to check that a Let's Encrypt validation failure reaches the web-domain editor when an existing FTP row is submitted unchanged. This test uses fixture commands and does not request a certificate or modify an account.

## Bash integration tests

`test-user.sh` runs a series of `v-*` commands on a myVesta development installation. After each command, it checks the result in the operating system, the panel configuration, or the affected service.

### Run the tests

Connect over SSH to your development server and run the script as `root`. Copy updated files from your checkout to the corresponding paths under `/usr/local/vesta/`. Apply any code changes you make while testing to your checkout so they can be committed. Keep SSH credentials outside the repository.

```bash
bash /usr/local/vesta/test/test-user.sh testacc testacc.example.test
```

Use a dedicated test account. The script deletes the named account at startup if its home directory already exists. The default username is `testacc`, and the default domain is the username followed by the server hostname.

The script creates the account with a random password. The optional third argument sets the password used by the later password-change test. If the argument is omitted or empty, the script generates a random replacement password.

The default run uses a self-signed certificate and passes `--SKIP_LE=1` to the WordPress installer. Pass `install-ssl` as the fourth argument to test Let's Encrypt issuance. Use a domain that can pass public ACME validation for both the domain itself and its `www` alias. To use a random replacement password with Let's Encrypt, pass an empty third argument.

```bash
bash /usr/local/vesta/test/test-user.sh testacc testacc.example.test '' install-ssl
```

Before creating the backup, the test sends a message to the domain's `info` mailbox through the local `sendmail` command. After five seconds, it checks for the matching `Message-ID` in the mailbox's Maildir `new/` directory.

### Test a restore

Run `test-restore.sh` after `test-user.sh` has created a backup. Pass the same username and domain to both scripts. For a clean restore, delete the dedicated test account after the backup completes.

```bash
bash /usr/local/vesta/test/test-user.sh testacc testacc.example.test
VESTA=/usr/local/vesta /usr/local/vesta/bin/v-delete-user testacc
bash /usr/local/vesta/test/test-restore.sh testacc testacc.example.test
```

The restore test selects the newest local archive for the exact username by modification time. It uses `/backup` or the configured `OVERRIDE_BACKUP_PATH`. After restoring it verifies the account profile, language, HTTPS and TLS, WordPress and its database, FTP account, final DNS TXT records, mailbox, and installed cron job.

### Add checks

1. Add the `v-*` command to `test-user.sh` and follow it immediately with `check_error "$?" 'v-command-name' </dev/null`. A CLI failure exits with the command's original status, even when the script runs in a terminal.
2. Call a function that verifies the result immediately after `check_error`. Define the function in `functions.sh` and pass the username, domain, and expected values it needs as arguments.
3. Reuse the small checks for directories, files, output lines, configuration records, and service responses. Add a helper when a new check can stand on its own.
4. Call `fail_test` when a check fails. State what was expected and where the check found the mismatch. Include the actual result when it is safe to print. The function writes to standard error and exits with status `1`. If you call a function through `$(...)`, propagate its exit status to the main script with `|| exit $?`.

The web check looks for the domain heading in `index.html` and in the HTTPS response, using the local DNS server to resolve the domain. The installed TLS files in the user's `conf/web` directory are `ssl.<domain>.crt`, `ssl.<domain>.key`, and `ssl.<domain>.pem`. The TXT check queries the local DNS server with `dig @0` and compares the entire record value. The update uses the record ID from the zone configuration and checks that the old value is gone. The WordPress check reads `DB_NAME` from `wp-config.php`, opens that database in MySQL, and verifies the installation with WP-CLI. Other checks cover Unix accounts, the user's language and password, the mailbox, the installed crontab, web favourites, and the contents of the registered backup archive.
