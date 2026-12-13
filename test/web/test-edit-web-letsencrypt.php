<?php

// The controller runs these fixture commands through exec(), like the real commands.
if (($argv[1] ?? '') === 'command') {
    switch ($argv[2]) {
        case 'v-list-web-domain':
            $domain = array_fill_keys(explode(' ', 'CGI ELOG SSL LETSENCRYPT SSL_HOME BACKEND PROXY PROXY_EXT STATS STATS_USER SUSPENDED TIME DATE'), '');
            $domain += [
                'IP' => '192.0.2.1',
                'TPL' => 'default',
                'ALIAS' => '',
                'FTP_USER' => 'fixture_ftp',
                'FTP_PATH' => '/public_html',
                'DOCUMENT_ROOT' => '/web/site.example.test/public_html',
            ];
            echo json_encode(['site.example.test' => $domain]);
            exit;
        case 'v-list-user-ips':
        case 'v-list-web-templates':
        case 'v-list-web-stats':
            echo '{}';
            exit;
        case 'v-add-letsencrypt-domain':
            echo "Error: Let's Encrypt validation status 400\n";
            exit(15);
        default:
            fwrite(STDERR, "Unexpected fixture command: " . $argv[2] . "\n");
            exit(1);
    }
}

$root = dirname(__DIR__, 2);
$fixture = sys_get_temp_dir() . '/vesta-edit-web-' . bin2hex(random_bytes(8));
mkdir($fixture, 0700);
mkdir($fixture . '/inc');
register_shutdown_function(function () use ($fixture) {
    unlink($fixture . '/inc/main.php');
    rmdir($fixture . '/inc');
    rmdir($fixture);
});

file_put_contents($fixture . '/inc/main.php', <<<'PHP'
<?php
$user = 'fixture';
$panel = ['fixture' => ['CONTACT' => 'fixture@example.test']];
$_SESSION = ['user' => $user, 'token' => 'fixture-token'];

function check_return_code($status, $output) {
    if ($status !== 0) {
        $_SESSION['error_msg'] = implode('<br>', $output);
    }
}

function render_page($user, $tab, $page) {
    global $LE_ERROR, $v_ftp_users;
    include TEST_WEB_ROOT . '/templates/scripts.html';
    $GLOBALS['renderedFtpPath'] = $v_ftp_users[0]['v_ftp_path'];
}
PHP);

define('TEST_WEB_ROOT', $root . '/web');
define('JS_LATEST_UPDATE', 'test');
define('VESTA_CMD', escapeshellarg(PHP_BINARY) . ' ' . escapeshellarg(__FILE__) . ' command ');
$_SERVER['DOCUMENT_ROOT'] = $fixture;
$_GET = ['domain' => 'site.example.test'];
$_POST = [
    'save' => 'yes',
    'token' => 'fixture-token',
    'v_domain' => $_GET['domain'],
    'v_ip' => '192.0.2.1',
    'v_template' => 'default',
    'v_aliases' => '',
    'v_ssl' => 'on',
    'v_letsencrypt' => 'on',
    'v_stats' => 'none',
    'v_ftp' => 'on',
    'v_ftp_user' => [[
        'v_ftp_user' => 'fixture_ftp',
        'is_new' => 0,
        'delete' => 0,
        'v_ftp_path' => '/public_html',
        'v_ftp_path_prev' => '/public_html',
        'v_ftp_password' => '',
        'v_ftp_email' => '',
    ]],
];

require $root . '/web/edit/web/index.php';

$html = html_entity_decode(ob_get_clean(), ENT_QUOTES, 'UTF-8');
$html = str_replace("\u{00a0}", ' ', $html);
if (!str_contains($html, "<p>Error: Let's Encrypt validation status 400</p>")) {
    fwrite(STDERR, "Expected the Let's Encrypt validation error in the dialog.\n");
    exit(1);
}
if ($renderedFtpPath !== '/public_html') {
    fwrite(STDERR, "Expected the saved FTP path to remain in the form.\n");
    exit(1);
}

echo "The editor preserves the Let's Encrypt error with an unchanged FTP account.\n";
