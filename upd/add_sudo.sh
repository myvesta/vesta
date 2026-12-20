#!/bin/bash
# The legacy trigger must never recreate a hosting account sudo grant.
set -e
VESTA=/usr/local/vesta
if [ ! -f "$VESTA/data/upgrades/panel-account" ]; then
    echo "Run bash $VESTA/upd/migrate_panel_account.sh to migrate the panel first." >&2
    exit 1
fi
if [ ! -e /etc/sudoers.d/adminmyvesta ]; then
    visudo -cqf "$VESTA/install/debian/13/sudo/adminmyvesta"
    install -o root -g root -m 0440 "$VESTA/install/debian/13/sudo/adminmyvesta" /etc/sudoers.d/adminmyvesta
fi
