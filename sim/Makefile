# =============================================================================
#  sim/Makefile — iverilog simulation targets
#
#  Requires: iverilog, vvp  (sudo apt install iverilog)
#  Optional: gtkwave         (sudo apt install gtkwave)
#            verilator        (sudo apt install verilator)
# =============================================================================

RTL     := ../rtl/core
IVFLAGS := -g2012 -Wall -D SIMULATION -I$(RTL)

# Core source files (order matters for dependency-free compile)
CORE_SRC := $(RTL)/rv32im_alu.v    \
            $(RTL)/rv32im_regfile.v \
            $(RTL)/rv32im_decode.v  \
            $(RTL)/rv32im_hazard.v  \
            $(RTL)/rv32im_cpu.v

.PHONY: all alu cpu lint wave_alu wave_cpu clean help

# ------------------------------------------------------------------
#  Full RV32IM instruction test suite (48 tests)
# ------------------------------------------------------------------
suite: tb_suite
	@echo "--- Running RV32IM test suite (48 tests) ---"
	vvp tb_suite

tb_suite: tb_rv32im_suite.v $(CORE_SRC)
	iverilog $(IVFLAGS) -o tb_suite $(CORE_SRC) tb_rv32im_suite.v

wave_suite: tb_suite
	vvp tb_suite && gtkwave tb_suite.vcd &

# ------------------------------------------------------------------
#  Default: run all tests
# ------------------------------------------------------------------
all: alu cpu suite

# ------------------------------------------------------------------
#  ALU unit test
# ------------------------------------------------------------------
alu: tb_alu
	@echo "--- Running ALU testbench ---"
	vvp tb_alu

tb_alu: tb_alu.v $(RTL)/rv32im_alu.v
	iverilog $(IVFLAGS) -o tb_alu $(RTL)/rv32im_alu.v tb_alu.v

# ------------------------------------------------------------------
#  CPU integration test (default smoke-test program)
# ------------------------------------------------------------------
cpu: tb_cpu
	@echo "--- Running CPU testbench (smoke test) ---"
	vvp tb_cpu

# Run CPU with a specific hex program:  make run_cpu PROG=my_prog.hex
run_cpu: tb_cpu
	@echo "--- Running CPU testbench with $(PROG) ---"
	vvp tb_cpu +PROG=$(PROG)

tb_cpu: tb_cpu.v $(CORE_SRC)
	iverilog $(IVFLAGS) -o tb_cpu $(CORE_SRC) tb_cpu.v

# ------------------------------------------------------------------
#  Waveform viewers (opens GTKWave)
# ------------------------------------------------------------------
wave_alu: tb_alu.vcd
	gtkwave tb_alu.vcd &

wave_cpu: tb_cpu.vcd
	gtkwave tb_cpu.vcd &

# Run + open waveform in one step
run_wave_alu: alu
	gtkwave tb_alu.vcd &

run_wave_cpu: cpu
	gtkwave tb_cpu.vcd &

# ------------------------------------------------------------------
#  Lint only (no simulation binary)
#  Verilator is much more aggressive than iverilog -Wall
# ------------------------------------------------------------------
lint:
	@echo "--- Verilator lint ---"
	verilator --lint-only --Wall -I$(RTL) $(CORE_SRC)

# ------------------------------------------------------------------
#  Clean
# ------------------------------------------------------------------
clean:
	rm -f tb_alu tb_cpu tb_alu.vcd tb_cpu.vcd

# ------------------------------------------------------------------
#  Help
# ------------------------------------------------------------------
help:
	@echo "Targets:"
	@echo "  all           — build and run all tests"
	@echo "  alu           — ALU unit test"
	@echo "  cpu           — CPU smoke test"
	@echo "  run_cpu PROG= — CPU test with custom hex file"
	@echo "  wave_alu      — open GTKWave for ALU"
	@echo "  wave_cpu      — open GTKWave for CPU"
	@echo "  lint          — Verilator lint check"
	@echo "  clean         — remove build artefacts"
