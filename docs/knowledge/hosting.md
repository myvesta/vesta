# Hosted websites and PHP

[Knowledge index](README.md) · [Runtime and delivery](runtime.md) · [Panel](panel.md)

## Trace a domain from input to request

A common configuration is nginx as `PROXY_SYSTEM`, Apache as `WEB_SYSTEM` and a per-domain PHP-FPM pool selected by the Apache template. nginx can serve static files or proxy requests. Other configurations use a separate `WEB_BACKEND`. Check actual settings, template names and generated files before choosing the code path.

1. [v-add-web-domain](../../bin/v-add-web-domain) accepts `USER DOMAIN [IP] [RESTART] [ALIASES] [PROXY_EXTENSIONS]`. It normalizes names, checks the account, package and address, creates the domain tree and links logs. The web skeleton comes from `$WEBTPL/skel`. Default aliases normally include `www` and may include an IP-derived name. The literal `none` suppresses aliases.
2. The command reads account defaults such as `WEB_TEMPLATE` and `PROXY_TEMPLATE`. [domain.sh](../../func/domain.sh) prepares aliases, bind addresses, paths and template variables. `prepare_web_domain_values` uses `public_html` for HTTP, the same directory for HTTPS unless `SSL_HOME=single` selects `public_shtml`, and a suspension document root for suspended sites.
3. `add_web_config` renders `.tpl` for HTTP into `/home/<user>/conf/web/<domain>.<service>.conf`. It substitutes fields such as `%domain%`, `%domain_idn%`, `%docroot%`, `%sdocroot%`, `%alias_string%` and the historically spelled `%proxy_extentions%`. It registers the file in `/etc/<service>/conf.d/vesta.conf` using service-specific syntax.
4. Creation increments user and IP usage, writes `web.conf` including `TPL`, `PROXY` and `BACKEND`, then calls [v-install-unsigned-ssl](../../bin/v-install-unsigned-ssl) with restart suppressed. The TLS path renders `.stpl` into `<domain>.<service>.ssl.conf`. Check both the SSL commands and the final restart wrappers. HTTP generation alone does not produce all four files.
5. [v-change-web-domain-tpl](../../bin/v-change-web-domain-tpl) changes a web template. The [proxy template](../../bin/v-change-web-domain-proxy-tpl) and [backend template](../../bin/v-change-web-domain-backend-tpl) have separate commands. [v-rebuild-web-domains](../../bin/v-rebuild-web-domains) enumerates stored domains, invokes `rebuild_web_domain_conf` in [rebuild.sh](../../func/rebuild.sh), updates counters and calls the restart wrappers. Rebuild also handles logs, stats, FTP and HTTP authentication. Legacy installations may have combined virtual host files.

## PHP-FPM and template delivery

The template lookup uses `$WEBTPL/<service>/<optional-backend>/`. An executable sibling `.sh` can run after **each** render. Its arguments are user, domain, local IP, home base and the site's `public_html` path. Keep hooks repeatable. Check the separate `VESTA_WEB_CONF_CHANGE_TRIGGER` if a system uses it.

For example, compare Debian 12's [HTTP](../../install/debian/12/templates/web/apache2/PHP-FPM-82.tpl), [HTTPS](../../install/debian/12/templates/web/apache2/PHP-FPM-82.stpl) and [pool hook](../../install/debian/12/templates/web/apache2/PHP-FPM-82.sh). Match Apache's handler to `/run/php/php8.2-fpm-<domain>.sock` and `/etc/php/8.2/fpm/pool.d/<domain>.conf`. The worker identity and the socket owner serve different purposes. This template runs PHP as the hosting account and gives `www-data` a socket with mode `0600`. Check the special hostname group handling in `fix_group_ownership_for_pool_d_config_file`.

When switching versions, check cleanup of obsolete pools, the last pool in a version, the executable bit on hooks, and the corresponding service reload. Compare regular, public-root and ionCube variants where provided. Verify a request reaches the intended pool using a test installation's service logs. An HTTP status alone cannot establish the worker identity.

