package require ttrek-web-i18n 0.2.0
package require -exact ttrek-web-prefs::manifest 0.2.0
namespace eval ::ttrek::web::prefs {}
source [file join [file dirname [info script]] definitions.tcl]

# twebserver can keep a single header alongside the list of repeated fields.
proc ::ttrek::web::prefs::header_values {message name} {
    set values {}
    if {[dict exists $message multiValueHeaders]} {
        dict for {key repeated} [dict get $message multiValueHeaders] {
            if {[string equal -nocase $key $name]} {lappend values {*}$repeated}
        }
    }
    if {[dict exists $message headers]} {
        dict for {key value} [dict get $message headers] {
            if {[string equal -nocase $key $name] && $value ni $values} {lappend values $value}
        }
    }
    return $values
}

proc ::ttrek::web::prefs::begin {config request} {
    return [Request new $config $request]
}

oo::class create ::ttrek::web::prefs::Request {
    variable definitions writable cookiePrefix attributes values staged applied

    constructor {config request} {
        set definitions [dict get $config -definitions]
        set origin [dict get $config -origin]
        if {![regexp {^https?://([A-Za-z0-9.-]+|\[[0-9a-fA-F:]+\])(?::([1-9][0-9]{0,4}))?$} $origin -> hostname port] ||
            ($port ne {} && $port > 65535)} {
            error "A configured HTTP or HTTPS origin is required for preferences."
        }
        set embedded [dict get $config -embedded]
        set secure [string match https://* $origin]
        if {$embedded && !$secure && $hostname ne "localhost" && ![string match *.localhost $hostname]} {
            error "Embedded preference cookies require HTTPS or a localhost preview."
        }
        set cookiePrefix ttrek_pref_
        set attributes "Path=/; HttpOnly"
        if {$secure || $embedded} {
            set cookiePrefix __Host-ttrek_pref_
            append attributes "; Secure"
        }
        # Browsers share a hostname's cookie jar across ports. Keep independent
        # standalone apps on nondefault ports from reading each other's choices.
        if {$port ne {} && $port != ($secure ? 443 : 80)} {append cookiePrefix ${port}_}
        if {$embedded} {
            append attributes "; SameSite=None; Partitioned"
        } else {
            append attributes "; SameSite=Lax"
        }
        set writable [expr {[dict get $request method] eq "POST" &&
            [::ttrek::web::prefs::header_values $request origin] eq [list $origin]}]
        set values {}
        set staged {}
        set applied {}
        set seen {}
        foreach header [::ttrek::web::prefs::header_values $request cookie] {
            foreach raw [split $header ";"] {
                set pair [string trim $raw " \t"]
                set at [string first = $pair]
                if {$at < 1 || [string first $cookiePrefix $pair] != 0} continue
                set key [string range $pair [string length $cookiePrefix] $at-1]
                if {![dict exists $definitions $key]} continue
                # Ambiguous (e.g. legacy path-scoped) cookies have no explicit value.
                if {[dict exists $seen $key]} {dict unset values $key; continue}
                dict set seen $key 1
                set wire [string range $pair $at+1 end]
                if {[dict exists $definitions $key wire $wire]} {
                    dict set values $key [dict get $definitions $key wire $wire]
                }
            }
        }
    }

    method require_write {} {
        if {!$writable} {throw {TTREK DATA 403} "Saving preferences requires a POST from this site's origin."}
    }

    method preference {operation args} {
        set arities {get 1 exists 1 choices 1 set 2 unset 1 apply 0}
        if {![dict exists $arities $operation] || [llength $args] != [dict get $arities $operation]} {
            throw {TTREK DATA 422} "Invalid prefs operation or argument count."
        }
        if {$operation in {set unset apply}} {my require_write}
        if {$operation eq "apply"} {
            set applied $staged
            return {}
        }
        lassign $args key value
        if {![dict exists $definitions $key]} {throw {TTREK DATA 422} "Unknown preference."}
        switch -- $operation {
            get {
                if {[dict exists $values $key]} {return [dict get $values $key]}
                return [dict get $definitions $key default]
            }
            exists {return [dict exists $values $key]}
            choices {return [dict get $definitions $key choices]}
            set {
                if {$value ni [dict get $definitions $key choices]} {throw {TTREK DATA 422} "Invalid preference value."}
                dict set values $key $value
                dict set staged $key $value
            }
            unset {
                dict unset values $key
                # An explicit unset also expires a stale or unrecognized browser value.
                dict set staged $key {}
            }
        }
        return {}
    }

    method finish {response} {
        set status [dict get $response statusCode]
        if {![dict size $applied] || $status < 200 || $status >= 400} {return $response}
        set cookies {}
        foreach line [::ttrek::web::prefs::header_values $response Set-Cookie] {
            set name [lindex [split $line =] 0]
            if {[string first $cookiePrefix $name] != 0 ||
                ![dict exists $applied [string range $name [string length $cookiePrefix] end]]} {
                lappend cookies $line
            }
        }
        dict for {key choice} $applied {
            set wire {}
            set age 0
            if {$choice ne {}} {
                set wire [::ttrek::web::prefs::encode_choice $choice]
                set age [expr {86400 * [dict get $definitions $key maxAgeDays]}]
            }
            lappend cookies "$cookiePrefix$key=$wire; $attributes; Max-Age=$age"
        }
        foreach field {headers multiValueHeaders} {
            if {![dict exists $response $field]} continue
            foreach name [dict keys [dict get $response $field]] {
                if {[string equal -nocase $name Set-Cookie]} {dict unset response $field $name}
            }
        }
        dict set response multiValueHeaders Set-Cookie $cookies
        return $response
    }
}

# The mount prefix and object are fixed by the trusted host before creating the alias.
proc ::ttrek::web::prefs::safe_interp_prefs {prefix state args} {
    if {![llength $args]} {throw {TTREK DATA 422} "Expected a prefs operation."}
    tailcall $state preference {*}$args
}

proc ::ttrek::web::prefs::mount {router context} {
    set options [::ttrek::web::core::mount_options $context]
    if {[dict exists $context origin]} {dict set options -origin [dict get $context origin]}
    if {[dict exists $context app manifest prefsDefinitions]} {
        dict set options -definitions [dict get $context app manifest prefsDefinitions]
        dict set options -embedded true
    }
    set config [::ttrek::web::core::options {
        -prefix /prefs -origin {} -definitions {} -embedded false
    } {*}$options]
    set prefix [::ttrek::web::core::normalize_prefix [dict get $config -prefix] false]
    dict set config -prefix $prefix
    set manifest [::ttrek::web::core::manifest ttrek-web-prefs]
    ::ttrek::web::core::install $router [::ttrek::web::core::route_plan $manifest $prefix $config]
    return [dict create service $config]
}

proc ::ttrek::web::prefs::submit {config request context params} {
    set state [begin $config $request]
    try {
        # Reject the origin before consuming the form or changing any preference.
        $state require_write
        set form [::ttrek::web::core::form $request 8192]
        set target /
        if {[dict exists $form return_to]} {
            set target [dict get $form return_to]
            set path [lindex [split $target ?#] 0]
            if {[string length $target] > 4096 || ![string match /* $target] ||
                [regexp {[^!-~]|\\} $target] || [catch {::ttrek::web::core::decode $path} path] ||
                [string match //* $path] || [regexp {[%\\[:cntrl:]]} $path]} {
                throw {TTREK DATA 400} "Expected a local return_to path."
            }
            dict unset form return_to
        }
        switch -- [lsort [dict keys $form]] {
            {key value} {$state preference set [dict get $form key] [dict get $form value]}
            {key unset} {
                if {[dict get $form unset] ne "1"} {throw {TTREK DATA 400} "Expected unset=1."}
                $state preference unset [dict get $form key]
            }
            default {throw {TTREK DATA 400} "Submit key and value, or key and unset=1."}
        }
        $state preference apply
        set response [::ttrek::web::core::response 303 {}]
        dict set response headers location $target
        return [$state finish $response]
    } trap {WEB CORE} {message options} - trap {TTREK DATA} {message options} {
        return [::ttrek::web::core::response [lindex [dict get $options -errorcode] 2] [::ttrek::web::i18n::error_text ttrek-web-prefs $context $message $options] text/plain]
    } finally {$state destroy}
}

package provide ttrek-web-prefs 0.2.0
package provide ttrek-web-prefs::handler 1.0
