# Runtime layout and delivery

[Knowledge index](README.md) · [Service map](services.md) · [Web hosting](hosting.md)

For an existing Bookworm installation, see the [Debian 12 to 13 upgrade walkthrough](../diff-deb12-deb13/deb12-to-13.sh) and [configuration inventory](../diff-deb12-deb13/README.md). The walkthrough requires manual checks between commands.

## Two roots in one checkout

Use `$VESTA` for the installation, normally `/usr/local/vesta`. In these notes `<user>` and `<domain>` are placeholders. The working tree contains both source and an illustration of a configured system.

| Repository | Installed meaning |
| --- | --- |
| [bin](../../bin/), [func](../../func/), [web](../../web/) | `$VESTA/bin` commands, `$VESTA/func` shared functions, `$VESTA/web` control panel document root |
| [example-of-linux-root-folder](../../example-of-linux-root-folder/) | Debian 13 reference layout. Treat this directory as `/` for path lookup. Its `usr/local/vesta/` overlaps the source mapping above. See the [Debian 12 to 13 inventory](../diff-deb12-deb13/README.md) for release inputs and generated files |
| [Sample panel directories](../../example-of-linux-root-folder/usr/local/vesta/) | Runtime `conf/` and `data/` absent from the source root |
| [Sample home layout](../../example-of-linux-root-folder/home/) | `/home/<user>/web/` and `mail/` contain hosted data. `conf/` contains per-user service configuration. `tmp/` holds working data |
| [Sample system configuration](../../example-of-linux-root-folder/etc/) | System services read `/etc/` configuration, including references to generated files in home directories |
| [Sample variable data](../../example-of-linux-root-folder/var/) | Service data under `/var/`. Actual logs, spools and installed applications depend on the system |
| [install](../../install/), [src](../../src/), [upd](../../upd/), [test](../../test/) | Installation, distribution, maintenance and development sources. Check the package manifest or deployment before assuming these are installed |

For example, consult `bin/v-add-web-domain` for the writer, `example-of-linux-root-folder/usr/local/vesta/data/templates/web/` for an installed template layout, and `example-of-linux-root-folder/home/` for examples of generated files. Make product changes in the writer or shipped template. The sample is incomplete and can carry sensitive-looking data. Do not deploy it, execute it or paste its values into public examples.

## Which file matters?

