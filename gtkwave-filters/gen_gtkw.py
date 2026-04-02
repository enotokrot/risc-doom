#!/usr/bin/env python3
"""
gen_gtkw.py — reads sim/tb_suite.vcd and writes gtkwave-filters/cpu_debug.gtkw
with exact signal paths as GTKWave sees them.

Run from the risc-doom project root:
    python3 gen_gtkw.py
"""
import re, sys, os

VCD   = "sim/tb_suite.vcd"
OUT   = "gtkwave-filters/cpu_debug.gtkw"

if not os.path.exists(VCD):
    print(f"ERROR: {VCD} not found — run 'make sim_suite' first")
    sys.exit(1)

# ── parse VCD: build  symbol → (bits, full_path)  ─────────────────────────
scope  = []
syms   = {}          # sym → (bits, full_dotted_path)
arrays = {}          # base_name → list of indices (for packed arrays)

with open(VCD) as f:
    for raw in f:
        line = raw.strip()

        m = re.match(r'\$scope\s+\S+\s+(\S+)\s+\$end', line)
        if m:
            scope.append(m.group(1)); continue

        if re.match(r'\$upscope', line):
            if scope: scope.pop()
            continue

        # $var type bits sym name [range] $end
        m = re.match(r'\$var\s+(\S+)\s+(\d+)\s+(\S+)\s+(\S+)', line)
        if m:
            vtype, bits, sym, name = m.group(1), int(m.group(2)), m.group(3), m.group(4)
            if vtype == 'parameter': continue
            # strip trailing [n] from name
            base = re.sub(r'\[\d+\]$', '', name)
            path = '.'.join(scope + [base])
            syms[sym] = (bits, path)

# ── build lookup: path → bits  ─────────────────────────────────────────────
path_bits = {}
for sym, (bits, path) in syms.items():
    # keep widest if duplicated (arrays)
    if path not in path_bits or bits > path_bits[path]:
        path_bits[path] = bits

def sig(path):
    """Return (bits, path) or None if not found."""
    if path in path_bits:
        return path_bits[path], path
    return None

# ── ordered signal list with section headers  ──────────────────────────────
# Each entry: ("divider", label)  or  ("signal", dotted_path)
ROOT = "tb_rv32im_suite"
DUT  = ROOT + ".dut"
ALU  = DUT  + ".u_alu"
DEC  = DUT  + ".u_decode"
HAZ  = DUT  + ".u_hazard"
REG  = DUT  + ".u_regfile"

