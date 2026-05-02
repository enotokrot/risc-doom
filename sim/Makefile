# =============================================================================
#  sim/Makefile — iverilog simulation targets
#
#  Requires: iverilog, vvp  (sudo apt install iverilog)
#  Optional: gtkwave         (sudo apt install gtkwave)
#            verilator        (sudo apt install verilator)
# =============================================================================

RTL     := ../rtl/core
MEM     := ../rtl/memory
PERIPH  := ../rtl/peripherals
IVFLAGS := -g2012 -Wall -D SIMULATION -I$(RTL)

# Core source files (order matters for dependency-free compile)
CORE_SRC := $(RTL)/rv32im_alu.v    \
            $(RTL)/rv32im_regfile.v \
            $(RTL)/rv32im_decode.v  \
            $(RTL)/rv32im_hazard.v  \
            $(RTL)/rv32im_divider.v \
            $(RTL)/rv32im_cpu.v

.PHONY: all alu cpu divider bytelane sdram_model sdram_ctrl arbiter icache routers integrated top_sdram loader vga lint wave_alu wave_cpu wave_bytelane clean help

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
all: alu cpu suite divider bytelane sdram_model

# ------------------------------------------------------------------
#  ALU unit test
# ------------------------------------------------------------------
alu: tb_alu
	@echo "--- Running ALU testbench ---"
	vvp tb_alu

tb_alu: tb_alu.v $(RTL)/rv32im_alu.v
	iverilog $(IVFLAGS) -o tb_alu $(RTL)/rv32im_alu.v tb_alu.v

# ------------------------------------------------------------------
#  Divider unit test
# ------------------------------------------------------------------
divider: tb_divider
	@echo "--- Running divider testbench ---"
	vvp tb_divider

tb_divider: tb_divider.v $(RTL)/rv32im_divider.v
	iverilog $(IVFLAGS) -o tb_divider $(RTL)/rv32im_divider.v tb_divider.v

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
#  Byte-lane load test (sub-word loads at all offsets)
# ------------------------------------------------------------------
bytelane: tb_bytelane
	@echo "--- Running byte-lane load test (13 tests) ---"
	vvp tb_bytelane

tb_bytelane: tb_bytelane.v $(CORE_SRC)
	iverilog $(IVFLAGS) -o tb_bytelane $(CORE_SRC) tb_bytelane.v

wave_bytelane: tb_bytelane
	vvp tb_bytelane && gtkwave tb_bytelane.vcd &

# ------------------------------------------------------------------
#  SDRAM behavioural model unit test
# ------------------------------------------------------------------
sdram_model: tb_sdram_model
	@echo "--- Running SDRAM model test ---"
	vvp tb_sdram_model

tb_sdram_model: tb_sdram_model.v $(MEM)/sdram_model.v
	iverilog $(IVFLAGS) -o tb_sdram_model $(MEM)/sdram_model.v tb_sdram_model.v

# ------------------------------------------------------------------
#  SDRAM controller test (requires model)
# ------------------------------------------------------------------
sdram_ctrl: tb_sdram_ctrl
	@echo "--- Running SDRAM controller test ---"
	vvp tb_sdram_ctrl

tb_sdram_ctrl: tb_sdram_ctrl.v $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v
	iverilog $(IVFLAGS) -o tb_sdram_ctrl $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v tb_sdram_ctrl.v

# ------------------------------------------------------------------
#  SDRAM waveform-inspection tests (short, clean VCDs)
# ------------------------------------------------------------------
wave_read: tb_wave_read
	vvp tb_wave_read && /opt/homebrew/bin/gtkwave tb_wave_read.vcd &

tb_wave_read: tb_wave_read.v $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v
	iverilog $(IVFLAGS) -o tb_wave_read $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v tb_wave_read.v

sdram_vp: tb_sdram_vp
	@echo "--- Running SDRAM verification plan tests ---"
	vvp tb_sdram_vp

tb_sdram_vp: tb_sdram_vp.v $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v
	iverilog $(IVFLAGS) -o tb_sdram_vp $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v tb_sdram_vp.v

wave_scenario: tb_wave_scenario
	vvp tb_wave_scenario && /opt/homebrew/bin/gtkwave tb_wave_scenario.vcd &

tb_wave_scenario: tb_wave_scenario.v $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v
	iverilog $(IVFLAGS) -o tb_wave_scenario $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v tb_wave_scenario.v

# ------------------------------------------------------------------
#  SDRAM arbiter test
# ------------------------------------------------------------------
arbiter: tb_arbiter
	@echo "--- Running SDRAM arbiter test ---"
	vvp tb_arbiter

tb_arbiter: tb_arbiter.v $(MEM)/sdram_arbiter.v
	iverilog $(IVFLAGS) -o tb_arbiter $(MEM)/sdram_arbiter.v tb_arbiter.v

# ------------------------------------------------------------------
#  I-cache unit test
# ------------------------------------------------------------------
icache: tb_icache
	@echo "--- Running I-cache test ---"
	vvp tb_icache

tb_icache: tb_icache.v $(MEM)/icache.v
	iverilog $(IVFLAGS) -o tb_icache $(MEM)/icache.v tb_icache.v

icache_vp: tb_icache_vp
	@echo "--- Running I-cache VP tests ---"
	vvp tb_icache_vp

