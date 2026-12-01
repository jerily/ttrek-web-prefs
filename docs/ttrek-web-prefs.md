# Browser preferences

Mount `ttrek-web-prefs` once for a site. Guests and members use the same preferences in the same browser. Cookies contain visitor-controlled display choices. Keep account identity, authorization, and sensitive data in their owning services.

## Declare preferences

A hosted project supplies `etc/prefs.json` and an entry in the `mounts` array of `app.json`:

```json
{"package":"ttrek-web-prefs","id":"visitor","prefix":"/prefs",
 "settings":{"prefs_max_age_days":365}}
```

For example, the following `etc/prefs.json` declares two switchers and a cookie acceptance decision.

```json
{
  "theme": {"choices": ["light", "dark", "system"], "default": "system"},
  "country": {"choices": ["CY", "GR", "US"]},
  "consent": {"choices": ["accepted", "declined"], "maxAgeDays": 180}
}
```

Add an app-specific key by adding an entry. Declare up to 32 keys matching `[a-z][a-z0-9_]{0,31}`. A literal `choices` array contains one or more distinct, nonempty strings in display order. Each choice can contain up to 128 UTF-8 bytes and must be free of control characters. A default must be one of the choices. The definitions document has a 64 KiB limit.

The combined cookie names and longest encoded choices must fit within 4096 bytes. Validation checks this before the app starts, leaving room in subsequent request headers for other cookies.

For an app with an i18n mount, `"locale": {"choicesFrom": "i18n_locales"}` uses that mount's configured locale tags. Declare exactly one of `choices` and `choicesFrom`. The first tag in `i18n_locales` is the site's default language. When the locale preference has no explicit default, clearing its cookie makes the catalog use that first tag.

Cookie lifetimes are whole days from 1 through 400. Each preference inherits `prefs_max_age_days` (365 by default) unless it specifies `maxAgeDays`. A project can override the mount-wide lifetime in `etc/config.ini`:

```ini
[mount@visitor]
prefs_max_age_days=90
```

## Safe handler command

The manifest declares `prefs` with target `::ttrek::web::prefs::safe_interp_prefs`. The host binds the current HTTP request.

| Command | Result |
| --- | --- |
| `prefs get key` | Explicit choice, configured default, or an empty string if neither exists. |
| `prefs exists key` | 1 for an explicit choice, including an explicit selection equal to the default. Otherwise 0. |
| `prefs choices key` | Tcl list of allowed values, in configured order. |
| `prefs set key value` | Stage a choice and return an empty string. Subsequent reads in this request see the new value. |
| `prefs unset key` | Stage deletion and restore the fallback for subsequent reads. Returns an empty string. |
| `prefs apply` | Mark the current staged changes for the browser. Returns an empty string. Call it again to include later changes. |

The three write operations require a same-origin POST with an exact `Origin` header. The host appends applied cookies to the final successful response, including redirects. Errors, abandoned requests, and unapplied changes leave the browser's choices alone. Reads only inspect the package's cookies and never create or renew them. Malformed, ambiguous, or retired values fall back to the configured default. A handler receives `TTREK DATA 403` on a disallowed write and `TTREK DATA 422` for invalid commands, keys or values.

```tcl
proc ::app::save_theme {request params user} {
    prefs set theme [dict get $request input body theme]
    prefs apply
    return [redirect /settings]
}
```

## Submit a preference from a form

POST URL-encoded fields to the configured mount prefix. The package accepts one change per form. Set a value with `key` and `value`, or delete it with `key` and `unset=1`. The optional `return_to` is a local path. It defaults to `/`. Success returns HTTP 303 with a separate `Set-Cookie` field for the changed preference. An invalid form or redirect returns 400, an unsupported content type 415, and a disallowed value or unknown preference 422.

```html
<form method="post" action="/prefs">
  <input type="hidden" name="key" value="theme">
  <input type="hidden" name="return_to" value="/settings">
  <button name="value" value="light">Light</button>
  <button name="value" value="dark">Dark</button>
  <button name="value" value="system">System</button>
</form>
```

## Native Tcl host

Compile the definitions at setup. Supply the authoritative origin from trusted site configuration. The optional third argument to `definitions` is a dictionary of choice sources, such as `[dict create i18n_locales {fr fr-CA}]`.

```tcl
package require ttrek-web-prefs 0.1.0
set json [::ttrek::web::core::read_text [file join $project etc prefs.json]]
set defs [::ttrek::web::prefs::definitions $json {prefs_max_age_days 90}]
set config [::ttrek::web::prefs::mount $router -prefix /prefs \
    -origin https://example.org -definitions $defs]
```

The mount installs the anonymous POST route. To expose the command on app routes, create one state per request and finalize the host's validated response. Here `run_handler` represents the host's normal safe-handler invocation and response conversion.

```tcl
set state [::ttrek::web::prefs::begin $config $request]
try {
    interp alias $child prefs {} ::ttrek::web::prefs::safe_interp_prefs \
        [dict get $config -prefix] $state
    set response [run_handler $child]
    return [$state finish $response]
} finally {
    $state destroy
}
```

Each cookie uses `Path=/`, `HttpOnly`, host-only scope, and `SameSite=Lax` in a first-party deployment. HTTPS adds `Secure` and the `__Host-` name prefix. A trusted host serving an embedded preview can set `-embedded true` to emit `Secure; SameSite=None; Partitioned` for its preference cookies. This requires HTTPS or a localhost preview. Cookie names and their wire encoding are managed by the package.
