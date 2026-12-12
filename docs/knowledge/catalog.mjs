// Optional documentation tool. Read source text only, never execute panel commands.
import { readdirSync, readFileSync, writeFileSync } from 'node:fs';

const bin = new URL('../../bin/', import.meta.url);
const output = new URL('commands.md', import.meta.url);
const names = readdirSync(bin, { withFileTypes: true })
    .filter(entry => entry.isFile() || entry.isSymbolicLink())
    .map(entry => entry.name).sort();

// Missing headers and known differences between comments and actual argument handling.
// Leave a column out to keep the header value. Use NONE for no positional arguments.
const overrides = {
    'activate-spamhaus-rbl': ['[DQS_KEY]', 'Enable Spamhaus blocklist checks'],
    'add-cron-job': ['USER MIN HOUR DAY MONTH WDAY COMMAND [JOB] [RESTART] [SUSPENDED]'],
    'add-cron-restart-job': ['NONE', 'Schedule processing of the restart queue'],
    'add-database-host': ['TYPE HOST DBUSER DBPASS [UNUSED] [MAX_DB] [CHARSETS] [TEMPLATE]'],
    'add-dns-domain': ['USER DOMAIN IP [NS1] [NS2] [NS3] [NS4] [NS5] [NS6] [NS7] [NS8] [RESTART]'],
    'add-firewall-chain': ['CHAIN [PORT] [UNUSED] [PROTOCOL]'],
    'add-letsencrypt-domain': [undefined, "Request and install a Let's Encrypt certificate"],
    'add-srs-support-to-exim': ['NONE', 'Set up sender rewriting in Exim'],
    'add-web-domain': ['USER DOMAIN [IP] [RESTART] [ALIASES] [PROXY_EXTENSIONS]'],
    'add-web-domain-stats': [undefined, 'Enable statistics for a website'],
    'backup-user': ['USER [NOTIFY]', 'Back up one account and its objects'],
    'backup-user-empty': ['USER', 'Create a local empty backup for one account'],
    'backup-user-now': ['USER', 'Run a low-priority account backup outside the usual window'],
    'backup-users': ['[ALLOW_MYSQL_REPAIR]', 'Run scheduled account backups'],
    'backup-users-empty': ['NONE', 'Run the account backup loop in local empty mode'],
    'blacklist-email-account': ['EMAIL'],
    'blacklist-email-domain': ['DOMAIN SUBDOMAIN(YES/NO)'],
    'change-database-password-for-all-wordpress': ['[USER]', 'Rotate database passwords for WordPress installations'],
    'change-dir-www': ['DOMAIN', 'Source this script to enter the site document root'],
    'change-dns-domain-ip': ['USER DOMAIN IP [RESTART]'],
    'change-dns-domain-soa': ['USER DOMAIN SOA [RESTART]'],
    'change-dns-domain-ttl': ['USER DOMAIN TTL [RESTART]'],
    'change-firewall-rule': ['RULE ACTION IP PORT PROTOCOL [COMMENT]'],
    'change-web-domain-ip': ['USER DOMAIN IP [RESTART]'],
    'change-web-domain-sslhome': ['USER DOMAIN SSL_HOME [RESTART]'],
    'check-api-key': ['KEY [IP]'],
    'check-fs-permission': [undefined, 'Check whether the account can list a path'],
    'check-if-reboot-required': ['[SEARCH_LOGS]', 'Check whether a reboot is needed'],
    'clone-website': ['FROM_DOMAIN TO_DOMAIN [--NAME=VALUE ...]', 'Clone a site with optional database and file overrides'],
    'commander': ['[ACTIONS...]', 'Run the interactive server maintenance menu or selected actions'],
    'copy-fs-file': ['USER SRC_FILE DST_FILE'],
    'cron-detect-services-state-change': ['[SILENT]', 'Compare service states with the previous snapshot'],
    'cron-system-fixes': ['NONE', 'Run release-specific maintenance for mail directories'],
    'deactivate-spamhaus-rbl': ['NONE', 'Disable Spamhaus blocklist checks'],
    'delete-dns-domain': ['USER DOMAIN [RESTART]'],
    'delete-dns-domains': ['USER [RESTART]'],
    'delete-dns-on-web-alias': ['USER DOMAIN ALIAS [RESTART]'],
    'delete-domain': ['USER DOMAIN [RESTART]'],
    'delete-letsencrypt-domain': [undefined, "Remove Let's Encrypt support for a domain"],
    'delete-mail-account-autoreply': ['USER DOMAIN ACCOUNT'],
    'delete-mail-domain-dkim': ['USER DOMAIN'],
    'delete-mails': ['USER DOMAIN ACCOUNT MTIME_DAYS_OR_ALL SCOPE', 'Remove mail by age and scope (all or trash)'],
    'delete-sys-mail-ssl': ['NONE', 'Disable mail certificate synchronization'],
    'delete-user': ['USER [RESTART]'],
    'delete-web-domain': ['USER DOMAIN [RESTART]'],
    'delete-web-domain-backend': ['USER DOMAIN'],
    'delete-web-domain-proxy': ['USER DOMAIN [RESTART]'],
    'delete-web-domain-ssl': ['USER DOMAIN [RESTART]'],
    'df-snapshot-diff': ['[FILE1] [FILE2]'],
    'edit-domain-php-ini': ['DOMAIN', 'Edit the domain pool file and restart its FPM service'],
    'edit-php-ini': ['NONE', 'Interactively edit a PHP configuration and restart its FPM service'],
    'ensure-poold-folders-not-empty': ['NONE'],
    'file-replace-string': ['FIND REPLACE FILE', 'Replace literal text in a file'],
    'fix-php-ini-disable-functions': ['NONE', 'Update PHP disabled-function settings'],
    'fix-user-permissions': ['USER', 'Repair ownership and permissions for a hosting account'],
    'fix-website-permissions-for-all-websites': ['NONE'],
    'fix-website-permissions-for-all-websites-only-php': ['NONE', 'Repair PHP and .env permissions across sites'],
    'generate-password-hash': ['HASH_METHOD SALT [PASSWORD]', 'Hash a password supplied as an argument or on stdin'],
    'get-debian-version': ['NONE'],
    'grep': ['[--stdin] FIND [FILE] [FLAGS...]', 'Search for literal text via the PHP helper'],
    'import-cpanel-backup': ['ARCHIVE [MX]', 'Import a cPanel account archive'],
    'import-dns-zone': ['DOMAIN PATH_TO_BIND_FILE DRY_RUN(YES/NO)'],
    'install-docker-service': ['NONE', 'Install Docker service support'],
    'install-imav': ['NONE', 'Install ImunifyAV'],
    'install-wordpress': ['DOMAIN [--database=NAME] [--email=EMAIL] [--SKIP_LE=1]', 'Install WordPress on a hosted domain'],
    'interactive-upgrade-packages-that-begin-with': ['PACKAGE_PREFIX [SKIP_APT_UPDATE]', 'Interactively upgrade matching packages'],
    'list-backup-host': ['TYPE [FORMAT]'],
    'list-sys-languages': [undefined, 'List available panel languages'],
    'list-user-log': ['USER [FORMAT] [LIMIT]'],
    'list-user-stats': ['USER [FORMAT]'],
    'list-web-templates': ['[FORMAT]'],
    'make-main-apache-log': ['NONE', 'Configure a shared Apache timing log in templates and virtual hosts'],
    'make-separated-ip-for-email': ['MAIL_HOSTNAME MAIL_IP [NETMASK] [INTERFACE] [MAKE_IP_PRIMARY_FOR_MAIL]'],
    'make-separated-ip-for-email-domain': ['DOMAIN IP [NETMASK] [INTERFACE]'],
    'message-center-add': ['SEVERITY TYPE COMPONENT MESSAGE', 'Record a message center entry'],
    'move-folder-and-make-symlink': ['FROMFOLDER TOFOLDER', 'Relocate a directory and link its old path'],
    'move-fs-directory': [undefined, 'Move a directory'],
    'move-fs-file': ['USER SRC_FILE DST_FILE'],
    'move-mails-doveadm': ['SRC_EMAIL DST_EMAIL DATE_SELECTOR [OPTIONS...]', 'Move messages with doveadm. See the script for date, folder and dry-run options'],
    'normalize-restored-user': ['USER', 'Adjust nameservers and IP settings after migrating an account'],
    'php-func': ['[--stdin] FUNCTION [ARGUMENTS...]'],
    'run-apt-update': ['[SKIP_ERROR_CHECK]', 'Refresh APT package lists'],
    'run-wp-cli': ['DOMAIN WP_CLI_COMMAND [ARGUMENTS...]', 'Run WP-CLI as the site owner'],
    'run-wp-cli-myvesta': ['DOMAIN WP_CLI_COMMAND [ARGUMENTS...]', 'Request the myVesta WP-CLI variant'],
    'schedule-letsencrypt-domain': [undefined, "Queue Let's Encrypt issuance for a domain"],
    'search-mails-doveadm': ['EMAIL [OPTIONS...]', 'Search messages by mailbox, header, text or date with doveadm'],
    'sed': ['[--stdin] FIND REPLACE [FILE]', 'Replace literal text via the PHP helper'],
    'store-fs-upload': ['USER DIRECTORY NAME', 'Store one uploaded file from stdin under the account home'],
    'suspend-domain': ['USER DOMAIN [RESTART]'],
    'suspend-web-domain': ['USER DOMAIN [RESTART]'],
    'transfer': ['DESTINATION_IP PORT USERNAME ACTION [ARGUMENTS...]', 'Transfer account data or switch a virtual host using SSH and rsync'],
    'unattended-upgrades-activate': ['NONE', 'Configure unattended upgrades'],
    'unattended-upgrades-post-hook': ['NONE', 'Check service states after unattended upgrades'],
    'unattended-upgrades-pre-hook': ['NONE', 'Save service states before unattended upgrades'],
    'unsuspend-domain': ['USER DOMAIN [RESTART]'],
    'unsuspend-web-domain': ['USER DOMAIN [RESTART]'],
    'update-document-errors-files': ['NONE', 'Refresh site error documents across accounts'],
    'update-host-certificate': ['USER HOSTNAME', 'Update the certificate for panel and mail services'],
    'update-spamassassin-rules': ['NONE', 'Refresh SpamAssassin rules'],
    'update-sys-ip-counters': ['[IP]'],
    'update-sys-queue': ['QUEUE', 'Process a named panel queue'],
    'update-sys-vesta': ['PACKAGE'],
    'update-user-counters': ['[USER]'],
    'update-user-stats': ['[USER]'],
    'upgrade-packages-that-begin-with': ['PACKAGE_PREFIX [SKIP_APT_UPDATE]', 'Upgrade packages matching a prefix'],
    'what-is-my-ipv4': ['NONE', 'Report the first global IPv4 address'],
    'whitelist-email-account': ['EMAIL'],
    'whitelist-email-domain': ['DOMAIN SUBDOMAIN(YES/NO)'],
};

