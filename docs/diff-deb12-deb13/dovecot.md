# Dovecot

[Inventory](README.md) · [Mailbox records](mail-accounts.md)

## Files from [`install/debian/13/dovecot/`](../../install/debian/13/dovecot/)

The original example contained only `dovecot.conf`. The observed 2.4 configuration uses this complete set of myVesta files.

- `/etc/dovecot/dovecot.conf`
- `/etc/dovecot/conf.d/10-auth.conf`
- `/etc/dovecot/conf.d/10-logging.conf`
- `/etc/dovecot/conf.d/10-mail.conf`
- `/etc/dovecot/conf.d/10-master.conf`
- `/etc/dovecot/conf.d/10-metrics.conf`
- `/etc/dovecot/conf.d/10-ssl.conf`
- `/etc/dovecot/conf.d/15-lda.conf`
- `/etc/dovecot/conf.d/15-mailboxes.conf`
- `/etc/dovecot/conf.d/20-imap.conf`
- `/etc/dovecot/conf.d/20-pop3.conf`
- `/etc/dovecot/conf.d/90-quota.conf`
- `/etc/dovecot/conf.d/auth-passwdfile.conf.ext`

## Additional package files in the Debian 13 tree

- `/etc/dovecot/conf.d/30-dict-server.conf`
- `/etc/dovecot/conf.d/90-acl.conf`
- `/etc/dovecot/conf.d/90-fts.conf`
- `/etc/dovecot/conf.d/90-sieve-extprograms.conf`
- `/etc/dovecot/conf.d/90-sieve.conf`
- `/etc/dovecot/conf.d/auth-deny.conf.ext`
- `/etc/dovecot/conf.d/auth-master.conf.ext`
- `/etc/dovecot/conf.d/auth-oauth2.conf.ext`
- `/etc/dovecot/conf.d/auth-sql.conf.ext`
- `/etc/dovecot/conf.d/auth-static.conf.ext`
- `/etc/dovecot/conf.d/auth-system.conf.ext`

The presence of an authentication example does not enable it. `10-auth.conf` selects the passwd-file backend. Local TLS material at `/etc/dovecot/private/dovecot.key` and `/etc/dovecot/private/dovecot.pem` is excluded from the examples.
