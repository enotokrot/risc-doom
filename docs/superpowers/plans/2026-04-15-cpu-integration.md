# CPU Integration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Wire the SDRAM subsystem (controller, arbiter, I-cache, routers) into the CPU pipeline and `top.v`, so the CPU can fetch instructions from SDRAM through the cache and access data through the router. Run the first RV32IM program from SDRAM.

**Architecture:** Add `imem_ready` and `dmem_ready` to the CPU's hazard unit as new stall sources. Rewrite `top.v` to instantiate the full memory hierarchy: boot ROM → imem_router → icache → arbiter → sdram_ctrl → sdram_model. The CPU itself changes minimally — two new ports and two OR terms in the stall logic.

**Tech Stack:** Verilog-2001/2012, iverilog, vvp. macOS.

---

## Background

**What exists (from Plans 1-2):**
- `rtl/memory/sdram_ctrl.v` — SDRAM controller FSM (10/10 tests)
- `rtl/memory/sdram_arbiter.v` — 2-port arbiter (36/36 tests)
- `rtl/memory/sdram_model.v` — behavioural model with timing assertions
- `rtl/memory/icache.v` — 4 KB I-cache (20/20 + 47/47 VP tests)
- `rtl/memory/imem_router.v` — instruction address mux
- `rtl/memory/dmem_router.v` — data address mux
- `rtl/memory/bram_rom_4k.v` — 4 KB boot ROM
- `rtl/memory/bram_data_8k.v` — 8 KB data BRAM

**What changes in this plan:**
- `rtl/core/rv32im_cpu.v` — add 2 input ports (`imem_ready`, `dmem_ready`)
- `rtl/core/rv32im_hazard.v` — add 2 input ports, OR into stall conditions
- `rtl/top.v` — full rewrite: wire everything together
- New testbench: `sim/tb_top_sdram.v` — CPU runs a program from SDRAM

**What must NOT break:**
- All 48 CPU instruction tests (`tb_rv32im_suite.v`)
- The 13 byte-lane tests (`tb_bytelane.v`)
- The CPU smoke test (`tb_cpu.v`)
- These testbenches use async memory models and must wire `imem_ready = 1` and `dmem_ready = 1` (always ready) to keep working.

---

## File Structure

### Modified

| Path | Change |
|---|---|
| `rtl/core/rv32im_hazard.v` | Add `imem_ready`, `dmem_ready` inputs. OR into stall_pc, stall_if_id. Add stall_idex, stall_exmem for dmem_stall. |
| `rtl/core/rv32im_cpu.v` | Add `imem_ready`, `dmem_ready` input ports. Wire to hazard unit. Add stall control for ID/EX, EX/MEM, MEM/WB on dmem_stall. |
| `rtl/top.v` | Full rewrite: instantiate all memory modules, wire CPU through routers. |
| `sim/tb_rv32im_suite.v` | Wire `imem_ready = 1`, `dmem_ready = 1` on CPU instance. |
| `sim/tb_bytelane.v` | Same. |
| `sim/tb_cpu.v` | Same. |

### Created

| Path | Lines (est) | Purpose |
|---|---|---|
| `sim/tb_top_sdram.v` | ~300 | Full system test: CPU boots from BRAM, runs a program that writes/reads SDRAM, verifies via ECALL. |

---

## Task 1: Add imem_ready / dmem_ready to hazard unit

**Files:**
- Modify: `rtl/core/rv32im_hazard.v`

- [ ] **Step 1: Add two new input ports**

Add to the module port list:
```verilog
input  wire        imem_ready,    // I-side: from imem_router (0 = I-cache miss)
input  wire        dmem_ready,    // D-side: from dmem_router (0 = SDRAM busy)
```

- [ ] **Step 2: Add new stall conditions**

After the existing `load_use` wire, add:
```verilog
wire imem_stall = !imem_ready;
wire dmem_stall = !dmem_ready;
```

- [ ] **Step 3: Update stall/flush output assignments**

