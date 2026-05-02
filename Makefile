# =============================================================================
#  Makefile — risc-doom top-level build system
#
#  Targets:
#    sim       — run all iverilog simulations (calls sim/Makefile)
#    sim_alu   — ALU unit test only
#    sim_cpu   — CPU integration test only
#    lint      — Verilator lint on all RTL
#    syn       — Quartus synthesis (requires Quartus Prime Lite in PATH)
#    pgm       — Program FPGA via USB Blaster (quartus_pgm)
#    clean     — remove build artefacts
# =============================================================================

RTL      := rtl/core rtl/memory rtl/peripherals
IVFLAGS  := -g2012 -Wall -D SIMULATION

.PHONY: sim sim_alu sim_cpu sim_suite sim_divider sim_sdram_model sim_sdram_ctrl sim_arbiter sim_icache sim_routers sim_integrated sim_vga sim_spi lint syn pgm clean help

# ------------------------------------------------------------------
#  Simulation (delegates to sim/Makefile)
# ------------------------------------------------------------------
sim:
	$(MAKE) -C sim all

sim_alu:
	$(MAKE) -C sim alu

sim_cpu:
	$(MAKE) -C sim cpu

sim_suite:
	$(MAKE) -C sim suite

sim_divider:
	$(MAKE) -C sim divider

sim_sdram_model:
	$(MAKE) -C sim sdram_model

sim_sdram_ctrl:
	$(MAKE) -C sim sdram_ctrl

sim_arbiter:
	$(MAKE) -C sim arbiter

sim_icache:
	$(MAKE) -C sim icache

sim_routers:
	$(MAKE) -C sim routers

sim_integrated:
	$(MAKE) -C sim integrated

sim_vga:
	$(MAKE) -C sim vga

sim_spi:
	$(MAKE) -C sim spi

# ------------------------------------------------------------------
#  Lint — run Verilator on all RTL (aggressive checks)
# ------------------------------------------------------------------
lint:
	verilator --lint-only --Wall \
	  $(addprefix -I, $(RTL)) \
	  rtl/core/rv32im_cpu.v \
	  rtl/core/rv32im_alu.v \
	  rtl/core/rv32im_regfile.v \
	  rtl/core/rv32im_decode.v \
	  rtl/core/rv32im_hazard.v

# ------------------------------------------------------------------
#  Quartus synthesis for EP4CE6E22C8
#  Requires Quartus Prime Lite 20.x or later in PATH.
#  Install path is usually: ~/intelFPGA_lite/20.1/quartus/bin
# ------------------------------------------------------------------
QUARTUS_BIN := quartus_sh
PROJ_DIR    := quartus
PROJ_NAME   := risc_doom

syn:
	@echo "--- Quartus synthesis ---"
	cd $(PROJ_DIR) && $(QUARTUS_BIN) --flow compile $(PROJ_NAME)

pgm:
	@echo "--- Programming FPGA via USB Blaster ---"
	cd $(PROJ_DIR) && quartus_pgm -m jtag -o "p;output_files/$(PROJ_NAME).sof"

# ------------------------------------------------------------------
#  Clean
# ------------------------------------------------------------------
clean:
	$(MAKE) -C sim clean
	rm -rf quartus/db quartus/incremental_db quartus/output_files
	rm -rf quartus/*.rpt quartus/*.summary quartus/*.smsg
	rm -rf quartus/*.jdi quartus/*.qws

help:
	@echo "  sim        — run all simulations"
	@echo "  sim_alu    — ALU unit test"
	@echo "  sim_cpu    — CPU integration test"
	@echo "  lint       — Verilator lint"
	@echo "  syn        — Quartus synthesis"
	@echo "  pgm        — program FPGA"
	@echo "  clean      — clean artefacts"