SECTIONS = [
    ("divider", "CLOCK & RESET"),
    ("signal",  ROOT + ".clk"),
    ("signal",  ROOT + ".rst_n"),

    ("divider", "IF STAGE"),
    ("signal",  DUT  + ".pc"),
    ("signal",  DUT  + ".ifid_pc"),
    ("signal",  DUT  + ".ifid_instr"),
    ("signal",  DUT  + ".ifid_valid"),
    ("signal",  DUT  + ".stall_pc"),
    ("signal",  DUT  + ".stall_if_id"),
    ("signal",  DUT  + ".flush_if_id"),

    ("divider", "ID STAGE"),
    ("signal",  DUT  + ".id_rs1_addr"),
    ("signal",  DUT  + ".id_rs2_addr"),
    ("signal",  DUT  + ".id_rd_addr"),
    ("signal",  DUT  + ".id_alu_op"),
    ("signal",  DUT  + ".id_imm"),
    ("signal",  DUT  + ".id_reg_write"),
    ("signal",  DUT  + ".id_mem_read"),
    ("signal",  DUT  + ".id_mem_write"),
    ("signal",  DUT  + ".id_branch"),
    ("signal",  DUT  + ".id_jump"),
    ("signal",  DUT  + ".id_ecall"),
    ("signal",  DUT  + ".id_result_src"),

    ("divider", "EX STAGE  (ID/EX register)"),
    ("signal",  DUT  + ".idex_pc"),
    ("signal",  DUT  + ".idex_rs1_addr"),
    ("signal",  DUT  + ".idex_rs2_addr"),
    ("signal",  DUT  + ".idex_rd_addr"),
    ("signal",  DUT  + ".idex_alu_op"),
    ("signal",  DUT  + ".fwd_a"),
    ("signal",  DUT  + ".fwd_b"),
    ("signal",  DUT  + ".alu_a"),
    ("signal",  DUT  + ".alu_b"),
    ("signal",  DUT  + ".ex_alu_result"),
    ("signal",  DUT  + ".ex_zero"),
    ("signal",  DUT  + ".ex_negative"),
    ("signal",  DUT  + ".ex_branch_cond"),
    ("signal",  DUT  + ".ex_branch_taken"),
    ("signal",  DUT  + ".pc_branch_target"),
    ("signal",  DUT  + ".pc_redirect"),
    ("signal",  DUT  + ".flush_id_ex"),
    ("signal",  DUT  + ".idex_mem_read"),
    ("signal",  DUT  + ".idex_mem_write"),
    ("signal",  DUT  + ".idex_mem_funct3"),

    ("divider", "MEM STAGE  (EX/MEM register)"),
    ("signal",  DUT  + ".exmem_alu_result_r"),
    ("signal",  DUT  + ".exmem_rd_addr_r"),
    ("signal",  DUT  + ".exmem_mem_read"),
    ("signal",  DUT  + ".exmem_mem_write"),
    ("signal",  DUT  + ".exmem_mem_funct3"),
    ("signal",  DUT  + ".dmem_addr"),
    ("signal",  DUT  + ".dmem_wdata"),
    ("signal",  DUT  + ".dmem_we"),
    ("signal",  DUT  + ".mem_rdata_ext"),
    ("signal",  DUT  + ".exmem_result_src"),
    ("signal",  DUT  + ".exmem_ecall"),

    ("divider", "WB STAGE  (MEM/WB register)"),
    ("signal",  DUT  + ".wb_rd_addr"),
    ("signal",  DUT  + ".wb_rd_data"),
    ("signal",  DUT  + ".wb_reg_write"),
    ("signal",  DUT  + ".memwb_alu_result"),
    ("signal",  DUT  + ".memwb_mem_rdata"),
    ("signal",  DUT  + ".memwb_result_src"),

    ("divider", "HALT / TRAP"),
    ("signal",  DUT  + ".halt"),
    ("signal",  DUT  + ".trap"),
    ("signal",  DUT  + ".memwb_ecall"),

    ("divider", "HAZARD UNIT"),
    ("signal",  HAZ  + ".load_use"),
    ("signal",  HAZ  + ".control_hazard"),
    ("signal",  HAZ  + ".stall_pc"),
    ("signal",  HAZ  + ".stall_if_id"),
    ("signal",  HAZ  + ".flush_id_ex"),
    ("signal",  HAZ  + ".flush_if_id"),
    ("signal",  HAZ  + ".fwd_a"),
    ("signal",  HAZ  + ".fwd_b"),

    ("divider", "ALU INTERNALS"),
    ("signal",  ALU  + ".a"),
    ("signal",  ALU  + ".b"),
    ("signal",  ALU  + ".alu_op"),
    ("signal",  ALU  + ".result"),
    ("signal",  ALU  + ".zero"),
    ("signal",  ALU  + ".negative"),
    ("signal",  ALU  + ".div_by_zero"),
    ("signal",  ALU  + ".signed_overflow"),
    ("signal",  ALU  + ".mul_ss"),

    ("divider", "REGISTER FILE"),
    ("signal",  REG  + ".rs1_addr"),
    ("signal",  REG  + ".rs1_data"),
    ("signal",  REG  + ".rs2_addr"),
    ("signal",  REG  + ".rs2_data"),
    ("signal",  REG  + ".rd_addr"),
    ("signal",  REG  + ".rd_data"),
    ("signal",  REG  + ".rd_we"),

    ("divider", "TESTBENCH"),
    ("signal",  ROOT + ".dbg_pc"),
    ("signal",  ROOT + ".halt"),
    ("signal",  ROOT + ".cyc"),
    ("signal",  ROOT + ".imem_addr"),
    ("signal",  ROOT + ".imem_data"),
]

# ── write .gtkw  ───────────────────────────────────────────────────────────
os.makedirs("gtkwave-filters", exist_ok=True)

found   = 0
missing = []

with open(OUT, "w") as f:
    f.write("[timestart] 0\n")
    f.write("[size] 1500 900\n")
    f.write("[pos] -1 -1\n")
    f.write("*-22.000000 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1\n")
    f.write("[treeopen] tb_rv32im_suite.\n")
    f.write("[treeopen] tb_rv32im_suite.dut.\n")
    f.write("\n")

    for kind, value in SECTIONS:
        if kind == "divider":
            f.write("@28\n")
            f.write(f"-{'═'*6}  {value}  {'═'*6}\n")
        else:
            result = sig(value)
            if result is None:
                missing.append(value)
                # write it anyway — GTKWave will just skip unknown names
                f.write("@8\n")
                f.write(f"{value}\n")
            else:
                bits, path = result
                found += 1
                f.write("@8\n")
                f.write(f"{path}\n")

    f.write("\n[pattern_trace] 1\n[pattern_trace] 0\n")

print(f"\nWrote {OUT}")
print(f"  signals found in VCD : {found}")
if missing:
    print(f"  not found in VCD     : {len(missing)}")
    for m in missing:
        print(f"    MISSING: {m}")
else:
    print("  all signals found — no path mismatches")

# ── also print what IS in VCD under dut (helps debugging)  ────────────────
print("\nAll multi-bit signals found under 'dut' in VCD:")
for path, bits in sorted(path_bits.items()):
    if 'dut' in path and bits > 1:
        print(f"  {bits:3d}b  {path}")
