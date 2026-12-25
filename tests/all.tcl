lappend auto_path [file dirname [file dirname [file normalize [info script]]]]
package require tcltest
::tcltest::configure {*}$argv -singleproc true -testdir [file dirname [file normalize [info script]]]
exit [::tcltest::runAllTests]
