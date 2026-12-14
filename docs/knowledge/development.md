# Developing and testing a feature

[Knowledge index](README.md) · [Integration test instructions](../../test/README.md) · [Command catalog](commands.md)

## Before editing

Identify the caller, the owning record and the observable effect. Search by exact command name and by field name. For example, to trace web FTP settings from the repository root, use

```sh
rg -n -F 'v-add-web-domain-ftp' bin web test
rg -n -w 'FTP_PATH' bin func web
rg -n 'resolve_web_ftp_path|rebuild_web_domain_conf' func
```

[v-add-web-domain-ftp](../../bin/v-add-web-domain-ftp) is a useful example of a feature spanning layers. It constructs a prefixed Unix login, shares the site's UID, resolves the home path through `resolve_web_ftp_path` and updates the domain record. `FTP_USER`, `FTP_MD5` and `FTP_PATH` are parallel colon-separated lists. The writer can insert a missing `FTP_PATH` field in older rows. Changing a path or deleting the middle account must preserve alignment. Check [change](../../bin/v-change-web-domain-ftp-path), [delete](../../bin/v-delete-web-domain-ftp), list output, rebuild and restore. Verify the actual Unix login's home and identity.

## Review by change type

| Change | Follow through |
| --- | --- |
| New CLI operation | Add accurate `# info:` and `# options:`. Check argument order, validation, errors, logging, installed permissions, sudo callers and catalog. Preserve existing output contracts |
| Stored property | Define its default on old rows, update add/edit and list paths, then cover rebuild, import, restore and removal. Check counters, limits and suspension if relevant |
| Page or dialog | Trace [roles, templates and AJAX](panel.md). Include translations, confirmation, errors and effective-user checks. Test as an ordinary account and in the relevant admin views |
| Template or service setting | Compare [installer, package updates and downloadable tools](runtime.md#how-changes-reach-installations). Check fresh and existing configurations, repeated rendering, service activation and persistence |
| File operation | Identify the owning account and filesystem. Keep paths and filenames literal, validate directory components, use the intended OS identity and preserve modes. Check empty directories, ordinary files and legitimate storage layouts |
| Background work | Check scheduling, duplicate requests, output, completion status, failures, retries and cleanup. Verify the resulting service state |

Use the project's Bash conventions and existing helpers for Linux tasks. Match the interpreter of the edited file. Keep executable scripts in LF format and preserve executable modes. Avoid applying repository-wide formatting changes.

## Test levels

**Static and isolated checks.** From the repository root, use `bash -n` on each changed Bash file separately, `php -l` on PHP controllers and PHP-bearing templates, and `node --check` on compatible JavaScript. Syntax checks do not exercise sourced libraries or validate a service configuration. Run `git diff --check` and inspect untracked files too.

- Keep PHP panel tests in [`test/web/`](../../test/web/). See the [PHP web test instructions](../../test/README.md#php-web-tests) for the command to run the web-domain editor regression test.
- Keep standalone regression tests for specific fixes in [`test/test-after-concrete-fixes/`](../../test/test-after-concrete-fixes/). The [DNS test](../../test/test-after-concrete-fixes/dns-config-variables.sh) builds a temporary installation, redirects fixed includes and stubs IDN and DNS restart commands. See the [run command](../../test/README.md#fix-specific-regression-tests).
- [test/compare-config-variables.sh](../../test/compare-config-variables.sh) compares the parser with historical shell behavior on `*.conf` files below `conf/` and `data/`. **The comparison executes input through eval.** Use only a trusted, reviewed, disposable fixture directory passed explicitly. Never use live, uploaded or unreviewed data. Do not publish raw output.
- Setting `VESTA` alone cannot isolate a script that uses absolute paths or system commands. For a new fixture test, isolate filesystem, service, identity and command dependencies first.

**Integration checks.** [test/](../../test/) is the home for further `v-*` coverage. Follow [its README](../../test/README.md) on a disposable Debian myVesta installation with the matching versions of commands, helpers and tests. Both [test-user.sh](../../test/test-user.sh) and [test-restore.sh](../../test/test-restore.sh) **delete the named account if its home directory exists**. Use a dedicated test identity. Confirm the backup before starting restore. Run the scripts separately and check each status. [run-all-tests.sh](../../test/run-all-tests.sh) currently exits zero unconditionally.

1. The creation test exercises the account, language, combined domain, TLS, WordPress and database, FTP, TXT updates, mailbox, cron, password and favourites. It creates the account with a random password and uses the optional third argument as the replacement password, generating one if the argument is omitted or empty. The default uses a self-signed certificate. Pass `install-ssl` as the fourth argument with a publicly validatable domain and www alias.
2. The script sends a local message, checks the exact Message-ID in Maildir `new/` after a short wait and creates a backup. It prints the final account password. Keep test output private. Run these tests serially because the message identifier uses a shared temporary file.
3. The restore test uses the same account and domain. `find_latest_user_backup` checks the exact username and timestamp pattern, then compares modification times. Verification includes restored profile, language, site and TLS, WordPress database, FTP, DNS, mailbox, delivered message and installed crontab.

## Adding the next command test

Use the insertion point before backup in `test-user.sh` for a change that should survive restore. Put a small reusable assertion in [functions.sh](../../test/functions.sh). For example, the current language check follows this pattern.

```bash
v-change-user-language "$username" 'en'
check_error "$?" 'v-change-user-language' </dev/null
check_user_language "$username" 'en'
```

Capture the status immediately. Redirecting stdin on `check_error` prevents the interactive error menu from consuming input. Use `fail_test` for a mismatch and propagate a failing command substitution with `|| exit $?`. Verify an independent consequence such as a service response, complete configuration row or actual file mode. Add a failure case that checks prior state is preserved. If the result belongs in a backup, extend archive checks and `test-restore.sh` as well.

## Maintaining the knowledge base

- Keep the [index](README.md) small. Change the affected page alongside behavior. Document why a detail matters and link to the owning source. Prefer stable file and function names to line numbers.
- [catalog.mjs](catalog.mjs) reads `bin/` without executing commands. Review actual positional assignments and callers before changing header metadata or a manual exception. Run `node docs/knowledge/catalog.mjs` and `node docs/knowledge/catalog.mjs --check` from the repository root. The check compares generated Markdown with the committed file in the working tree. It cannot infer a behavioral change behind unchanged metadata.
- Review the diff for working links, stale exceptions and private information. Keep examples synthetic. Never copy hostnames, credentials, key material, private issue details or command transcripts from a real installation.
