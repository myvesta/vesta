# Apache

[Inventory](README.md) · [PHP-FPM](php-fpm.md)

The Debian 13 hostname and ordinary sites use PHP 8.4 sockets in both generated files.

- `/home/<user>/conf/web/<domain>.apache2.conf`
- `/home/<user>/conf/web/<domain>.apache2.ssl.conf`

[Release templates](../../install/debian/13/templates/web/apache2/) under `/usr/local/vesta/data/templates/web/apache2/` are `PHP-FPM-84` and `PHP-FPM-84-public`, each with `.tpl`, `.stpl` and `.sh` files. The [installer](../../install/vst-install-debian.sh) also sets up `default` and `hosting` aliases. The observed `/etc/apache2/apache2.conf` already matched the example, although the two release sources differ. Certificate chain directives depend on the installed certificate.
