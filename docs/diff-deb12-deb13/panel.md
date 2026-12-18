# myVesta panel

[Inventory](README.md) · [Apache](apache.md)

- [`install/debian/13/packages/default.pkg`](../../install/debian/13/packages/default.pkg) → `/usr/local/vesta/data/packages/default.pkg` uses `WEB_TEMPLATE='PHP-FPM-84'`.
- `/usr/local/vesta/data/users/<user>/user.conf` and `web.conf` record the selected templates. These are existing user choices.
- `/usr/local/vesta/conf/vesta.conf` had optional quota and hook settings. Their presence depends on local features.
- `/usr/local/vesta/data/users/admin/cron.conf` and `/var/spool/cron/crontabs/admin` include `v-cron-system-fixes` and `v-cron-detect-services-state-change` in the current [installer](../../install/vst-install-debian.sh). The record format is unchanged.
