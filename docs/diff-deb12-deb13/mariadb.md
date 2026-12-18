# MariaDB

[Inventory](README.md)

Changed package files under `/etc/mysql/` include the server section for MariaDB 11.8.

- `/etc/mysql/debian-start`
- `/etc/mysql/mariadb.conf.d/50-server.cnf`
- `/etc/mysql/mariadb.conf.d/60-galera.cnf` (comments only)

The old `/etc/mysql/mariadb.conf.d/50-mysql-clients.cnf` was absent.
