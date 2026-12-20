# PHP panel, API and AJAX

[Knowledge index](README.md) · [CLI contracts](cli.md) · [Development checklist](development.md)

## Find the controller and template

Paths under [web](../../web/) are relative to the panel document root. For a web-domain change, compare [list](../../web/list/web/index.php), [add](../../web/add/web/index.php) and [edit](../../web/edit/web/index.php). Look for related actions under `delete/`, `suspend/`, `unsuspend/`, `bulk/`, `schedule/` and `ajax/`. A bulk operation or the API can reach the same command without the form.

- Controllers set `$TAB` and include [inc/main.php](../../web/inc/main.php). It defines `VESTA_CMD` as a sudo prefix pointing to `/usr/local/vesta/bin/`, initializes session context and supplies rendering and result helpers. [secure_login.php](../../web/inc/secure_login.php) and panel PHP configuration are relevant to the optional login URL. Check the route's own authorization too.
- `$_SESSION['user']` identifies the signed-in user. `$_SESSION['look']` can select another account for an administrator. `$user` and `$myvesta_logged_user` then refer to the effective account. Check `$myvesta_is_admin_logged_in` and `$myvesta_admin_look` when distinguishing actor from target. For example, `get_favourites()` uses the signed-in identity.
- `render_page($user, $TAB, 'list_web')` includes [header](../../web/templates/header.html), top panel, body, shared [scripts](../../web/templates/scripts.html), optional `web/js/pages/list_web.js` if present, and footer. It exposes globals with `EXTR_SKIP`. A non-admin session tries the user template first, then falls back to the admin template. Check both [user](../../web/templates/user/list_web.html) and [admin](../../web/templates/admin/list_web.html) markup. A hidden button is insufficient authorization.
- Keep labels and messages translatable with `__()` and [inc/i18n](../../web/inc/i18n/). Encode for the output context, including HTML attributes, JavaScript data and URLs. Avoid placing secrets in page variables, hidden fields, logs or diagnostics.

## Request and result contracts

**List.** The web list executes `v-list-web-domains USER json`, joins output lines, decodes an associative array, preserves keys while reversing order and records `$_SESSION['back']`. Keep exact key names and types. Distinguish a failed command or malformed JSON from an empty collection when adding a feature.

**Add or edit.** Check the submitted action and session token, validate required fields and account rights, normalize the values for the command and quote each shell argument separately with `escapeshellarg`. Use fixed command names. Keep presentation escaping separate. For sensitive input use the command's supported private handoff and ensure cleanup. Reset the `exec` output buffer between commands. Pass the status and output to `check_return_code` where appropriate. Success and failure messages usually travel via `$_SESSION['ok_msg']` and `$_SESSION['error_msg']`. Render once and clear transient messages.

The [web-domain editor](../../web/edit/web/index.php) skips FTP updates when an earlier save step has set an error, so the panel can display the diagnostic from `v-add-letsencrypt-domain`. Existing FTP rows are included in the form on every save. Check a row's command result only when its path or password actually changes.

**API.** [web/api/index.php](../../web/api/index.php) handles its own host and authentication checks and maps `cmd` and `arg1` through `arg9` to a command. `returncode=yes` requests a numeric status. Otherwise this endpoint can return command output or `OK`. Check positional gaps, response format and the privileges of any proposed API operation. The session-based controller and AJAX flows have different contracts.

## File manager and uploads

[fm_core.php](../../web/file_manager/fm_core.php) coordinates the [filesystem commands](commands.md#files). Compare [edit](../../web/edit/file/index.php), [view](../../web/view/file/index.php) and [download](../../web/download/file/index.php) for separate entry points. Administrator service configuration under [edit/server](../../web/edit/server/) has different permissions and paths.

The [upload endpoint](../../web/upload/index.php) accepts completed multipart uploads. It checks the file manager session and token, selects the effective user and passes the temporary upload on stdin to [v-store-fs-upload](../../bin/v-store-fs-upload). That Python helper works inside the account home under the account identity and reports the stored byte count. The PHP response is a `files` array. Check empty files, filenames with spaces, multiple files, per-file errors and the selected destination account.

## Trace a modal action

Use the WordPress dialog as a working example. The [Cursor walkthrough](../../.cursor/rules/modal-dialogs-and-ajax-system.mdc) has longer examples. Check the files below for current behavior.

1. The list template fills `dataset_values[id]` with URL, title and domain. `more_button_click(id)` in [floating-div.js](../../web/js/floating-div.js) posts the dataset and `GLOBAL.TOKEN`. The returned HTML goes into `floating-center-div`. The header also provides `confirm-div` elements.
2. The [initial endpoint](../../web/ajax/web/wordpress/index.php) and [router](../../web/ajax/web/wordpress/router.php) set `$authentication_check_this_is_nested_script = false`, declare required parameters including `['dataset']['domain']` and include [the authentication wrapper](../../web/ajax/include_authentication_check.php). [authentication_check.php](../../web/ajax/authentication_check.php) checks the token and declared parameters. It uses [`v-check-domain-owner USER DOMAIN web`](../../bin/v-check-domain-owner) to authorize the canonical web domain for the effective account. The `web` scope requires an exact primary `DOMAIN` in that account's `web.conf` and the same account from the owner lookup used by the action commands. Validate additional objects and admin-only actions explicitly.
3. [form-elements.php](../../web/inc/form-elements.php) supplies `myvesta_open_form` with a token, `myvesta_get_element`, `myvesta_get_hidden_fields` and `myvesta_close_form`. `send_ajax_request()` serializes the form and includes the clicked submit button's name and value. The router selects a fixed action from these names.
4. A [nested handler](../../web/ajax/web/wordpress/actions/install.php) sets the nested flag to true and uses the wrapper again. It requires a previously loaded authentication check and rechecks declared fields. Carry the dataset, action and validated inputs across confirmation steps. Recheck ownership on each request. Return the fragment and exit. The [two-step clone](../../web/ajax/web/wordpress/actions/clone_step1.php) shows a multi-form flow.

## Long-running actions

[v-spawn-ajax-process](../../bin/v-spawn-ajax-process) returns a job identifier. [v-handle-spawned-ajax-process](../../bin/v-handle-spawned-ajax-process) reads it on stdin, manages a lock, captures output and records the command status. The current file convention is `$VESTA/data/panel-tmp/<user>-<hash>.{log,lock,exit_code}` with a short cleanup delay after completion. The root-owned setgid directory lets the [panel service account](runtime.md#panel-service-account) read job output without granting the hosting account access.

`myvesta_get_disabled_textarea` can start polling through `startWatchingSpawnedAjaxProcess`. The [watch endpoint](../../web/ajax/watch-spawned-ajax-process.php) matches the effective user and returns JSON. In a normal poll `code=0` means running and `code=1` means the lock is gone. **Command success depends on `exit_code`.** Missing files and request errors need their own handling. Test completion, cancellation of confirmation, a failed command, repeated opens and a late poll. Avoid exposing sensitive command output.
