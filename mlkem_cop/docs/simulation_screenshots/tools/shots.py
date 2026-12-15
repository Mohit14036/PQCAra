# GTKWave screenshots of the Encaps window: one Tcl script per view, run on Xvfb.
import json, os, re, subprocess, time
COP = 'TOP.mlkem_soc_top.i_ariane.gen_cvxif.gen_COPRO_MLKEM.i_mlkem_cop'
W = {}
path = []
for l in open('hdr.txt'):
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
 '01_encaps_overview': (0, 4700, [
   '# CV-X-IF (from CVA6)', 'cvxif_req_i.issue_valid', 'issue_fire', 'cvxif_req_i.commit_valid',
   '# work queue and executor', 'cnt_q', 'm_busy_q', 'm_op_q', 'p_busy_q', 'p_op_q',
   '# units', 'i_lsu.busy_o', 'i_keccak.ph_q', 'i_keccak.i_core.busy_o', 'i_poly.run_q', 'i_poly.op_q', 'i_poly.fire',
   '# AXI master', 'kec_owns_axi']),
 '02_ntt_layers': (722, 862, [
   'clk_i', '# poly unit command', 'i_poly.start_i', 'i_poly.op_q', 'i_poly.dst_q',
   '# step sequencing', 'i_poly.m_q', 'i_poly.s_q', 'i_poly.fire', 'i_poly.stall', 'i_poly.rx', 'i_poly.ry',
   '# rows read (bank ports a)', 'i_poly.x_2', 'i_poly.y_2',
   '# rows written (bank ports b)', 'i_poly.wr_bf', 'i_poly.nx', 'i_poly.ny', 'i_poly.done_o']),
 '02b_ntt_layer0_detail': (722, 752, [
   'clk_i', 'i_poly.op_q', 'i_poly.m_q', 'i_poly.s_q', 'i_poly.fire', 'i_poly.rx', 'i_poly.ry',
   '# 8 lanes: rows X and Y in, 8 x 12-bit coefficients each', 'i_poly.x_2', 'i_poly.y_2',
   '# lane 0 butterfly (a, b -> a\', b\')', 'i_poly.gen_lane[0].i_mulmod.a_i', 'i_poly.gen_lane[0].i_mulmod.b_i',
   'i_poly.gen_lane[0].i_mulmod.res_o',
   '# rows written 9 cycles after the read', 'i_poly.wr_bf', 'i_poly.nx', 'i_poly.ny']),
 '03_keccak_noise': (667, 760, [
   'clk_i', '# Keccak unit command', 'i_keccak.start_i', 'i_keccak.op_q', 'i_keccak.ph_q', 'i_keccak.imm1_q',
   '# sponge core (2 rounds per cycle)', 'i_keccak.i_core.busy_o', 'i_keccak.i_core.rnd_q', 'i_keccak.core_out_n',
   'i_keccak.core_take',
   '# CBD sampler, one row per cycle', 'i_keccak.sc_q', 'i_keccak.w_q', 'i_keccak.mem_en_o', 'i_keccak.mem_addr_o',
   'i_keccak.mem_wdata_o', 'i_keccak.done_o']),
 '04_keccak_gena': (1336, 1480, [
   'clk_i', '# GENA: SampleNTT', 'i_keccak.op_q', 'i_keccak.ph_q', 'i_keccak.i_core.busy_o', 'i_keccak.i_core.rnd_q',
   '# rejection sampler', 'i_keccak.sc_q', 'i_keccak.cc_q', 'i_keccak.n_q', 'i_keccak.w_q',
   'i_keccak.mem_en_o', 'i_keccak.mem_addr_o', 'i_keccak.mem_wdata_o']),
 '05_lsu_pload': (496, 566, [
   'clk_i', '# PLOAD command', 'i_lsu.start_i', 'i_lsu.store_q', 'i_lsu.d_q', 'i_lsu.cmp_q', 'i_lsu.state_q',
   '# AXI read', 'i_lsu.ar_fire', 'i_lsu.r_fire', 'i_lsu.cnt_q',
   '# rows to the poly memory', 'i_lsu.e_vld_q', 'i_lsu.w_vld_q', 'i_lsu.mem_en_o', 'i_lsu.mem_addr_o',
   'i_lsu.mem_wdata_o', 'i_lsu.done_o']),
 '06_lsu_pstore': (3894, 3990, [
   'clk_i', '# PSTORE command (Compress_d, ByteEncode_d)', 'i_lsu.start_i', 'i_lsu.store_q', 'i_lsu.d_q',
   'i_lsu.cmp_q', 'i_lsu.state_q',
   '# rows from the poly memory', 'i_lsu.mem_en_o', 'i_lsu.mem_addr_o', 'i_lsu.mem_rdata_i',
   '# AXI write', 'i_lsu.aw_fire', 'i_lsu.w_fire', 'i_lsu.cnt_q', 'i_lsu.done_o']),
 '07_dual_issue': (700, 1160, [
   'clk_i', '# CV-X-IF issue', 'cvxif_req_i.issue_valid', 'cvxif_req_i.issue_req.instr', 'issue_fire', 'cnt_q',
   '# memory-side slot', 'm_go_q', 'm_busy_q', 'm_op_q', 'lsu_busy', 'i_keccak.ph_q',
   '# poly slot (runs at the same time)', 'p_go_q', 'p_busy_q', 'p_op_q', 'i_poly.fire',
   '# hazard check', 'head_clash']),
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
                              '-S', 'v.tcl', 'encaps.fst'], env=env, stdout=subprocess.DEVNULL,
                             stderr=subprocess.DEVNULL)
        time.sleep(14)
        subprocess.run(['xwd', '-root', '-display', ':77', '-out', 'shot.xwd'])
        g.kill(); g.wait()
        subprocess.run(['python3', 'xwd2png.py', 'shot.xwd', 'png/%s.png' % name])
        print(name, 'ok')
finally:
    xv.terminate()