// Put related lifecycle commands together. More specific matches come first.
const topics = [
    ['Backups and transfers', /backup|restore|transfer/],
    ['WordPress and sites', /wordpress|wp-cli|wordfence|^wf-|clone-website|migrate-site|rocket-nginx/],
    ['Monitoring', /rrd|df-snapshot|^list-sys-.*-status|services-state-change/],
    ['Mail', /mail|spam|exim|dovecot/],
    ['DNS', /dns/],
    ['Databases', /database|phpmyadmin|mysql|pgsql/],
    ['Cron', /cron/],
    ['Networking and firewall', /firewall|fail2ban|bunnycdn|sys-ip|user-ips|ipv4|interfaces/],
    ['Files', /-fs-|^file-|move-folder|garbage/],
    ['System', /-sys-|-service$|^restart-system|reboot|debian|upgrade|apt-update|freexian/],
    ['Domains and hosting', /web|domain|php-ini|list-php|proxy|apache|poold|ssl|letsencrypt|certificate|restart-ftp|dir-www|document-errors|public-html/],
    ['Accounts and packages', /user|password|login/],
];
const sections = new Map([...topics.map(([title]) => [title, []]), ['Other', []]]);
for (const name of names) {
    if (!/^v-[a-z0-9-]+$/.test(name)) throw Error('Review bin entry ' + name);
    const key = name.slice(2);
    const source = readFileSync(new URL(name, bin), 'utf8').split(/\r?\n/, 20);
    const header = field => source.find(line => line.startsWith('# ' + field + ':'))
        ?.split(':').slice(1).join(':').trim();
    let [args = header('options'), purpose = header('info')] = overrides[key] ?? [];
    if (/^restart-(cron|dns|ftp|mail|proxy|web|web-backend)$/.test(key)) args = '[RESTART]';
    if (key.startsWith('update-sys-rrd-') && args === 'PERIOD') args = '[PERIOD]';
    if (!purpose || !args || /[|`<>]/.test(args + purpose)) throw Error('Review metadata for ' + name);
    if (/^(none|\[none\])$/i.test(args)) args = '';
    args = args.replaceAll('EXTENTIONS', 'EXTENSIONS');
    purpose = purpose.replace(/ +/g, ' ');
    const section = topics.find(([, pattern]) => pattern.test(key))?.[0] ?? 'Other';
    sections.get(section).push('| [' + name + '](../../bin/' + name + ') | ' +
        (args ? '`' + args + '`' : '—') + ' | ' + purpose + ' |');
}
for (const key of Object.keys(overrides)) {
    if (!names.includes('v-' + key)) throw Error('Remove stale override for ' + key);
}

const lines = [
    '# Command catalog', '',
    '[Knowledge index](README.md) · [CLI conventions](cli.md) · [Generator](catalog.mjs)', '',
    names.length + ' entries from `bin/`. Search for a name or noun, then follow the link to its implementation.',
    'Brackets mark optional arguments. A dash means no positional arguments. UNUSED preserves a positional gap.',
    'Headers plus reviewed exceptions give a lookup aid. Check defaults, accepted formats, additional flags and side effects in the linked source before use.',
    'Generated by `node docs/knowledge/catalog.mjs`. Edit the source metadata or generator, then regenerate.', '',
    [...sections.keys()].map(s => '[' + s + '](#' + s.toLowerCase().replaceAll(' ', '-') + ')').join(' · '), '',
];
for (const [section, rows] of sections) {
    lines.push('## ' + section, '', '| Command | Arguments | Purpose |', '| --- | --- | --- |', ...rows, '');
}
const result = lines.join('\n');
if (process.argv.includes('--check')) {
    if (readFileSync(output, 'utf8').replace(/\r\n/g, '\n') !== result) {
        throw Error('Catalog out of date. Run node docs/knowledge/catalog.mjs');
    }
} else {
    writeFileSync(output, result);
}
