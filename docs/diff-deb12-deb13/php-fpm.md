# PHP-FPM

[Inventory](README.md) · [Apache](apache.md)

The default version changes from 8.2 to 8.4. These are package and generated files.

- `/etc/php/8.4/fpm/php-fpm.conf`
- `/etc/php/8.4/fpm/php.ini`
- `/etc/php/8.4/fpm/pool.d/<domain>.conf`
- `/usr/local/vesta/data/templates/web/php-fpm/socket.tpl`

The [pool hook](../../install/debian/13/templates/web/apache2/PHP-FPM-84.sh) and [socket hardening](../../upd/harden_php_fpm.sh) use `www-data:www-data` and mode `0600` for the socket. The [installer](../../install/vst-install-debian.sh) gives the hostname pool a separate worker group and timeouts. The selected PHP version on an existing site can differ from the default.