- **Server choices** live in `$VESTA/conf/vesta.conf`. Look up `WEB_SYSTEM`, `PROXY_SYSTEM`, `WEB_BACKEND`, `DNS_SYSTEM`, `MAIL_SYSTEM`, `DB_SYSTEM`, `CRON_SYSTEM` and backup settings before assuming a stack. Check the command's conditions for empty, disabled and remote services.
- **Secondary home storage** defaults to `ADDITIONAL_HOME_MOUNT_POINT='/hdd/home'` in [main.sh](../../func/main.sh). Set `ADDITIONAL_HOME_MOUNT_POINT='/mnt/storage/home'` in `$VESTA/conf/vesta.conf` to use another physical absolute path. Commands load the configuration after the defaults. The setting supplies the base path for [mail storage links](services.md#mail), secondary data moved by [domain ownership changes](../../bin/v-change-domain-owner), secondary account and domain deletion, [web disk accounting](../../bin/v-update-web-domains-disk) and [garbage cleanup](../../bin/v-clean-garbage). Existing mail links must match the configured path.
- **Panel state** lives under `$VESTA/data/`. Follow `packages/`, `ips/`, `users/`, `templates/`, `firewall/` and `queue/`. See [records](records.md) for field semantics. Treat connection files, keys and password material as private.
- **Service output** includes virtual hosts, zone files, mail service tables and installed crontabs. Rebuilding can replace output. Actual site files, database contents and messages require separate preservation.
- **Observability** starts at `$VESTA/log/system.log`, `error.log` in the same directory and `data/users/<user>/history.log`. Check service logs and the relevant queue for deferred operations. Domain logs commonly live under `/var/log/<service>/domains/`.
- **Panel versus hosted sites** matters when tracing configuration. The panel has its own nginx and PHP distribution under `$VESTA`, commonly on port 8083. Check [panel port changes](../../bin/v-change-vesta-port), [panel PHP defaults](../../src/deb/for-download/php/php.ini) and [panel bootstrap](../../web/inc/main.php). A hosted site's PHP version and HTTP listener are separate.

## Panel service account

The Debian installer creates `adminmyvesta` as a locked system user with its own group, no home directory and a nologin shell. The panel nginx and PHP-FPM workers and both ends of the FPM socket use this identity. Only the service account receives the [myVesta sudoers rule](../../install/debian/13/sudo/adminmyvesta). The panel administrator and hostname site still belong to the hosting account `admin`. The service account has no hosting records.

On existing installations, deploy the matching sources and schedule a short panel outage. Package updates leave the account switch to the operator. Run [the migration](../../upd/migrate_panel_account.sh) as root, first with `--check` and then without it.

```bash
bash /usr/local/vesta/upd/migrate_panel_account.sh --check
bash /usr/local/vesta/upd/migrate_panel_account.sh
```

Preflight requires the standard sudoers file, the Debian admin crontab and a free service name. Review custom sudo rules, scheduled commands and hard-linked panel files before proceeding. The migration saves configurations and ownership metadata under a private directory in `/root`, stops a running panel, replaces the policy, splits [maintenance jobs](services.md#cron-firewall-and-system-services), validates configurations and starts the panel if it was running. A failure triggers rollback. Keep the printed backup path until verification is complete. The marker `data/upgrades/panel-account` selects the migrated behavior on subsequent updates and cron rebuilds.

Within `$VESTA`, the migration replaces each matching admin owner or group without following symbolic links. Existing sessions are retained in a private panel directory (0700), and an optional `web/inc/login_url.php` is mode 0600. The log directory stays root-owned with the panel group and mode 0750. PHP writes `log/fpm-php.log` as the service account. Log rotation preserves file ownership. Confirm the worker identities, socket ownership, absence of a panel sudo grant for `admin`, and login after the switch.

## How changes reach installations

1. [vst-install-debian.sh](../../install/vst-install-debian.sh) detects the release and chooses packages, service configurations and defaults. Search for the release branch, the service and the destination. [install/debian](../../install/debian/) contains multiple generations of inputs. Directory presence alone does not establish current release support.
2. The installer copies release templates into `$VESTA/data/templates` and may create aliases such as `default` and `hosting`. It also initializes data directories, queues and scheduled jobs. Check the matching `packages/` defaults and `sudo/` configuration for new commands or features.
3. [vesta_compile.sh](../../src/deb/vesta_compile.sh) builds the `vesta`, `vesta-nginx` and `vesta-php` packages and stages downloadable assets. The main package step copies the prepared source tree under `usr/local/vesta` and marks `bin/` and `upd/` files executable. Inspect [postinst](../../src/deb/vesta/postinst) for upgrade actions and [for-download](../../src/deb/for-download/) for additional copies. [v-update-myvesta](../../bin/v-update-myvesta) reinstalls the panel package through APT. Downloadable tools can write templates independently.
4. Existing machines already have state and possibly custom templates. Inspect [upd](../../upd/) and the actual caller of a migration. Adding a script there does not schedule its execution. [v-update-web-templates](../../bin/v-update-web-templates) is another delivery path. Plan how missing fields, old templates, customizations, repeated upgrades and service reloads are handled.

For a working example, compare the [Debian 12 Apache templates](../../install/debian/12/templates/web/apache2/), [Multi-PHP tools](../../src/deb/for-download/tools/apache-fpm-tpl/) and [existing FPM migration](../../upd/harden_php_fpm.sh). Verify the changed installation paths independently.
