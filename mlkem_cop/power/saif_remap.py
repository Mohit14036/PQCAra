#!/usr/bin/env python3
"""Rename the scopes of a Verilator SAIF so that Vivado read_saif finds them.

Verilator writes every generate block as its own scope
(i_ariane/gen_cvxif/gen_COPRO_MLKEM/i_mlkem_cop), whereas Vivado keeps only the
module instances as hierarchical cells and joins the generate names with dots
(i_ariane/gen_cvxif.gen_COPRO_MLKEM.i_mlkem_cop). Signals declared inside a
generate block become nets of the enclosing cell with the same dotted prefix.

Usage: saif_remap.py <in.saif[.gz]> <cells.txt> <out.saif> [root] [regnets.txt[.gz]]
  cells.txt: one hierarchical cell name per line (Vivado get_cells -hier
             -filter {!IS_PRIMITIVE}), relative to the synthesised top.
  root:      SAIF scope of the synthesised top (default TOP/mlkem_soc_top).
  regnets:   lines "<register cell> <type> <output net>" from the routed
             netlist. Synthesis renames many register output nets (a_9_reg[0][3]
             drives nd__1[3]); the activity of RTL bit a_9[0][3] is then also
             written under the name of that net, so every register whose cell
             name still follows <signal>_reg<indices> is annotated.
The output has a single top instance (the root's last name), so read_saif
is used with -strip_path <that name>.
"""
import gzip
import re
import sys


def opener(p):
    return gzip.open(p, 'rt') if p.endswith('.gz') else open(p)


def esc(name):
    # Characters other than word characters and brackets that are already escaped
    # must be escaped in a SAIF identifier; the dot joins generate names.
    return re.sub(r'(?<!\\)([.])', r'\\\1', name)


def unesc(n):
    return n.replace('\\', '')


def split_cell(path, cells):
    """Split a full net/cell path into (enclosing hierarchical cell, local name)."""
    parts = path.split('/')
    for k in range(len(parts) - 1, 0, -1):
        c = '/'.join(parts[:k])
        if c in cells:
            return c, '/'.join(parts[k:])
    return '', path


def add_register_nets(regfile, cells, nets):
    act = {}
    for cell, lst in nets.items():
        for name, rest in lst:
            act[(cell, unesc(name))] = rest
    have = set(act)
    regs = []
    inner = {}      # (cell, signal) -> width of the last index seen in the netlist
    for line in opener(regfile):
        f = line.split()
        if len(f) != 3:
            continue
        reg, _, net = f
        rc, rn = split_cell(reg, cells)
        m = re.match(r'^(.*)_reg((?:\[[^\]]+\])*)$', rn)
        regs.append((rc, m, net))
        if m:
            idx = re.findall(r'\[(\d+)\]', m.group(2))
            if len(idx) == 2 and len(m.group(2)) == sum(len(i) + 2 for i in idx):
                k = (rc, m.group(1))
                inner[k] = max(inner.get(k, 0), int(idx[1]) + 1)
    found = miss = 0
    for rc, m, net in regs:
        if not m:
            miss += 1
            continue
        rest = act.get((rc, m.group(1) + m.group(2)))
        if rest is None and (rc, m.group(1)) in inner:
            # Packed two-dimensional signal (logic [A:0][B:0] x): Verilator writes
            # it as one vector, bit i*(B+1)+j.
            i, j = (int(v) for v in re.findall(r'\[(\d+)\]', m.group(2)))
            rest = act.get((rc, '%s[%d]' % (m.group(1), i * inner[(rc, m.group(1))] + j)))
        if rest is None:
            miss += 1
            continue
        nc, nn = split_cell(net, cells)
        if '(' in nn or ')' in nn:
            found += 1           # unnamed net ("(null)[0].x"): not expressible in SAIF
            continue
        if (nc, nn) not in have:
            nb = re.sub(r'\[(\d+)\]$', r'\\[\1\\]', nn)   # bit index of a bus net
            nets.setdefault(nc, []).append((nb, rest))
            have.add((nc, nn))
        found += 1
    print('registers annotated: %d, not found: %d' % (found, miss))


