proc ::ttrek::web::prefs::days {value} {
    if {![regexp {^[1-9][0-9]{0,2}$} $value] || $value > 400} {
        error "Cookie lifetime must be an integer from 1 to 400 days."
    }
    return $value
}

# Precompute a reversible wire representation for each declared choice.
proc ::ttrek::web::prefs::encode_choice {choice} {
    set bytes [encoding convertto utf-8 $choice]
    if {$choice eq {} || [string length $bytes] > 128 || [regexp {[[:cntrl:]]} $choice]} {
        error "Preference choices must contain 1 to 128 UTF-8 bytes and no control characters."
    }
    binary scan $bytes cu* octets
    set wire {}
    foreach octet $octets {
        set char [format %c $octet]
        if {[regexp {^[A-Za-z0-9._~-]$} $char]} {
            append wire $char
        } else {
            append wire [format %%%02X $octet]
        }
    }
    return $wire
}

proc ::ttrek::web::prefs::definitions {json {settings {}} {sources {}}} {
    set settings [::ttrek::web::core::options {prefs_max_age_days 365} {*}$settings]
    set lifetime [days [dict get $settings prefs_max_age_days]]
    lassign [::tjson::json_to_typed -maxbytes 65536 -maxdepth 4 $json] type entries
    if {$type ne "M" || [dict size $entries] > 32} {
        error "Expected a preference definitions object with at most 32 keys."
    }
    set result {}
    set cookieBytes 0
    dict for {key node} $entries {
        if {![regexp {^[a-z][a-z0-9_]{0,31}$} $key]} {error "Invalid preference key: $key"}
        set spec [::ttrek::web::core::fields $node {} {choices L choicesFrom S default S maxAgeDays N}]
        if {[dict exists $spec choices] == [dict exists $spec choicesFrom]} {
            error "$key must declare exactly one of choices and choicesFrom."
        }
        if {[dict exists $spec choices]} {
            set choices [::ttrek::web::core::strings [dict get $spec choices]]
        } else {
            set source [lindex [dict get $spec choicesFrom] 1]
            if {$source ne "i18n_locales" || ![dict exists $sources $source]} {
                error "Unavailable preference choices source for $key: $source"
            }
            set choices [dict get $sources $source]
        }
        set age $lifetime
        if {[dict exists $spec maxAgeDays]} {set age [days [lindex [dict get $spec maxAgeDays] 1]]}
        set default {}
        if {[dict exists $spec default]} {
            set default [lindex [dict get $spec default] 1]
            if {$default ni $choices} {error "The default for $key must be one of its choices."}
        }
        set wire {}
        set longest 0
        foreach choice $choices {
            set encoded [encode_choice $choice]
            if {[dict exists $wire $encoded]} {error "Duplicate choice in $key"}
            dict set wire $encoded $choice
            set longest [expr {max($longest, [string length $encoded])}]
        }
        # Reserve space for every choice in one subsequent Cookie header, even
        # when visitors save them one at a time in different requests.
        incr cookieBytes [expr {[string length "__Host-ttrek_pref_65535_${key}=; "] + $longest}]
        if {$cookieBytes > 4096} {error "Combined preference cookies exceed the 4096-byte budget."}
        dict set result $key [dict create choices $choices default $default maxAgeDays $age wire $wire]
    }
    return $result
}