Change the existing output assignments from:
```verilog
assign stall_pc    =  load_use;
assign stall_if_id =  load_use;
assign flush_id_ex =  load_use || control_hazard;
assign flush_if_id =  control_hazard;
```

To:
```verilog
assign stall_pc    =  load_use || imem_stall || dmem_stall;
assign stall_if_id =  load_use || imem_stall || dmem_stall;
assign flush_id_ex = (load_use || control_hazard) && !dmem_stall;
assign flush_if_id =  control_hazard && !dmem_stall;
```

Also add new outputs for downstream pipeline stalls:
```verilog
output wire        stall_idex,
output wire        stall_exmem,
output wire        stall_memwb,
```

And assign them:
```verilog
assign stall_idex  = dmem_stall;
assign stall_exmem = dmem_stall;
assign stall_memwb = dmem_stall;
```

The key insight: when `dmem_stall` fires, the ENTIRE pipeline freezes (all registers hold). When only `imem_stall` fires, only PC and IF/ID freeze — later stages continue draining. Flush signals are suppressed during dmem_stall to prevent destroying valid instructions that are frozen in the pipe.

- [ ] **Step 4: Commit**

```bash
git add rtl/core/rv32im_hazard.v
git commit -m "feat(hazard): add imem_ready/dmem_ready stall inputs

When imem_ready=0 (I-cache miss): stall PC and IF/ID.
When dmem_ready=0 (SDRAM busy): freeze entire pipeline.
Flush signals suppressed during dmem_stall to preserve
frozen instructions.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

## Task 2: Add ports to CPU and wire hazard stalls

**Files:**
- Modify: `rtl/core/rv32im_cpu.v`

- [ ] **Step 1: Add two new input ports to the CPU module**

```verilog
input  wire        imem_ready,    // from imem_router
input  wire        dmem_ready,    // from dmem_router
```

- [ ] **Step 2: Wire the new ports to the hazard unit instantiation**

Add to the hazard unit instance:
```verilog
.imem_ready  (imem_ready),
.dmem_ready  (dmem_ready),
.stall_idex  (stall_idex),
.stall_exmem (stall_exmem),
.stall_memwb (stall_memwb),
```

Declare the new wires:
```verilog
wire stall_idex, stall_exmem, stall_memwb;
```

- [ ] **Step 3: Add stall conditions to the ID/EX, EX/MEM, and MEM/WB pipeline registers**

For each pipeline register's `always @(posedge clk)` block, wrap the update in a stall check. The pattern is:

For ID/EX register:
```verilog
if (flush_id_ex) begin
    // insert NOP bubble (existing code)
end else if (!stall_idex) begin
    // latch new values (existing code)
end
// else: hold current values (stall)
```

For EX/MEM register:
```verilog
if (!stall_exmem) begin
    // latch new values (existing code)
end
// else: hold
```

For MEM/WB register:
```verilog
if (!stall_memwb) begin
    // latch new values (existing code)
end
// else: hold
```

- [ ] **Step 4: Compile-check (existing tests must still compile)**

```bash
cd sim && iverilog -g2012 -Wall -DSIMULATION -I ../rtl/core -o tb_suite \
  ../rtl/core/rv32im_alu.v ../rtl/core/rv32im_regfile.v \
  ../rtl/core/rv32im_decode.v ../rtl/core/rv32im_hazard.v \
  ../rtl/core/rv32im_cpu.v tb_rv32im_suite.v
```

This will FAIL because the existing testbenches don't provide `imem_ready`/`dmem_ready`. That's expected — we fix them in Task 3.

- [ ] **Step 5: Commit**

```bash
git add rtl/core/rv32im_cpu.v
git commit -m "feat(cpu): add imem_ready/dmem_ready ports and pipeline stalls

New input ports connect to the hazard unit. When dmem_ready=0,
all pipeline registers (ID/EX, EX/MEM, MEM/WB) hold their values.
When imem_ready=0, only PC and IF/ID stall.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

## Task 3: Fix existing testbenches