def main():
    src, cells_file, out = sys.argv[1:4]
    root = (sys.argv[4] if len(sys.argv) > 4 else 'TOP/mlkem_soc_top').split('/')
    cells = set(l.strip() for l in open(cells_file) if l.strip())

    header, nets = [], {}          # nets: cell path -> list of (name, rest of line)
    stack = []                     # entries: ('I', scope_path, cell, prefix) or ('N',)
    duration = None
    with opener(src) as f:
        for line in f:
            s = line.strip()
            if not stack and not s.startswith('(INSTANCE'):
                header.append(line.rstrip('\n'))
                continue
            if s.startswith('(INSTANCE'):
                name = s.split(None, 1)[1]
                if not stack:
                    stack.append(('I', [name], None, None))
                    continue
                top = stack[-1]
                path = top[1] + [name]
                if path[:len(root)] != root[:len(path)] and top[2] is None:
                    stack.append(('I', path, None, None))      # outside the design: skip
                    continue
                if top[2] is None:
                    if path == root:
                        stack.append(('I', path, '', ''))       # the synthesised top
                    else:
                        stack.append(('I', path, None, None))
                    continue
                cell, prefix = top[2], top[3]
                cand = (cell + '/' if cell else '') + prefix + name.replace('\\', '')
                if cand in cells:
                    stack.append(('I', path, cand, ''))
                else:
                    stack.append(('I', path, cell, prefix + name.replace('\\', '') + '.'))
                continue
            if s == '(NET':
                stack.append(('N',))
                continue
            if s == ')':
                if stack:
                    stack.pop()
                continue
            if stack and stack[-1][0] == 'N':
                inst = stack[-2]
                if inst[2] is None:
                    continue
                m = re.match(r'\((\S+)\s+(.*)$', s)
                if m:
                    nets.setdefault(inst[2], []).append((inst[3] + m.group(1), m.group(2)))

    if len(sys.argv) > 5:
        add_register_nets(sys.argv[5], cells, nets)

    # Write: nested instances following the cell paths.
    tree = {}
    for cell in nets:
        node = tree
        for part in (cell.split('/') if cell else []):
            node = node.setdefault(part, {})
    with open(out, 'w') as o:
        # Header in the order of the SAIF 2.0 grammar. Vivado rejects Verilator's
        # header, which has no DESIGN line before PROGRAM_NAME.
        keep = {}
        for h in header:
            m = re.match(r'\s*\((\w+)\s*(.*)\)\s*$', h)
            if m: keep[m.group(1)] = m.group(2)
        o.write('(SAIFILE\n(SAIFVERSION "2.0")\n(DIRECTION "backward")\n(DESIGN )\n')
        o.write('(VENDOR "Verilator")\n(PROGRAM_NAME "verilated_saif")\n(VERSION "1")\n')
        o.write('(DIVIDER / )\n(TIMESCALE %s)\n(DURATION %s)\n' % (keep.get('TIMESCALE', '1ps'), keep['DURATION']))

        def emit(node, path, depth):
            ind = ' ' * depth
            key = '/'.join(path)
            if key in nets:
                o.write(ind + '(NET\n')
                for n, rest in nets[key]:
                    o.write(ind + ' (' + esc(n) + ' ' + rest + '\n')
                o.write(ind + ')\n')
            for name in sorted(node):
                o.write(ind + '(INSTANCE ' + esc(re.sub(r'(?<!\\)([\[\]])', r'\\\1', name)) + '\n')
                emit(node[name], path + [name], depth + 1)
                o.write(ind + ')\n')

        o.write(' (INSTANCE ' + root[-1] + '\n')
        emit(tree, [], 2)
        o.write(' )\n)\n')
    n_nets = sum(len(v) for v in nets.values())
    print('cells with nets: %d, nets: %d' % (len(nets), n_nets))


if __name__ == '__main__':
    main()
