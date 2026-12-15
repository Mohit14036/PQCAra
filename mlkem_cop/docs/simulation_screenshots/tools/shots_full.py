# GTKWave screenshots of the Encaps window: one Tcl script per view, run on Xvfb.
import json, os, re, subprocess, time
COP = 'TOP.mlkem_soc_top.i_ariane.gen_cvxif.gen_COPRO_MLKEM.i_mlkem_cop'
W = {}
path = []
for l in open('hdr_full.txt'):
    t = l.split()
    if not t: continue
    if t[0] == '$scope': path.append(t[2])
    elif t[0] == '$upscope': path.pop()
    elif t[0] == '$var': W['.'.join(path + [t[4]])] = int(t[2])
PS = 40000   # ps per cycle in the trace

def full(s):
    n = COP + ('.' + s if s else '')
    if n not in W: raise SystemExit('no signal ' + n)
    return n + ('[%d:0]' % (W[n] - 1) if W[n] > 1 else '')

VIEWS = {
 '20_full_run_all_rounds': (0, 112476, [
   '# CVA6 -> co-processor (CV-X-IF)', 'cvxif_req_i.issue_valid', 'cnt_q',
   '# memory-side slot', 'm_busy_q', 'm_op_q', 'i_lsu.busy_o', 'i_keccak.i_core.busy_o',
   '# poly slot', 'p_busy_q', 'p_op_q', 'i_poly.fire',
   '# AXI master', 'kec_owns_axi']),
 '21_full_keygen': (30328, 35387, [
   '# CVA6 -> co-processor (CV-X-IF)', 'cvxif_req_i.issue_valid', 'cnt_q',
   '# memory-side slot', 'm_busy_q', 'm_op_q', 'i_lsu.busy_o', 'i_keccak.i_core.busy_o',
   '# poly slot', 'p_busy_q', 'p_op_q', 'i_poly.fire',
   '# AXI master', 'kec_owns_axi']),
 '22_full_encaps': (35387, 39932, [
   '# CVA6 -> co-processor (CV-X-IF)', 'cvxif_req_i.issue_valid', 'cnt_q',
   '# memory-side slot', 'm_busy_q', 'm_op_q', 'i_lsu.busy_o', 'i_keccak.i_core.busy_o',
   '# poly slot', 'p_busy_q', 'p_op_q', 'i_poly.fire',
   '# AXI master', 'kec_owns_axi']),
 '23_full_decaps': (39932, 47914, [
   '# CVA6 -> co-processor (CV-X-IF)', 'cvxif_req_i.issue_valid', 'cnt_q',
   '# memory-side slot', 'm_busy_q', 'm_op_q', 'i_lsu.busy_o', 'i_keccak.i_core.busy_o',
   '# poly slot', 'p_busy_q', 'p_op_q', 'i_poly.fire',
   '# AXI master', 'kec_owns_axi']),
 '24_full_one_round_keygen_encaps_decaps': (30328, 47914, [
   '# CVA6 -> co-processor (CV-X-IF)', 'cvxif_req_i.issue_valid', 'cnt_q',
   '# memory-side slot', 'm_busy_q', 'm_op_q', 'i_lsu.busy_o', 'i_keccak.i_core.busy_o',
   '# poly slot', 'p_busy_q', 'p_op_q', 'i_poly.fire',
   '# AXI master', 'kec_owns_axi']),
}

os.makedirs('png', exist_ok=True)
xv = subprocess.Popen(['Xvfb', ':77', '-screen', '0', '1800x1000x24', '-nolisten', 'tcp'],
                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
time.sleep(2)
env = dict(os.environ, DISPLAY=':77')
try:
    import sys
    for name, (c0, c1, sigs) in VIEWS.items():
        if len(sys.argv) > 1 and name not in sys.argv[1:]: continue
        tcl = ['gtkwave::/Edit/Set_Trace_Max_Hier 2']
        for s in sigs:
            if s.startswith('#'):
                tcl.append('gtkwave::addCommentTracesFromList [list "%s"]' % s[1:].strip())
            else:
                tcl.append('gtkwave::addSignalsFromList [list {%s}]' % full(s))
        tcl.append('gtkwave::setZoomRangeTimes %d %d' % (c0 * PS, c1 * PS))
        tcl.append('gtkwave::setMarker %d' % (c0 * PS))
        open('v.tcl', 'w').write('\n'.join(tcl) + '\n')
        g = subprocess.Popen(['gtkwave', '--rcvar', 'initial_window_x 1800', '--rcvar', 'initial_window_y 1000',
                              '--rcvar', 'splash_disable on', '--rcvar', 'hide_sst on',
                              '-S', 'v.tcl', 'full.fst'], env=env, stdout=subprocess.DEVNULL,
                             stderr=subprocess.DEVNULL)
        time.sleep(40)
        subprocess.run(['xwd', '-root', '-display', ':77', '-out', 'shot.xwd'])
        g.kill(); g.wait()
        subprocess.run(['python3', 'xwd2png.py', 'shot.xwd', 'png/%s.png' % name])
        print(name, 'ok')
finally:
    xv.terminate()
