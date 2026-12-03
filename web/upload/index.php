<?php
require $_SERVER['DOCUMENT_ROOT'] . '/inc/main.php';

$token = isset($_REQUEST['token']) ? $_REQUEST['token'] : null;
if (empty($_SESSION['FILEMANAGER_KEY']) || empty($_SESSION['token']) ||
    !is_string($token) || !hash_equals($_SESSION['token'], $token)) {
    http_response_code(403);
    exit;
}
$method = $_SERVER['REQUEST_METHOD'];
header('Allow: POST, HEAD, OPTIONS');
header('Content-Type: application/json; charset=UTF-8');
header('Cache-Control: no-store');
if ($method === 'HEAD' || $method === 'OPTIONS') exit;
if ($method !== 'POST' || isset($_REQUEST['_method'])) {
    http_response_code(405);
    exit;
}
if (isset($_SERVER['HTTP_CONTENT_RANGE']) || !isset($_FILES['files'])) {
    http_response_code(415);
    exit;
}

$user = $_SESSION['user'] === 'admin' && !empty($_SESSION['look']) ? $_SESSION['look'] : $_SESSION['user'];
$dir = isset($_GET['dir']) ? $_GET['dir'] : '';
if (!is_string($dir) || strpos($dir, "\0") !== false) {
    http_response_code(400);
    exit;
}
$upload = $_FILES['files'];
$result = array();
foreach ((array)$upload['error'] as $i => $error) {
    $entry = array('name' => '', 'error' => 'Could not save upload');
    $name = ((array)$upload['name'])[$i];
    $tmp = ((array)$upload['tmp_name'])[$i];
    $type = ((array)$upload['type'])[$i];
    if ($error === UPLOAD_ERR_OK && is_string($name) && is_string($tmp) &&
        is_uploaded_file($tmp) && strpos($name, "\0") === false) {
        if (strpos($name, '.') === false && preg_match('~^image/(gif|jpeg|png)$~', $type, $match)) {
            $name .= '.' . $match[1];
        }
        $args = array_map('escapeshellarg', array($user, $dir, $name));
        $command = VESTA_CMD . 'v-store-fs-upload ' . implode(' ', $args);
        $output = array();
        exec($command . ' < ' . escapeshellarg($tmp), $output, $status);
        if ($status === 0) {
            $entry = array('name' => $name, 'size' => (int)$output[0], 'type' => $type);
        }
    }
    $result[] = $entry;
}
echo json_encode(array('files' => $result));
