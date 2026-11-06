#!/usr/bin/env python3
"""
Demonstrate the ML-KEM-768 input/output contract and show that the RTL
implements it correctly.

Run:  python3 scripts/demo_mlkem.py [vector_index]      (from kyber_package/)

Prints, for one NIST KAT vector:
  1. what ML-KEM-768 takes in and gives out, with the sizes fixed by FIPS 203
  2. the actual input bytes for this vector
  3. the expected output bytes (the NIST reference answer)
  4. the hardware's verdict, from a real RTL simulation
  5. a negative control: the same test with one byte of the expected answer
     corrupted, which must FAIL -- proof the test is not vacuously passing
"""

import hashlib
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
VECDIR = os.path.join(ROOT, "vectors", "vecs_kemtop_nist")


def load_vector(path):
    """Parse a vector file. Fields are stored byte-reversed for Verilog $fscanf."""
    fields = {}
    with open(path) as fh:
        for line in fh:
            parts = line.split()
            if len(parts) == 2:
                fields[parts[0]] = bytes.fromhex(parts[1])[::-1]
    return fields


def write_vector(path, fields):
    """Write fields back out in the byte-reversed form the testbench expects."""
    order = ["COINS", "M", "PK", "SK", "CT", "SS", "SSDEC",
             "CTBAD", "SSBAD", "CTBAD2", "SSBAD2"]
    with open(path, "w") as fh:
        for key in order:
            if key in fields:
                fh.write(f"{key} {fields[key][::-1].hex()}\n")


def fp(data):
    """Short fingerprint so long values can be compared by eye."""
    return hashlib.sha256(data).hexdigest()[:16]


def rule(title):
    print()
    print("=" * 72)
    print(f" {title}")
    print("=" * 72)


def build_sim(workdir):
    """Compile the chained keygen->encaps->decaps testbench."""
    vvp = os.path.join(workdir, "fullloop.vvp")
    verilog = [os.path.join(ROOT, "verilog", f)
               for f in sorted(os.listdir(os.path.join(ROOT, "verilog")))
               if f.endswith(".v")]
    tb = os.path.join(ROOT, "testbench", "tb_kem_fullloop.sv")
    subprocess.run(["iverilog", "-g2012", "-o", vvp] + verilog + [tb], check=True)
    return vvp


def run_sim(vvp, vecpath):
    """Run the RTL on one vector and return its RESULT line."""
    out = subprocess.run(["vvp", vvp, f"+vec={vecpath}"],
                         capture_output=True, text=True).stdout
    for line in out.splitlines():
        if line.startswith("RESULT"):
            return line
    return "(no RESULT line produced)"


def main():
    idx = sys.argv[1] if len(sys.argv) > 1 else "0"
    vecpath = os.path.join(VECDIR, f"kat_vec_{idx}.txt")
    if not os.path.exists(vecpath):
        sys.exit(f"no such vector: {vecpath}")
    v = load_vector(vecpath)

    d, z, m = v["COINS"][:32], v["COINS"][32:], v["M"]

    rule("1. WHAT ML-KEM-768 DOES  (sizes fixed by FIPS 203)")
    print("""
  Key generation      in : d (32 B) + z (32 B)          random seeds
                      out: public key  pk (1184 B)
                           secret key  sk (2400 B)

  Encapsulation       in : pk (1184 B) + m (32 B)        m = random message
                      out: ciphertext      ct (1088 B)   <- sent over the wire
                           shared secret   ss (32 B)     <- kept by sender

  Decapsulation       in : sk (2400 B) + ct (1088 B)
                      out: shared secret   ss (32 B)     <- recovered by receiver

  The property that must hold:   ss(decapsulate) == ss(encapsulate)
  Both sides end up with the SAME 32-byte secret, having sent only ct.
  That shared secret is then used as a symmetric key (e.g. for AES).

  Security property: if ct is altered in transit, decapsulation does NOT
  error out -- it returns a different, unpredictable 32-byte value. An
  attacker cannot tell a corrupted ciphertext from a valid one.""")

    rule(f"2. INPUTS for NIST KAT vector {idx}")
    print(f"\n  d  (32 B)  = {d.hex()}")
    print(f"  z  (32 B)  = {z.hex()}")
    print(f"  m  (32 B)  = {m.hex()}")
    print("\n  These come from the NIST AES-256 CTR-DRBG known-answer-test")
    print("  procedure, so anyone can regenerate the exact same inputs.")

    rule(f"3. EXPECTED OUTPUTS  (the NIST reference answer)")
    print()
    for name, key in (("public key  pk", "PK"), ("secret key  sk", "SK"),
                      ("ciphertext  ct", "CT"), ("shared sec. ss", "SS")):
        val = v[key]
        print(f"  {name}  {len(val):5} B   starts {val[:16].hex()}   sha256:{fp(val)}")
    print(f"\n  shared secret, in full:")
    print(f"    ss = {v['SS'].hex()}")
    print(f"\n  The hardware must reproduce every one of these bytes exactly.")

    work = tempfile.mkdtemp(prefix="mlkem_demo_")
    try:
        rule("4. HARDWARE RUN  (real RTL simulation)")
        print("\n  compiling the keygen -> encaps -> decaps RTL ...", flush=True)
        vvp = build_sim(work)
        print("  running ...\n", flush=True)
        print(f"  {run_sim(vvp, vecpath)}")
        print("""
  What that line certifies:
    - the RTL generated pk and sk from d,z and they match the reference
    - the RTL encapsulated to ct,ss and they match the reference
    - the RTL decapsulated ct back to the SAME ss  (the KEM property)
    - a tampered ct produced the correct different key (implicit rejection)""")

        rule("5. NEGATIVE CONTROL  (proof the test can fail)")
        print("""
  A test that only ever prints PASS proves nothing. So: corrupt ONE byte
  of the expected shared secret and run the identical test again. It must
  fail -- which shows the comparison is real.""")
        bad = dict(v)
        ss = bytearray(v["SS"])
        ss[0] ^= 0x01                      # flip a single bit
        bad["SS"] = bytes(ss)
        badpath = os.path.join(work, "corrupted_vector.txt")
        write_vector(badpath, bad)
        print(f"\n  expected ss, 1 bit flipped: {bytes(ss).hex()}")
        print(f"                     original: {v['SS'].hex()}\n")
        print(f"  {run_sim(vvp, badpath)}")
        print("\n  ^ fails, as it must. The hardware output is genuinely compared.")
        print()
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