**Files:**
- Modify: `sim/tb_rv32im_suite.v`
- Modify: `sim/tb_bytelane.v`
- Modify: `sim/tb_cpu.v`

These testbenches use async memory (plain Verilog arrays, always ready). They must wire the new CPU ports to constant `1`:

- [ ] **Step 1: In each testbench, add to the CPU instantiation:**

```verilog
.imem_ready (1'b1),
.dmem_ready (1'b1),
```

This tells the CPU "memory is always ready" — the stall logic never fires, and the tests behave exactly as before.

- [ ] **Step 2: Verify all existing tests pass**

```bash
make sim_suite && make sim_cpu && make -C sim bytelane
```

Expected: 48/48, smoke test PASS, 13/13. Zero regressions.

- [ ] **Step 3: Commit**

```bash
git add sim/tb_rv32im_suite.v sim/tb_bytelane.v sim/tb_cpu.v
git commit -m "fix(sim): wire imem_ready=1, dmem_ready=1 in existing testbenches

Existing tests use async memory models that are always ready.
The new CPU ports must be tied to 1 to prevent false stalls.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

## Task 4: Rewrite top.v

**Files:**
- Modify: `rtl/top.v`

This is the biggest task. The new top.v instantiates the full memory hierarchy.

- [ ] **Step 1: Rewrite top.v**

The new structure:

```
PLL → reset sync → CPU
                     ├── imem_addr → imem_router → boot ROM (BRAM 4KB)
                     │                           → icache → arbiter ─┐
                     │                                               │
                     └── dmem_addr → dmem_router → data BRAM (8KB)   │
                                                 → MMIO (UART/GPIO/Timer)
                                                 → arbiter ──────────┤
                                                                     │
                                               sdram_ctrl ◄──────────┘
                                                   │
                                               SDRAM pins
```

Key wiring details:
- CPU gets `imem_data` and `imem_ready` from `imem_router`
- CPU gets `dmem_rdata` and `dmem_ready` from `dmem_router`
- `imem_router` selects between boot ROM (addr `0x0xxx`) and icache (addr `0x2xxx`)
- `dmem_router` selects between data BRAM (`0x0001_xxxx`), MMIO (`0x40xx_xxxx`), and SDRAM D-port (`0x2xxx_xxxx`)
- `icache` connects to arbiter I-port
- `dmem_router` SDRAM path connects to arbiter D-port
- Arbiter connects to sdram_ctrl
- sdram_ctrl connects to physical SDRAM pins
- Boot ROM uses `bram_rom_4k` (new module from Plan 1)
- Data BRAM uses `bram_data_8k` (new module from Plan 1)
- MMIO decode for UART/GPIO/Timer stays the same but routes through dmem_router's mmio_select

The MMIO sub-decode (UART at `0x4000_0000`, GPIO at `0x4000_0010`, Timer at `0x4000_0020`) is handled inside top.v using `dmem_addr` to further split the MMIO space. The dmem_router just tells us "this is an MMIO access" via `mmio_select`.

- [ ] **Step 2: Compile-check (may fail on port mismatches)**

```bash
iverilog -g2012 -Wall -DSIMULATION -I rtl/core \
  rtl/core/rv32im_alu.v rtl/core/rv32im_regfile.v \
  rtl/core/rv32im_decode.v rtl/core/rv32im_hazard.v \
  rtl/core/rv32im_cpu.v \
  rtl/memory/bram_rom_4k.v rtl/memory/bram_data_8k.v \
  rtl/memory/imem_router.v rtl/memory/dmem_router.v \
  rtl/memory/icache.v rtl/memory/sdram_arbiter.v \
  rtl/memory/sdram_ctrl.v rtl/memory/sdram_model.v \
  rtl/peripherals/uart_tx.v \
  rtl/top.v -o /tmp/check_top
```

Fix any port mismatches until it compiles clean.

- [ ] **Step 3: Commit**

```bash
git add rtl/top.v
git commit -m "feat(top): rewrite to wire full memory hierarchy

