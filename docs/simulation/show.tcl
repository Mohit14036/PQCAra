# Add the PQC unit signals of lane 0 to the waveform, in a readable order, and name the FSM states and ops.
set key "gen_lanes\[0\].i_lane.i_vfus.i_vfu_pqc."
set want {state_q op_q elem_cnt vfu_operation_valid_i pqc_operand_valid_i pqc_operand_i comp_done pqc_result_req_o pqc_result_wdata_o pqc_result_last_o pqc_vinsn_done_o}
set nf [gtkwave::getNumFacs]
for {set i 0} {$i < $nf} {incr i} {
    set n [gtkwave::getFacName $i]
    set p [string first $key $n]
    if {$p < 0} continue
    set rest [string range $n [expr {$p + [string length $key]}] end]
    set base [lindex [split $rest "\["] 0]
    if {[string first "." $base] >= 0} continue
    set found($base) $n
}
gtkwave::/Edit/Insert_Comment "PQC unit, lane 0 (vfu_pqc)"
foreach w $want {
    if {[info exists found($w)]} { gtkwave::addSignalsFromList [list $found($w)] } else { puts "missing $w" }
}
gtkwave::/Edit/UnHighlight_All
foreach {w f} {state_q state.flt op_q op.flt} {
    gtkwave::highlightSignalsFromList [list $found($w)]
    set idx [gtkwave::setCurrentTranslateFile "/tmp/claude-1000/s/516696776535/scratchpad/wave/$f"]
    gtkwave::installFileFilter $idx
    gtkwave::/Edit/UnHighlight_All
}
gtkwave::setZoomRangeTimes 2700 13800
