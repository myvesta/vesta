# myVesta developer knowledge

myVesta is a Debian hosting panel derived from VestaCP. The [PHP panel](../../web/) and scripts call [administrative commands](../../bin/), mostly Bash. Commands coordinate Linux accounts, service configuration and a file-based panel data store. The SQL servers managed by the panel hold customers' databases. The panel tracks those databases in its own records.

## Pick a starting point

| Task | Read first | Useful source |
| --- | --- | --- |
| Find a command, purpose or parameter order | [Command catalog](commands.md) | [bin](../../bin/) |
| Map repository paths to a server, install or upgrade | [Runtime and delivery](runtime.md) | [Debian installer](../../install/vst-install-debian.sh) |
| Add a command, validation, logging, output or queued work | [CLI conventions](cli.md) | [main.sh](../../func/main.sh) |
| Change a stored field, parser, search or favourite | [Data formats](records.md) | [favourites.sh](../../func/favourites.sh) |
| Work on users, packages, IPs, DNS, mail, DB, cron or firewall | [Service map](services.md) | [rebuild.sh](../../func/rebuild.sh) |
| Change a site, template, TLS, FPM pool, stats or WordPress | [Web hosting](hosting.md) | [domain.sh](../../func/domain.sh) |
| Change a page, API call, dialog or background action | [Panel and AJAX](panel.md) | [PHP bootstrap](../../web/inc/main.php) |
| Change backup, restore or migration | [Account recovery](recovery.md) | [v-restore-user](../../bin/v-restore-user) |
| Plan a feature or add coverage for a command | [Development and tests](development.md) | [test](../../test/) |

## Trace one operation

1. Find the caller. For example, [add web](../../web/add/web/index.php) calls several commands. [v-add-domain](../../bin/v-add-domain) is a separate CLI coordinator.
2. Read the relevant command, its sourced helpers and the record it writes. Check the same object's list, change, suspend, delete and rebuild paths.
3. Identify the generated service files and how changes become active. Some operations defer reloads or run in another process.
4. Verify the stored value **and** the visible result. A website must still serve the correct content after a rebuild. A mailbox must receive mail. An archive must restore.

For a focused lookup from the repository root, use `rg 'web-domain.*ssl' docs/knowledge/commands.md` or `rg -n -F 'v-add-web-domain ' bin web func test`. Search installation and upgrade sources separately when changing defaults. Avoid reading the whole catalog or fixture tree into context.

## Keeping this useful

Current executable code and its tests take precedence over these notes. The [Cursor rules](../../.cursor/rules/) explain conventions and the [sample Linux tree](../../example-of-linux-root-folder/) shows file shapes. They can reflect earlier versions. Update the smallest relevant page when behavior changes. Link to the implementation and use synthetic values such as `site.example.test`. For changes to this index or catalog, see [maintenance](development.md#maintaining-the-knowledge-base).
