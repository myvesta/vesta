# BIND

[Inventory](README.md)

- [`install/debian/13/bind/named.conf`](../../install/debian/13/bind/named.conf) → `/etc/bind/named.conf`. The default-zones include is disabled. The zone declarations are generated locally.
- `/etc/bind/named.conf.options` and `/etc/bind/named.conf.local` come from the package. Only comments changed in the latter.

The following original paths were absent on Debian 13.

- `/etc/bind/named.conf.default-zones`
- `/etc/bind/bind.keys`
- `/etc/bind/db.0`
- `/etc/bind/db.127`
- `/etc/bind/db.255`
- `/etc/bind/db.empty`
- `/etc/bind/db.local`
- `/etc/bind/zones.rfc1918`

The installed DNS templates for `child-ns`, `default`, `office365` and `yandex` differ in DMARC punctuation. The zone-record format is unchanged.
