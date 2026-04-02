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
- 0x0000_0000  Boot ROM  16KB BRAM
- 0x0001_0000  Data RAM  64KB BRAM
- 0x2000_0000  SDRAM     8MB (next milestone)
- 0x4000_0000  UART TX
- 0x4000_0010  GPIO/LEDs
- 0x4000_0020  Timer
- 0x5000_0000  VGA framebuffer

## Status
- CPU core complete and verified — 48/48 tests pass
- BRAM, UART, top.v scaffolded
- SDRAM controller: next to build
- VGA controller: after SDRAM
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

## Commands
make sim_suite   # run all 48 tests
make sim_alu     # ALU unit tests
make sim_cpu     # CPU smoke test
