if {![package vsatisfies [package provide Tcl] 8.6-10]} {return}
package ifneeded ttrek-web-prefs::manifest 0.2.0 [list apply {{dir} {
    package require ttrek-web-core 0.3.0
    ::ttrek::web::core::register ttrek-web-prefs $dir
    package provide ttrek-web-prefs::manifest 0.2.0
}} $dir]
package ifneeded ttrek-web-prefs 0.2.0 [list source [file join $dir library prefs.tcl]]
package ifneeded ttrek-web-prefs::handler 1.0 [list package require -exact ttrek-web-prefs 0.2.0]