Instantiates: boot ROM (4KB) → imem_router → icache → arbiter
→ sdram_ctrl. Data path: data BRAM (8KB) + MMIO + SDRAM D-port
via dmem_router → arbiter → sdram_ctrl. CPU gets imem_ready and
dmem_ready for pipeline stalls.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

## Task 5: Full system testbench — CPU runs from SDRAM

**Files:**
- Create: `sim/tb_top_sdram.v`

The milestone test: a CPU fetching instructions from SDRAM through the cache, executing them, writing results to SDRAM via D-side, and exiting via ECALL.

- [ ] **Step 1: Create the testbench**

The testbench instantiates `top` (or directly instantiates the CPU + full memory hierarchy). It pre-loads a hand-assembled RV32IM program into the SDRAM model that:

1. Boots from BRAM at `0x0000_0000` (a tiny stub: `JAL x0, 0x2000_0000` to jump to SDRAM)
2. In SDRAM at `0x2000_0000`: runs a small program:
   - ADDI x1, x0, 42
   - ADDI x2, x0, 58
   - ADD  x3, x1, x2       (x3 = 100)
   - SW   x3, 0(x0)        (store to BRAM at addr 0x0001_0000 — tests D-side BRAM path)
   - LW   x4, 0(x0)        (load back from BRAM — tests D-side read)
   - BEQ  x3, x4, +8       (verify x3 == x4, branch to pass)
   - ADDI x10, x0, 1       (FAIL: x10 = 1)
   - ADDI x10, x0, 0       (PASS: x10 = 0)
   - ADDI x17, x0, 93      (exit syscall)
   - ECALL

3. Check: halt fires, x10 = 0 (PASS), x3 = 100.

This tests:
- I-cache cold miss + refill from SDRAM (code fetch)
- I-cache hits on re-fetched words
- D-side BRAM write + read (through dmem_router)
- Branch instruction with forwarding
- ECALL through the full pipeline

- [ ] **Step 2: Add Makefile target**

```makefile
top_sdram: tb_top_sdram
	@echo "--- Running full system test (CPU + SDRAM) ---"
	vvp tb_top_sdram
```

- [ ] **Step 3: Run and verify**

```bash
make -C sim top_sdram
```

Expected: "PASS" printed, ECALL halts, x3=100, x10=0.

- [ ] **Step 4: Commit**

```bash
git add sim/tb_top_sdram.v sim/Makefile
git commit -m "test(top): first RV32IM program running from SDRAM

CPU boots from BRAM, jumps to SDRAM, executes through I-cache,
writes/reads BRAM via dmem_router, verifies with BEQ, exits
via ECALL. Tests the complete memory hierarchy end-to-end.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

## Task 6: Full regression

- [ ] **Step 1: Run everything**

```bash
make sim                           # ALU + CPU + suite + bytelane + sdram_model
make sim_sdram_ctrl                # controller (10 tests + stress + coverage)
make sim_arbiter                   # arbiter (36 tests)
make sim_icache                    # I-cache unit (20 tests)
make -C sim icache_vp              # I-cache VP (47 tests)
make sim_routers                   # router tests (32 tests)
make sim_integrated                # cache → SDRAM integration (12 tests)
make -C sim top_sdram              # full system test (new!)
```

ALL must pass. Zero regressions.

- [ ] **Step 2: Commit any fixes**

- [ ] **Step 3: Update CLAUDE.md**

```bash
git add CLAUDE.md
git commit -m "docs: update status after Plan 3 (CPU integration)

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

## Plan complete

After this plan:

- The CPU fetches instructions from SDRAM through the I-cache
- Data accesses route to BRAM, MMIO, or SDRAM through the dmem_router
- Pipeline stalls cleanly on I-cache miss and SDRAM access
- All 260+ existing tests still pass
- A new end-to-end test proves the full system works

**Next plan:** Plan 4 — the UART bootloader stub. After that, you can send Doom's binary over serial and run it.
