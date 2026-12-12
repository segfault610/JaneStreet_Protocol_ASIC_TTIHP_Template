#!/usr/bin/env python3
"""Test of the tests: put one bug at a time into the lane and check that a testbench notices it.

  python3 mutate.py        (needs iverilog; takes a few minutes)
"""
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
RTL = os.path.join(HERE, "..", "..", "rtl")
FILES = ["pg_pkg.sv", "pg_timebase.sv", "pg_bitpath.sv", "pg_lane.sv"]

# file, correct text, wrong text. Every text must occur exactly once.
BUGS = [
    ("pg_timebase.sv", "wire resync = rx_edge && !blank;", "wire resync = rx_edge;"),
    ("pg_timebase.sv", "assign tick = (cnt[15:1] == 15'd0);", "assign tick = (cnt == 16'd0);"),
    ("pg_timebase.sv", "{1'b0, acc} + {1'b0, frac}", "{1'b0, acc} + {1'b0, frac} + 9'd1"),
    ("pg_timebase.sv", "else if (tick) blank <= 1'b0;", "else if (sync_phase) blank <= 1'b0;"),
    ("pg_bitpath.sv", "stuff_same ? !last : 1'b0", "stuff_same ? last : 1'b0"),
    ("pg_bitpath.sv", "(run == 3'd7) ? 3'd7 : run + 3'd1", "run + 3'd1"),
    ("pg_bitpath.sv", "run_inc : {2'b00, stuff_same}", "run_inc : 3'd0"),
    ("pg_bitpath.sv", "crc[0] ^ (tx_en ? tx_data : rx_bit)", "crc[0] ^ (tx_en ? tx_bit : rx_bit)"),
    ("pg_bitpath.sv", "wire logic rx_stuff = stuff_due && (rx_flush || !rx_raw);", "wire logic rx_stuff = stuff_due;"),
    ("pg_bitpath.sv", "if (rx_en && !rx_quad) rx_prev <= rx_lvl;", "if (rx_en) rx_prev <= rx_lvl;"),
    ("pg_lane.sv", "r[instr[9:8]] != 16'd1", "r[instr[9:8]] != 16'd0"),
    ("pg_lane.sv", "wire logic w_timeout = w_count && (r[3] == 16'd0);", "wire logic w_timeout = w_count && (r[3] == 16'd1);"),
    ("pg_lane.sv", "bits_done + 4'd1 == n", "bits_done == n"),
    ("pg_lane.sv", "if (is_call) link <= pc_inc;", "if (is_call) link <= pc;"),
    ("pg_lane.sv", "4'd14:   jump = (pin_in[0] != pin_out[0]);", "4'd14:   jump = (pin_in[0] == pin_out[0]);"),
    ("pg_lane.sv", "res = {1'b0, b[15:1]}; res_c = b[0];", "res = {1'b0, b[15:1]}; res_c = b[15];"),
    ("pg_lane.sv", "if (idle || halted)   armed <= 1'b0;", "if (halted)   armed <= 1'b0;"),
    ("pg_lane.sv", "if (edge_now)                     quiet <= 4'd0;", "if (tick && edge_now)                     quiet <= 4'd0;"),
    ("pg_lane.sv", "if (bitcfg[6]) pin_out[1] <= !tx_line;", "if (bitcfg[6]) pin_out[1] <= tx_line;"),
    ("pg_lane.sv", ".rx_inv(is_in && arg[3])", ".rx_inv(arg[3])"),
    ("pg_lane.sv", "if ((is_imm1 && instr[11]) || is_imm2", "if (is_imm1 || is_imm2"),
]


def run(files):
    with tempfile.TemporaryDirectory() as d:
        sim = os.path.join(d, "lane.vvp")
        subprocess.run(["iverilog", "-g2012", "-s", "tb_lane", "-o", sim, *files, os.path.join(HERE, "tb_lane.sv")],
                       check=True, stderr=subprocess.DEVNULL)
        out = subprocess.run(["vvp", "-n", sim], cwd=HERE, capture_output=True, text=True).stdout
        return "\nPASS" in "\n" + out


def main():
    with open(os.path.join(HERE, "vectors.txt"), "w") as f:
        subprocess.run([sys.executable, os.path.join(HERE, "gen_vectors.py"), "7", "150", "800"], stdout=f, check=True)
    good = [os.path.join(RTL, f) for f in FILES]
    if not run(good):
        sys.exit("the correct design does not pass")
    missed = 0
    with tempfile.TemporaryDirectory() as d:
        bad = os.path.join(d, "bug.sv")
        for name, right, wrong in BUGS:
            text = open(os.path.join(RTL, name)).read()
            if text.count(right) != 1:
                sys.exit("text not found exactly once in %s: %s" % (name, right))
            open(bad, "w").write(text.replace(right, wrong))
            passed = run([bad if f.endswith("/" + name) else f for f in good])
            missed += passed
            print("%-8s %-16s %s" % ("MISSED" if passed else "caught", name, wrong))
    print("%d of %d bugs caught" % (len(BUGS) - missed, len(BUGS)))
    sys.exit(missed != 0)


if __name__ == "__main__":
    main()
