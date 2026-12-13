# Stored data and compatibility

[Knowledge index](README.md) · [CLI](cli.md) · [Services](services.md)

## Find a record

Start at `$VESTA/data/users/<user>/` (usually `$USER_DATA`). [v-add-user](../../bin/v-add-user) initializes the account. Single objects such as `user.conf` typically have one assignment per line. Collections usually have **one full object per physical line**. For example, these are partial, synthetic excerpts, unsuitable as complete input files.

```text
PACKAGE='default'
U_WEB_DOMAINS='1'
```

```text
DOMAIN='site.example.test' IP='192.0.2.10' ALIAS='www.site.example.test' SSL='yes' SUSPENDED='no'
```

| File | Identity and responsibility |
| --- | --- |
| `user.conf` | Profile, copied package settings, limits, templates, usage, suspension, contact and account metadata |
| `web.conf` | `DOMAIN` with `IP`, `ALIAS`, `TPL`, `SSL`, `SSL_HOME`, `LETSENCRYPT`, `BACKEND`, `PROXY`, `PROXY_EXT`, FTP and stats fields |
| `dns.conf` and `dns/<domain>.conf` | Zone metadata per `DOMAIN` and individual records by numeric `ID` inside the zone |
| `mail.conf` and `mail/<domain>.conf` | Domain settings and accounts by `ACCOUNT`. Related key files can also exist |
| `db.conf` | Full `DB` name, `DBUSER`, host, engine, charset, usage and account state |
| `cron.conf` | Job by `JOB` with schedule, encoded `CMD` and suspension state |
| `backup.conf` and `backup-excludes.conf` | Registered backups and optional exclusions. See [recovery](recovery.md) |
| `favourites.conf` | Per-section list of identifiers. A missing file can represent an empty list |
| `notifications.conf` | Per-account notifications with `NID`, `TOPIC`, `NOTICE`, `TYPE` and `ACK`. Check the `NOTIFICATIONS` flag in `user.conf` too |
| `history.log` and `stats.log` | Action history and historical statistics |

`TIME`, `DATE` and `SUSPENDED` recur across collections. Lists can depend on field order, delimiters, case, empty strings and literal markers. Before adding a field, find all writers, readers and older rows that omit it. Check one-object and many-object listing, edits, rebuilds, search, deletion and restore. Some scripts use fixed-position text processing.

## Choosing the reader

- [parse_config_variables in main.sh](../../func/main.sh) reads literal assignments. Pass a quoted record, e.g. `parse_config_variables "$line"`. Preserve whitespace with `IFS= read -r`. Unquoted command substitution can split values and expand filenames. For a known single-object file, pass its contents as one quoted argument.
- The parser accepts single-quoted parts, unquoted words, escaped separators, whitespace and semicolon separators, and comments at token boundaries. Double-quoted assignments require `PARSE_DOUBLE_QUOTES_VAR`. It processes assignments in order and writes **global** variables with `declare -g`. Clear optional fields between records. A successful return does not guarantee all required keys were present. Use a schema-specific reader for constrained or externally supplied data.
- Keep data literal. Do not introduce `eval` or source user-controlled records. Some historical call sites still source files. Use fixed field lists, validate identifiers, then use Bash indirect expansion where needed. Preserve spaces, zero, empty values and literal punctuation.
- `get_object_value 'web' 'DOMAIN' "$domain" '$SSL'` reads a field. The fourth argument is the literal name including a dollar sign. `update_object_value` takes the replacement as argument five. `add_object_key` inserts a missing key before a named field. `list_objects` and `search_objects` use bare output names such as `DOMAIN`. Check selector uniqueness. An update to an absent key needs an explicit default or initialization.
- [IP helpers](../../func/ip.sh) also accept literal field names such as `'$OWNER'`. [Global search](../../bin/v-search-object) and [user search](../../bin/v-search-user-object) use explicit fields and handle output escaping. Test raw stdout and JSON decoding separately from Markdown presentation.

## Formats with their own rules

**DNS.** `parse_dns_record` or `parse_config_variables --dns-record "$line"` reads a strict record. Fields include `ID RECORD TYPE PRIORITY VALUE [TTL] SUSPENDED TIME DATE`. The optional TTL goes into `DNS_RECORD_TTL` so a record cannot overwrite the zone default for subsequent records. Legacy values may contain apostrophes. `write_dns_record` stores them as `%quote%`. Preserve the optional TTL and standard tail when rewriting. Check the [DNS fixture test](../../test/test-after-concrete-fixes/dns-config-variables.sh).

**Cron.** `read_cron_record` recognizes a fixed layout with five schedule fields and a single-line command. `sync_cron_jobs` decodes `%quote%` and `%dots%` when writing active jobs. Validate the schedule separately from the command. A stored job and a currently installed job can differ during suspension.

**Favourites.** [favourites.sh](../../func/favourites.sh) defines allowed sections, validates identifiers by section and accepts a limited legacy representation. Updates lock the account data directory, load values, write a temporary file there and replace `favourites.conf`. Locking the directory keeps a stable lock across replacement. Coordinate [add](../../bin/v-add-user-favourites), [delete](../../bin/v-delete-user-favourites), [list](../../bin/v-list-user-favourites) and the PHP session cache in `get_favourites()`. Test two consecutive edits and preservation of unrelated sections.

**When extending a format**, define the missing-field default first. Write one old and one new record, read both orders in the same process, edit just one, then verify the other is unchanged. Test export and restore before making a previously optional field mandatory.