tb_icache_vp: tb_icache_vp.v $(MEM)/icache.v
	iverilog $(IVFLAGS) -o tb_icache_vp $(MEM)/icache.v tb_icache_vp.v

# ------------------------------------------------------------------
#  Router unit tests (imem_router + dmem_router)
# ------------------------------------------------------------------
routers: tb_routers
	@echo "--- Running router tests ---"
	vvp tb_routers

tb_routers: tb_routers.v $(MEM)/imem_router.v $(MEM)/dmem_router.v
	iverilog $(IVFLAGS) -o tb_routers $(MEM)/imem_router.v $(MEM)/dmem_router.v tb_routers.v

# ------------------------------------------------------------------
#  Integrated test (icache + arbiter + controller + model)
# ------------------------------------------------------------------
integrated: tb_integrated
	@echo "--- Running integrated SDRAM+cache test ---"
	vvp tb_integrated

tb_integrated: tb_integrated.v $(MEM)/icache.v $(MEM)/sdram_arbiter.v $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v
	iverilog $(IVFLAGS) -o tb_integrated $(MEM)/icache.v $(MEM)/sdram_arbiter.v $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v tb_integrated.v

# ------------------------------------------------------------------
#  Full system test (CPU + SDRAM)
# ------------------------------------------------------------------
top_sdram: tb_top_sdram
	@echo "--- Running full system test (CPU + SDRAM) ---"
	vvp tb_top_sdram

tb_top_sdram: tb_top_sdram.v $(CORE_SRC) $(MEM)/bram_rom_4k.v $(MEM)/bram_data_8k.v $(MEM)/imem_router.v $(MEM)/dmem_router.v $(MEM)/icache.v $(MEM)/sdram_arbiter.v $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v $(PERIPH)/spi_master.v
	iverilog $(IVFLAGS) -o tb_top_sdram $(CORE_SRC) $(MEM)/bram_rom_4k.v $(MEM)/bram_data_8k.v $(MEM)/imem_router.v $(MEM)/dmem_router.v $(MEM)/icache.v $(MEM)/sdram_arbiter.v $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v $(PERIPH)/spi_master.v tb_top_sdram.v

# ------------------------------------------------------------------
#  Bootloader test (UART RX -> SDRAM -> execute)
# ------------------------------------------------------------------
# ------------------------------------------------------------------
#  Doom-like workload test
# ------------------------------------------------------------------
doom: tb_doom
	@echo "--- Running Doom-like workload test ---"
	vvp tb_doom

tb_doom: tb_doom.v $(CORE_SRC) $(MEM)/bram_data_8k.v $(MEM)/imem_router.v $(MEM)/dmem_router.v $(MEM)/icache.v $(MEM)/sdram_arbiter.v $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v
	iverilog $(IVFLAGS) -o tb_doom $(CORE_SRC) $(MEM)/bram_data_8k.v $(MEM)/imem_router.v $(MEM)/dmem_router.v $(MEM)/icache.v $(MEM)/sdram_arbiter.v $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v tb_doom.v

loader: tb_loader
	@echo "--- Running bootloader test ---"
	vvp tb_loader

tb_loader: tb_loader.v $(CORE_SRC) $(MEM)/bram_rom_4k.v $(MEM)/bram_data_8k.v $(MEM)/imem_router.v $(MEM)/dmem_router.v $(MEM)/icache.v $(MEM)/sdram_arbiter.v $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v ../rtl/peripherals/uart_tx.v ../rtl/peripherals/uart_rx.v
	iverilog $(IVFLAGS) -o tb_loader $(CORE_SRC) $(MEM)/bram_rom_4k.v $(MEM)/bram_data_8k.v $(MEM)/imem_router.v $(MEM)/dmem_router.v $(MEM)/icache.v $(MEM)/sdram_arbiter.v $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v ../rtl/peripherals/uart_tx.v ../rtl/peripherals/uart_rx.v tb_loader.v

# ------------------------------------------------------------------
#  VGA controller test
# ------------------------------------------------------------------
vga: tb_vga
	@echo "--- Running VGA controller test ---"
	vvp tb_vga

tb_vga: tb_vga.v $(PERIPH)/vga_ctrl.v
	iverilog $(IVFLAGS) -o tb_vga $(PERIPH)/vga_ctrl.v tb_vga.v

wave_vga: tb_vga
	vvp tb_vga && gtkwave tb_vga.vcd &

# ------------------------------------------------------------------
#  SPI master test
# ------------------------------------------------------------------
spi: tb_spi_master
	@echo "--- Running SPI master test ---"
	vvp tb_spi_master

tb_spi_master: tb_spi_master.v $(PERIPH)/spi_master.v
	iverilog $(IVFLAGS) -o tb_spi_master $(PERIPH)/spi_master.v tb_spi_master.v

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
	rm -f tb_alu tb_cpu tb_suite tb_divider tb_bytelane tb_sdram_model tb_sdram_ctrl tb_arbiter \
	     tb_icache tb_routers tb_integrated tb_top_sdram tb_loader \
	     tb_alu.vcd tb_cpu.vcd tb_suite.vcd tb_divider.vcd tb_bytelane.vcd \
	     tb_sdram_model.vcd tb_sdram_ctrl.vcd tb_arbiter.vcd \
	     tb_icache.vcd tb_routers.vcd tb_integrated.vcd tb_top_sdram.vcd tb_loader.vcd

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
