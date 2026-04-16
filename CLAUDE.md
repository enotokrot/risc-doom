# risc-doom — RV32IM CPU for FPGA (Cyclone IV EP4CE6E22C8)

## Project goal
Build a complete RV32IM 5-stage pipeline CPU from scratch, boot doomgeneric on FPGA.

## Architecture
- 5-stage pipeline: IF→ID→EX→MEM→WB
- Full data forwarding (EX/MEM→EX, MEM/WB→EX, write-before-read WB→ID)
- Load-use stall detection (1 bubble)
- Branch/jump flush (2 bubbles, assume-not-taken)
- RV32IM complete including M-extension (MUL/DIV/REM with spec edge cases)

## Memory map
- 0x0000_0000  Boot ROM   4KB BRAM (UART loader stub, Plan 4)
- 0x0001_0000  Data RAM   8KB BRAM (stack)
- 0x2000_0000  SDRAM      8MB (HY57V641620ET-7, controller complete)
- 0x4000_0000  UART TX
- 0x4000_0010  GPIO/LEDs
- 0x4000_0020  Timer
- 0x5000_0000  VGA framebuffer

## Status
- CPU core complete and verified — 48/48 tests + 13 byte-lane tests
- SDRAM subsystem complete: model + controller + arbiter (Plan 1)
- I-cache (4KB) + imem/dmem routers complete (Plan 2)
- CPU integration complete: pipeline stalls on cache miss / SDRAM access (Plan 3)
- UART bootloader complete: RX module + hand-assembled loader + test (Plan 4)
- Program loaded over UART → SDRAM → executed through I-cache — 5/5 loader test passes
- Next: VGA controller, SNES input, cross-compile doomgeneric
- Target software: doomgeneric (RV32IM cross-compiled)

## Toolchain
- Simulation: iverilog -g2012 -D SIMULATION
- Synthesis: Quartus Prime Lite (free)
- Board: Cyclone IV EP4CE6E22C8

## Key bugs already fixed
- Signed div type inference in ternary → explicit wire signed declarations
- ECALL fired at wrong stage → pipe ecall through all registers, fire from WB
- Write-before-read hazard in regfile → forwarding inside async read assigns
- M-extension funct3 encodings: DIV=4 DIVU=5 REM=6 REMU=7

## Key bugs already fixed (SDRAM milestone)
- Sub-word load byte-lane selection → shift dmem_rdata by addr[1:0]*8
- dmem_rdata declared as wire but driven from always @(*) → changed to reg in top.v

## Commands
make sim_suite       # run all 48 CPU tests
make sim_alu         # ALU unit tests
make sim_cpu         # CPU smoke test
make sim_sdram_model # SDRAM model test
make sim_sdram_ctrl  # SDRAM controller (10 tests + stress)
make sim_arbiter     # arbiter (36 tests)
make sim_icache      # I-cache unit (20 tests)
make sim_routers     # router tests (32 tests)
make sim_integrated  # cache → SDRAM integration (12 tests)
make -C sim top_sdram # full system: CPU runs from SDRAM (5 tests)
make sim_cpu         # CPU smoke test
make sim_sdram_model # SDRAM behavioural model test
make sim_sdram_ctrl  # SDRAM controller test (10 tests incl stress)
make sim_arbiter     # SDRAM arbiter test (36 tests)