[v-get-php-version-of-domain](../../bin/v-get-php-version-of-domain) derives the version from the `PHP-FPM-XX` template name in the single-domain shell listing. Renaming templates or changing that output can affect consumers. [v-edit-domain-php-ini](../../bin/v-edit-domain-php-ini) edits a generated pool file. [v-edit-php-ini](../../bin/v-edit-php-ini) selects a version-wide configuration. Check which settings survive a rebuild.

For shared FPM policy, inspect [installer defaults](../../install/vst-install-debian.sh), [Multi-PHP installation](../../src/deb/for-download/tools/multi-php-install.sh), [downloadable hooks](../../src/deb/for-download/tools/apache-fpm-tpl/) and [the migration](../../upd/harden_php_fpm.sh). The migration covers socket permissions and FPM settings including OPcache permission and root checks, API restriction and `apc.enabled`. Check later `conf.d` settings and effective FPM configuration separately from CLI PHP.

## TLS, URLs and aliases

- [v-add-web-domain-ssl](../../bin/v-add-web-domain-ssl) accepts a certificate directory. Rebuild copies material from `$USER_DATA/ssl/` to `/home/<user>/conf/web/ssl.<domain>.{crt,key,pem}` and optional CA files. Check both web and proxy outputs, the served certificate and the selected document root.
- [v-schedule-letsencrypt-domain](../../bin/v-schedule-letsencrypt-domain) arranges a cron job and queues [issuance](../../bin/v-add-letsencrypt-domain). [Renewal](../../bin/v-update-letsencrypt-ssl) and [updating the hostname certificate](../../bin/v-update-host-certificate) have separate paths. The hostname certificate can also be used by the panel, Exim and Dovecot.
- For `/webmail/` and `/phpmyadmin/` follow [v-change-webmail-url](../../bin/v-change-webmail-url) and [v-change-phpmyadmin-url](../../bin/v-change-phpmyadmin-url). Check `MAIL_URL` and `DB_PMA_URL`, `/etc/{roundcube,phpmyadmin}/apache.conf`, `/etc/nginx/conf.d/{webmail,phpmyadmin}.inc`, web application links and nginx templates such as `hosting-webmail-phpmyadmin` and `force-https-webmail-phpmyadmin`. Verify both HTTP and HTTPS after regenerating a site.

## Site files, WordPress and reports

- [v-install-wordpress](../../bin/v-install-wordpress) resolves the account, prepares a database and invokes WP-CLI. [v-run-wp-cli](../../bin/v-run-wp-cli) selects the PHP environment and runs the command as the site owner. Preserve the exit status and error output. A rebuilt directory may have mode `551`. The wrapper stages `wp-cli-error.log` privately and replaces it by rename.
- Compare [lock](../../bin/v-lock-wordpress), [unlock](../../bin/v-unlock-wordpress), [site permission repair](../../bin/v-fix-website-permissions) and [PHP-only repair](../../bin/v-fix-website-permissions-only-php). `get_php_chmod` in [main.sh](../../func/main.sh) defaults to `600` or `644` for nginx as **web system**. It reads `php_chmod` under `/home`, the account home, its `web` directory and the site in that order. The last valid regular file containing three or four octal digits wins. Check PHP, `.env` and ordinary files separately.
- Keep account-controlled directory changes scoped to the intended owner. Reuse `enter_web_directory`, `fix_web_modes` and `write_web_stats` where appropriate. [v-update-web-domain-stat](../../bin/v-update-web-domain-stat) writes reports as the site owner. AWStats navigation uses real monthly directories. Check enable, change, refresh and disable alongside rebuild and cleanup.
- [Cloning](../../bin/v-clone-website) and [HTTPS migration](../../bin/v-migrate-site-to-https) also affect application configuration and database values. Trace the source and destination accounts, paths and database names independently. Verify the original site as well as the destination.
