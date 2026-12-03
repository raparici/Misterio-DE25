# build_id.tcl -- writes mister_src/bm25_build_id.v, the `BUILD_DATE string BigMig's emu puts in its CONF_STR ("V,v"),
# as MiSTer's sys/build_id.tcl does: the date of the build, yymmdd. BM25_BUILD_DATE in the environment overrides it
# (a rebuild meant to reproduce an earlier bitstream byte for byte). The file is rewritten only when its text changes.
#
# Copyright (C) 2026 Ruben Aparicio (@raparici). GPL-3.0-or-later (see de25/de25_lw_regs.sv for the notice).
#
# Run from the project directory as the revision's pre-flow script
#     set_global_assignment -name PRE_FLOW_SCRIPT_FILE "quartus_sh:de25/build_id.tcl"
# or by hand before a compile:  tclsh de25/build_id.tcl
if {[info exists ::env(BM25_BUILD_DATE)] && [regexp {^[0-9]{6}$} $::env(BM25_BUILD_DATE)]} {
    set d $::env(BM25_BUILD_DATE)
} else {
    set d [clock format [clock seconds] -format %y%m%d]
}
set text "`define BUILD_DATE \"$d\"\n"
set f mister_src/bm25_build_id.v
set old ""
if {[file exists $f]} { set h [open $f r]; set old [read $h]; close $h }
if {$old ne $text} { set h [open $f w]; puts -nonewline $h $text; close $h }
puts "build_id: $f = BUILD_DATE \"$d\""
