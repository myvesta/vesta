# Administrative commands

[Knowledge index](README.md) · [Command catalog](commands.md) · [Record formats](records.md)

## Read a command in execution order

Most commands are Bash scripts. Check the shebang first. [v-file-replace-string](../../bin/v-file-replace-string) uses PHP and [v-store-fs-upload](../../bin/v-store-fs-upload) uses Python. [v-php-func](../../bin/v-php-func), `v-grep` and `v-sed` bridge to [PHP](../../func/bash-to-php-interpreter.php) and [literal string helpers](../../func/string.php). They have their own argument and stdin conventions.

1. **Header and arguments.** Follow the [script style guide](../../.cursor/rules/myvesta-script-structure.mdc) for `# info:`, `# options:`, Variable&Function, Verifications, Action and Vesta sections. Compare the header, actual positional assignments, `check_args` and a real caller. Preserve positions, including empty placeholders. Bash `${2-default}` defaults only when absent, while `${2:-default}` also defaults on an empty string.
2. **Bootstrap.** Set lowercase inputs such as `user` and any `HIDE` index before sourcing [main.sh](../../func/main.sh). It sets `BIN`, `USER_DATA=$VESTA/data/users/$user`, `HOMEDIR`, `BACKUP`, `WEBTPL` and `DNSTPL`, imports [error.sh](../../func/error.sh) and builds `ARGUMENTS` immediately. Recompute the data path when iterating over users. The default for `VESTA` applies only once main.sh is reached. Some scripts need the environment to find it, others use absolute includes. A checkout alone is insufficient to run them.
3. **Helpers.** Load only needed libraries such as [domain.sh](../../func/domain.sh), [ip.sh](../../func/ip.sh), [db.sh](../../func/db.sh) or [rebuild.sh](../../func/rebuild.sh) and the system settings in `$VESTA/conf/vesta.conf`. Helpers often read or set caller variables. Check for implicit inputs, including `domain_idn`, `local_ip`, `template`, `restart` and uppercase fields.
4. **Verification.** Normalize domain and alias inputs where appropriate. `check_args` checks minimum argument count only. Validate required non-empty values, formats, service availability, user state, object ownership and uniqueness, package limits and paths before changing state. Check all public entry points even if PHP also validates them.
5. **Action and bookkeeping.** Follow a neighboring operation's ordering. Coordinate OS changes, record writes, counters, service reloads, history and event logs. A failure halfway through a sequence can leave partial changes. Decide what a retry should do and how to undo only the changes made by this invocation.

## Helpers worth knowing

| Need | Behavior to check in main.sh |
| --- | --- |
| Format | `is_format_valid 'user' 'domain'` accepts variable **names** and dispatches by name. Most empty values are skipped. Schedule fields have special handling. A new name needs a matching case or an explicit validator |
| Service and object state | `is_system_enabled`, `is_object_valid`, `is_object_new`, `is_object_unsuspended` and `is_object_suspended`. Use subsystem helpers for cross-object checks |
| Limits and counters | `is_package_full` checks named resources. `increase_user_value` and `decrease_user_value` update usage. Check IP and database host counters separately |
| Error handling | `check_result "$?" "message"` immediately after the operation exits on failure and logs it. A third argument replaces the status. `SILENT_MODE` and `REDIRECT_ERROR_TO_STDERR` affect diagnostics |
| Logs | `log_history` writes per-account history. `log_event "$OK" "$ARGUMENTS"` writes success to system.log. Nonzero statuses go to error.log. `HIDE=N` conceals one positional argument in that event string only |

`OK=0`. Common failures include `E_ARGS=1`, `E_INVALID=2`, `E_NOTEXIST=3`, `E_EXISTS=4`, `E_SUSPENDED=5`, `E_LIMIT=8`, `E_FORBIDEN=10` (existing spelling), `E_DISABLED=11`, `E_PARSING=12`, `E_DISK=13`, `E_DB=17` and `E_RESTART=20`. Keep existing public status and output contracts. Avoid putting sensitive values into diagnostics, history, queue files or process arguments. Some commands accept stdin or temporary files. Verify both ends before changing that convention.

## Command contracts

- [v-list-web-domains](../../bin/v-list-web-domains) takes `USER [FORMAT]`. Its default `shell` table, `plain` fields, `csv` rows and `json` object have distinct consumers. The JSON object is keyed by domain and includes uppercase fields with many numeric values represented as strings. Compare [single](../../bin/v-list-web-domain) and plural implementations. Keep machine output free of progress text.
- [v-add-web-domain](../../bin/v-add-web-domain) takes `USER DOMAIN [IP] [RESTART] [ALIASES] [PROXY_EXTENSIONS]`. The fourth argument really controls restarts. The shared `format_domain` and `is_domain_format_valid` helpers reject control characters with `E_INVALID`, including any trailing newline that normalization could trim. [v-add-dns-domain](../../bin/v-add-dns-domain) has eight nameserver slots before its twelfth argument. [v-add-domain](../../bin/v-add-domain) demonstrates the placeholders.
- [handle_parameters.sh](../../func/handle_parameters.sh) handles `--NAME=VALUE` for selected scripts. Check actual spelling, case and use in the command. Only pass explicitly supported names. For example [v-install-wordpress](../../bin/v-install-wordpress) reads `domain` positionally and uses named settings including `--SKIP_LE=1`. Do not infer positional support from its usage text alone.
- [v-add-database-host](../../bin/v-add-database-host) reads the maximum count at position six. `UNUSED` in the catalog denotes a positional gap. [v-list-web-templates](../../bin/v-list-web-templates) reads the format in position one.

## Deferred work and reloads

[v-restart-web](../../bin/v-restart-web) returns early for `no`, queues `scheduled` or an omitted value with `SCHEDULED_RESTART=yes`, and otherwise tries a reload with restart fallback for a local server. Read each service wrapper before assuming the same behavior. A coordinator can suppress intermediate reloads and perform them once at the end. Template hooks may still restart FPM independently.

[v-update-sys-queue](../../bin/v-update-sys-queue) dispatches `restart`, `webstats`, `backup`, `disk`, `traffic`, `dns-cluster` and `letsencrypt`. Files under `$VESTA/data/queue/*.pipe` contain shell commands run by Bash. Keep writers privileged and arguments constrained. Check who adds each entry, the scheduler, whether the job persists or removes itself, and what a repeated run does. For example, the installer adds recurring admin cron jobs and a completed backup removes its queued task. Check actual service state after processing. A successful enqueue alone says nothing about completion.
