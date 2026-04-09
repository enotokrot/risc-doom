# SDRAM Subsystem — Design Spec

**Date:** 2026-04-08
**Milestone:** SDRAM controller + I-cache + bootloader stub
**Target:** Cyclone IV EP4CE6E22C8, Hynix HY57V641620ET-7
**Status:** Design — pending user review

> See `docs/architecture.html` for the full system context, diagrams,
> instruction set, hazard model, and Doom performance considerations.
> This spec covers only what is built in this milestone.

---

## 1 · Goal

Make 8 MB of off-chip SDRAM usable from the existing RV32IM CPU as
ordinary load/store memory, fast enough to host Doom's code and heap.
Specifically:

- Bring up a single Hynix HY57V641620ET-7 SDR SDRAM chip from cold reset.
- Expose it as a flat memory region at `0x2000_0000–0x207F_FFFF`.
- Provide a 4 KB direct-mapped instruction cache so the CPU can fetch
  Doom code from SDRAM at near-BRAM speed.
- Arbitrate cleanly between the I-cache (read-only, burst-of-4) and the
  D-side router (single word, read or write).
- Plumb stall signals back into the existing pipeline so the CPU
  transparently waits when SDRAM is busy.
- Replace the existing 16 KB boot ROM / 64 KB data BRAM allocation
  (which doesn't fit on this chip) with a 4 KB UART loader stub plus
  8 KB of stack BRAM.

What is **not** built in this milestone:
VGA, audio, SNES input, doomgeneric port, multi-cycle divider,
host-side `push_program.py` script. Those are separate milestones.

---

## 2 · Components

| Module | Lines (est.) | Purpose |
|---|---|---|
| `rtl/memory/sdram_ctrl.v` | ~280 | FSM that drives the chip's pins per the JEDEC SDR protocol. Hides the 16-bit physical bus behind a 32-bit word port. |
| `rtl/memory/sdram_arbiter.v` | ~50 | 3-state arbiter (IDLE/BUSY_I/BUSY_D), D-side priority, no preemption. |
| `rtl/memory/icache.v` | ~220 | 4 KB direct-mapped I-cache with 16-byte lines, burst-of-4 refill, hit-under-stall not supported. |
| `rtl/memory/imem_router.v` | ~40 | Address-decoded mux on the IF path: routes BRAM addresses to boot ROM, SDRAM addresses through the I-cache. |
| `rtl/memory/dmem_router.v` | ~50 | Address-decoded mux on the MEM path: routes to BRAM / MMIO / SDRAM, handles per-target ready signals. |
| `rtl/memory/sdram_model.v` (sim only) | ~180 | Behavioural model of the HY57V641620 with timing assertions. |
| `rtl/memory/bram_4k.v` | ~30 | New 4 KB single-port BRAM module for the boot ROM (existing `bram_dp.v` is the 8 KB data BRAM, rebuilt to 8 KB). |
| `rtl/core/rv32im_hazard.v` (modify) | +20 diff | Add `imem_busy` and `dmem_busy` inputs to existing stall conditions. |
| `rtl/core/rv32im_cpu.v` (modify) | +10 diff | Add `imem_ready` and `dmem_ready` ports, wire to hazard unit. |
| `rtl/top.v` (modify) | full rewrite | Wire up the new memory hierarchy. |
| `sw/loader/loader.S` + `loader.c` | ~250 lines | Boot ROM stub: print banner over UART, receive program via simple framed protocol, write to SDRAM, jump. |
| `sw/loader/linker.ld` | ~30 | Link the loader to fit in 4 KB of boot ROM with .text + .rodata + tiny .bss. |

**Total new RTL:** ~850 lines
**Modified RTL:** ~30-line diff to CPU + hazard, full top.v rewrite
**New software:** ~280 lines for the loader stub
**New tests:** ~600 lines across 5 testbenches (see §9)

---

## 3 · Memory map (revised)

```
0x0000_0000 – 0x0000_0FFF   Boot ROM        4 KB BRAM       (UART loader stub)
0x0001_0000 – 0x0001_1FFF   Data BRAM       8 KB            (CPU stack, zero-page)
0x2000_0000 – 0x207F_FFFF   SDRAM           8 MB            (Doom .text/.data/.bss/heap/framebuffer)
0x4000_0000                 UART TX/STATUS  (existing)
0x4000_0010                 GPIO/LEDs       (existing)
0x4000_0020                 Timer mtime     (existing)
```

The 16-bit-aligned range `0x2000_0000–0x207F_FFFF` covers exactly 8 MB,
matching the chip capacity. Linker scripts for Doom will place
`.text` at `0x2000_0000`, `.rodata`/`.data`/`.bss` packed after, heap
growing up from end-of-bss, and the framebuffer at a fixed
`0x205F_0000` (64 KB before the end of SDRAM, leaving room for the
heap to grow).

---

## 4 · SDRAM controller — `sdram_ctrl.v`

### 4.1 Interface

```verilog
module sdram_ctrl (
    input  wire        clk, rst_n,         // 50 MHz, single domain

    // Request port (driven by arbiter)
    input  wire        req_valid,
    input  wire        req_we,             // 1 = write, 0 = read
    input  wire [22:0] req_addr,           // 23-bit byte addr → covers 8 MB
    input  wire [31:0] req_wdata,
    input  wire [3:0]  req_be,             // byte enables for writes
    input  wire        req_burst,          // 1 = 4-word burst (read only)
    output wire        req_ready,          // accepts this cycle

    // Response port
    output reg  [31:0] rsp_data,
    output reg         rsp_valid,          // single-cycle pulse per word
    output reg         rsp_last,           // last beat of a burst

    // SDRAM physical pins
    output reg         sdram_cke,
    output reg         sdram_cs_n,
    output reg         sdram_ras_n,
    output reg         sdram_cas_n,
    output reg         sdram_we_n,
    output reg  [1:0]  sdram_ba,
    output reg  [12:0] sdram_addr,         // chip has A[12:0]; we use [11:0] for row, [7:0] for col
    output reg  [1:0]  sdram_dqm,
    inout  wire [15:0] sdram_dq
);
```

### 4.2 Address mapping

The chip presents `BA[1:0]` (bank), `A[11:0]` (row during ACTIVE, col during READ/WRITE) on a 16-bit data bus. A CPU 32-bit word access maps to **two** consecutive 16-bit column accesses. The mode register is programmed with burst-length = 4 (see §4.6), which means a single READ command produces 8 consecutive 16-bit beats — exactly enough for 4 × 32-bit words (one I-cache line). For D-side single-word reads, the controller issues BURST-TERMINATE after the first 2 beats to abort the unused tail.

The 23-bit `req_addr` (a byte address into the 8 MB region) breaks down as:

```
req_addr[22:0]   (byte address)
   bits [22:21] → bank   (2 bits → 4 banks)
   bits [20: 9] → row    (12 bits → 4096 rows)
   bits [ 8: 2] → col[7:1] (7 bits → presented as col[7:1] || 0 on
                            the chip's A[7:0] pins; the chip auto-
                            advances to col+1 for the second beat)
   bits [ 1: 0] → byte within 32-bit word, ignored here
                  (byte enables and lane shifting are the CPU's job)
```

Note: bit `[8]` of `req_addr` becomes the LSB of the 7-bit field we present to the chip. The chip's A[0] is therefore always 0 when we issue a READ/WRITE — burst auto-advance produces A[0]=1 for the second beat.

### 4.3 Timing constants (50 MHz, -7 worst case from datasheet)

```verilog
localparam TRCD             = 2;       // 20 ns spec + 1 cyc safety
localparam TRP              = 2;       // 20 ns spec + 1 cyc safety
localparam TRAS             = 3;       // 42 ns / 20 ns → 3
localparam TRC              = 4;       // 63 ns / 20 ns → 4
localparam TRFC             = 4;       // refresh; same as TRC for this chip
localparam TMRD             = 2;       // 2 CLK per spec
localparam TDPL             = 2;       // write recovery
localparam CAS_LATENCY      = 2;
localparam REFRESH_INTERVAL = 780;     // 64 ms / 4096 rows / 20 ns
localparam INIT_WAIT_CYC    = 10000;   // 200 µs power-up
```

### 4.4 FSM states

| State | Cycles | Action |
|---|---|---|
| `INIT_WAIT` | 10000 | Power-up wait, CKE low, NOPs |
| `INIT_PRE` | 1+TRP | PRECHARGE-ALL, then wait |
| `INIT_RFA` | TRC | First AUTO-REFRESH |
| `INIT_RFB` | TRC | Second AUTO-REFRESH |
| `INIT_MRS` | 1+TMRD | LOAD-MODE-REGISTER, then wait |
| `IDLE` | — | Check refresh_pending. Else accept request. |
| `ACTIVE` | 1 | Issue ACTIVE with bank+row |
| `ACT_WAIT` | TRCD-1 | Hold for tRCD |
| `READ` | 1 | Issue READ with column |
| `READ_CL` | CAS_LATENCY-1 | CAS wait |
| `READ_DATA_LO` | 1 | Capture low 16 bits |
| `READ_DATA_HI` | 1 | Capture high 16 bits of word 1, assert rsp_valid |
| `READ_BURST_2/3/4` | 6 | (only on `req_burst`): capture words 2, 3, 4 (2 beats each), assert rsp_valid per word |
| `READ_TERM` | 1 | (only on `!req_burst`): issue BURST-TERMINATE to abort the unused 6 beats |
| `WRITE` | 1 | Issue WRITE, drive low 16 bits, drive DQM from byte enables |
| `WRITE_HI` | 1 | Drive high 16 bits |
| `WRITE_END` | TDPL | Write recovery |
| `PRECHARGE` | 1 | PRECHARGE all banks (A10=1) |
| `PRE_WAIT` | TRP-1 | Hold for tRP |
| `REFRESH` | TRC | AUTO-REFRESH, hold for tRC |

Total per random word read: ~10 cycles
Total per 4-word burst read: ~14 cycles (3.5 cyc/word amortised)
Total per random word write: ~10 cycles

### 4.5 Refresh policy

A free-running 10-bit counter increments every cycle. When it reaches
780, set `refresh_pending`. The counter resets when a refresh actually
fires. The IDLE state checks `refresh_pending` *before* accepting a
new request, so refreshes always preempt.

`refresh_pending` rising during a non-IDLE state is OK — the current
transaction runs to completion, then refresh fires before the next
request is accepted. Worst-case extra latency added to a single
request: 4 cycles (the REFRESH state).

### 4.6 Init sequence

Per the JEDEC SDR spec and the HY57V641620 datasheet:

1. Hold reset, drive `CKE = 0`, all command pins to NOP, for 200 µs minimum
2. `CKE → 1`
3. PRECHARGE-ALL (`A10 = 1`)
4. Wait tRP
5. AUTO-REFRESH × 2 (each separated by tRC)
6. LOAD-MODE-REGISTER with: CL = 2, burst length = 4, sequential, write burst = same as read
7. Wait tMRD
8. Enter IDLE — chip is ready

The mode register is wired as:
```
A[12:10] = reserved (000)
A[9]     = write burst length (0 = burst, 1 = single — we use 0)
A[8:7]   = operation mode (00 = standard)
A[6:4]   = CAS latency (010 = CL=2)
A[3]     = burst type (0 = sequential)
A[2:0]   = burst length (010 = 4)
```

**Burst length decision:** the mode register is programmed with
**burst length = 4** at init time and never changed. This is the
natural fit for the I-cache (which always refills 4 words = 1 line)
and produces the best amortised refill latency (~3.5 cyc/word vs
~7 cyc/word if we issued 4 separate single-word reads).

For D-side single-word reads, the controller issues a normal READ
and then a **BURST-TERMINATE** command after the first 32-bit word
(2 beats) to abort the unused tail. This costs one extra cycle per
D-side read but avoids the alternative — re-programming the mode
register between transactions, which would cost tMRD + bookkeeping
state and complicate refresh handling.

The 5% I-cache miss rate makes the burst-4 path the dominant SDRAM
consumer, so optimising for it is the right call. The cost across
the design is ~30 extra lines of FSM (a `READ_BURST_TERMINATE` state
plus the burst-counter logic in the read path).

---

## 5 · Arbiter — `sdram_arbiter.v`

```verilog
module sdram_arbiter (
    input wire clk, rst_n,

    // I-cache port (read-only, always burst)
    input  wire        i_req_valid,
    input  wire [22:0] i_req_addr,
    output wire        i_req_ready,
    output wire [31:0] i_rsp_data,
    output wire        i_rsp_valid,
    output wire        i_rsp_last,

    // D-side port (single word, read or write)
    input  wire        d_req_valid,
    input  wire        d_req_we,
    input  wire [22:0] d_req_addr,
    input  wire [31:0] d_req_wdata,
    input  wire [3:0]  d_req_be,
    output wire        d_req_ready,
    output wire [31:0] d_rsp_data,
    output wire        d_rsp_valid,

    // Downstream — to sdram_ctrl
    output wire        ctrl_req_valid,
    output wire        ctrl_req_we,
    output wire [22:0] ctrl_req_addr,
    output wire [31:0] ctrl_req_wdata,
    output wire [3:0]  ctrl_req_be,
    output wire        ctrl_req_burst,
    input  wire        ctrl_req_ready,
    input  wire [31:0] ctrl_rsp_data,
    input  wire        ctrl_rsp_valid,
    input  wire        ctrl_rsp_last
);
```

States: `IDLE`, `BUSY_I`, `BUSY_D`. From IDLE:
- If `d_req_valid` → grant D, go to BUSY_D.
- Else if `i_req_valid` → grant I, go to BUSY_I.

From BUSY_*: stay until `ctrl_rsp_last` (burst done) or `ctrl_rsp_valid`
(single word done), then return to IDLE. **No preemption.**

D-priority is enforced *only at the IDLE→grant transition*. Once a
burst has started, it runs to completion regardless of new D requests.
Worst-case D-side latency added by an in-progress I-burst: ~14 cycles
(one full burst). Acceptable.

---

## 6 · I-cache — `icache.v`

### 6.1 Geometry

| Parameter | Value |
|---|---|
| Total data | 4 KB |
| Line size | 16 B (4 words) |
| Associativity | direct-mapped |
| Lines | 256 |
| Tag width | 20 bits |
| Index width | 8 bits |
| Word-in-line | 2 bits |
| Byte-in-word | 2 bits (always 0 — we only fetch aligned words) |

### 6.2 Storage

- **Data RAM:** 256 × 128 bits, dual-port. Port A = CPU read (one word
  per cycle on hit), Port B = refill write (one word per refill beat).
  Inferred to 4 M9K blocks in `1K × 8` mode arranged as 4 byte-planes
  for the 32-bit width — *or* in `256 × 36` mode using 4 blocks at
  128 bits/line. Quartus will pick.
- **Tag RAM:** 256 × 20 bits, single-port. Inferred to 1 M9K block in
  `512 × 18` mode (we use 256 × 20 — wastes some space). Since tag is
  read-then-compare on hit and written on refill, single port suffices.
- **Valid bits:** 256 × 1 bit, distributed flops. Cleared in 1 cycle
  on reset (the FSM has a `RESET` state).

### 6.3 Interface

```verilog
module icache (
    input  wire        clk, rst_n,

    // CPU side (replaces direct imem connection)
    input  wire [31:0] cpu_addr,           // PC from IF stage
    output reg  [31:0] cpu_data,
    output reg         cpu_ready,

    // SDRAM side (to arbiter)
    output reg         sdram_req_valid,
    output reg  [22:0] sdram_req_addr,     // line-aligned, low 4 bits = 0
    input  wire        sdram_req_ready,
    input  wire [31:0] sdram_rsp_data,
    input  wire        sdram_rsp_valid,
    input  wire        sdram_rsp_last
);
```

### 6.4 Hit path (1 cycle, no stall)

On the cycle the CPU presents `cpu_addr`:
1. Index into tag/data/valid arrays with `cpu_addr[11:4]`.
2. End of cycle: hit = `valid[idx] & (tag[idx] == cpu_addr[31:12])`.
3. If hit: `cpu_data = data[idx][cpu_addr[3:2]]`, `cpu_ready = 1`.

The CPU's existing IF stage already has 1 cycle of latency (PC →
instruction in IF/ID). The cache hit fits in that same cycle.

### 6.5 Miss path (~14 cycles)

1. Hit = 0. `cpu_ready ← 0`. Cache FSM enters `MISS_REQ`.
2. Drive `sdram_req_valid = 1`, `sdram_req_addr = {cpu_addr[22:4], 4'b0}`.
3. Wait for `sdram_req_ready` (usually 1 cycle).
4. As each `sdram_rsp_valid` arrives, write the word into
   `data[idx][word_counter]`, increment.
5. After 4 beats (`sdram_rsp_last`): write `tag[idx] ← cpu_addr[31:12]`,
   set `valid[idx]`, return to `IDLE`.
6. Next cycle: same `cpu_addr` is still presented (CPU is stalled), the
   tag now matches, hit fires, `cpu_ready ← 1`, CPU resumes.

### 6.6 Reset

A 9-bit counter walks through the 256 valid bits at reset, clearing
them. Takes 256 cycles. The cache asserts `cpu_ready = 0` until done.
Boot ROM doesn't go through this cache (it goes through `imem_router`),
so the cache being in reset for 256 cycles doesn't block the loader
from starting.

---

## 7 · Routers — `imem_router.v` and `dmem_router.v`

### 7.1 `imem_router.v`

Trivially picks BRAM or I-cache based on address bit `[31:28]`:

```verilog
wire is_rom   = (cpu_addr[31:28] == 4'h0);     // 0x0xxx_xxxx → BRAM
wire is_sdram = (cpu_addr[31:28] == 4'h2);     // 0x2xxx_xxxx → I-cache

assign rom_addr      = cpu_addr[11:0];
assign icache_addr   = cpu_addr;

assign mux_data      = is_rom ? rom_data : icache_data;
assign mux_ready     = is_rom ? 1'b1     : icache_ready;
```

The CPU sees a single uniform `imem_data`/`imem_ready` interface;
the router hides which path produced the data.

### 7.2 `dmem_router.v`

Same idea but with three targets: BRAM, MMIO, SDRAM (D-port).

```verilog
wire is_bram   = (dmem_addr[31:16] == 16'h0001);
wire is_mmio   = (dmem_addr[31:24] == 8'h40);
wire is_sdram  = (dmem_addr[31:28] == 4'h2);

// BRAM and MMIO are always ready; only SDRAM can stall
assign mux_ready = is_sdram ? sdram_d_ready : 1'b1;
assign mux_rdata = is_bram  ? bram_rdata
                 : is_mmio  ? mmio_rdata
                 : is_sdram ? sdram_d_rdata
                            : 32'h0;
```

For writes, fan out the write strobes the same way: only the targeted
slave sees `we` asserted.

---

## 8 · Pipeline integration — `rv32im_cpu.v` and `rv32im_hazard.v`

### 8.1 New CPU ports

```verilog
input  wire imem_ready,    // I-side ready (from imem_router)
input  wire dmem_ready,    // D-side ready (from dmem_router)
```

### 8.2 Hazard unit changes

```verilog
// existing
wire load_use = (idex_mem_read &&
                 ((idex_rd == ifid_rs1) || (idex_rd == ifid_rs2)));

// new
wire imem_stall = !imem_ready;
wire dmem_stall = !dmem_ready &&
                  (idex_mem_read || idex_mem_write);

// stall and flush conditions
assign stall_pc       = load_use | imem_stall | dmem_stall;
assign stall_ifid     = load_use | imem_stall | dmem_stall;
assign stall_idex     =            imem_stall | dmem_stall;
assign stall_exmem    =                          dmem_stall;
assign stall_memwb    =                          dmem_stall;
assign flush_idex     = load_use & ~dmem_stall;
```

When `dmem_stall` fires, the entire pipeline freezes. When only
`imem_stall` fires (I-cache miss without a memory op in flight), the
later stages continue draining naturally — only PC and IF/ID hold.

### 8.3 What does NOT change

The existing forwarding logic, branch resolution, ALU, register file,
decode, and memory byte-lane handling are all untouched. The
SDRAM/cache subsystem is purely additive — it sits between the CPU
and memory, observing requests and providing data with optional
backpressure.

---

## 9 · Test plan

### 9.1 Behavioural model — `tb_sdram_model.v`

A timing-asserting Verilog model of HY57V641620 covering:

- Commands: NOP, ACTIVE, READ, WRITE, PRECHARGE, AUTO-REFRESH, LOAD-MODE, BURST-TERMINATE
- Per-bank state tracking: open row, last activate time, last refresh time
- Assertion: tRCD violated → `$fatal`
- Assertion: tRP violated → `$fatal`
- Assertion: tRAS min/max violated → `$fatal`
- Assertion: tRC violated → `$fatal`
- Assertion: refresh starvation (any row > 64 ms unrefreshed) → `$fatal`
- 8 MB internal storage as a sparse Verilog array (only addresses written are stored)

This is the most important piece of the test plan — if the model is
correct, every other test inherits its protection.

### 9.2 `tb_sdram_ctrl.v` — controller in isolation

- Wait for INIT sequence to complete (~10000 sim cycles)
- Single read at known address → verify response
- Single write → read-back
- Read different bank, different row → verify ACTIVE/PRECHARGE between
- Burst-of-4 read → verify all 4 beats arrive in order
- Issue 100 random transactions, compare against a reference dictionary
- Run long enough for ≥10 refreshes to fire
- All assertions in the SDRAM model must hold

### 9.3 `tb_icache.v` — cache in isolation

- Mock SDRAM port with combinational fake delay
- Cold miss → verify refill writes 4 words
- Warm hit on each of the 4 words in the line
- Conflict miss (two addresses with same index, different tag)
- Reset behavior: 256 valid bits clear in 256 cycles, no spurious hits
- Cache contents persist across many hits (no false invalidation)

### 9.4 `tb_arbiter.v` — D-priority logic

- I-only: I gets the bus, runs to completion
- D-only: D gets the bus
- Both same cycle: D wins
- D arrives during I-burst: D waits, runs after burst completes
- I arrives during D-load: I waits, runs after load

### 9.5 `tb_top_sdram.v` — full integration memtest

A small RV32IM program (hand-assembled in the testbench) that:
1. Waits for SDRAM init (polls a status MMIO register, or just delays)
2. Stores a known pattern across 1 MB of SDRAM, stride = 4 KB so each
   store hits a different cache line
3. Reads the pattern back, computes a checksum
4. Compares against expected
5. Calls ECALL with x10 = 0 (pass) or x10 = 1 (fail)

Runs ≥10 ms simulated time so multiple refresh cycles fire during
both the write and read passes. This is the test that catches
"refresh-during-program" bugs.

### 9.6 Existing tests must still pass

- `tb_alu.v`
- `tb_cpu.v` (smoke test)
- `tb_rv32im_suite.v` (48 tests)
- `tb_bytelane.v` (13 tests)

The CPU port changes (`imem_ready`, `dmem_ready`) need to be wired
in the existing testbenches as `1'b1` (always-ready), since they use
async memory models. Trivial fix.

---

## 10 · Bring-up plan (after sim passes)

Hardware bring-up is a separate milestone, but the design must
support it. Order:

1. **LED-blink test on FPGA.** Synthesize top.v with the SDRAM
   controller wired up but the CPU running a tiny BRAM-only program
   that toggles GPIO. Confirms the bitstream synthesizes, the PLL
   locks, and the SDRAM controller's INIT sequence completes (signal
   "init done" via an LED).
2. **SDRAM walk test.** Loader stub writes a counting pattern to
   1 MB of SDRAM, reads it back, prints PASS/FAIL over UART. Runs
   from BRAM, no I-cache involved.
3. **I-cache test.** Loader copies a small program into SDRAM and
   jumps to it. The program is just a tight loop that increments a
   counter; if the counter reaches the expected value over UART
   in expected time, the I-cache is working.
4. **Doom port.** Once 1–3 are clean, cross-compile doomgeneric and
   try to boot. Iterate.

---

## 11 · Risks

- **Combinational divider.** Already known. Doesn't affect the SDRAM
  milestone but blocks Doom — needs replacement before bring-up step 4.
- **PCB skew at SDRAM clock.** Mitigated by the +1 cycle safety on
  tRCD/tRP. If memtest fails after sim passes, suspect this first.
  Add Quartus IO timing constraints (`set_input_delay` /
  `set_output_delay`) on SDRAM pins.
- **Burst-terminate quirks.** The HY57V641620 supports it but some
  SDR chips have edge cases around it interacting with PRECHARGE.
  Verify in the model + on hardware. Fall back to "issue 4 single
  reads even for D-side single-word, ignore the unused 3" if buggy.
- **Cyclone IV M9K inference.** Quartus needs the right Verilog
  patterns to infer dual-port BRAM. Check synthesis report for
  "Memory inferred as logic" — that means we wrote it wrong and it
  fell back to LUT-based memory, which would blow the LE budget.
- **Refresh starvation under burst pressure.** If we ever held the
  bus for >15.6 µs continuously the chip could lose data. The
  longest single transaction is the I-cache refill (~14 cycles =
  280 ns). Can't starve. Sanity-checked.

---

## 12 · Out of scope (deferred to later milestones)

- D-cache (intentionally none)
- Open-page tracking
- Burst writes
- Multi-clock-domain SDRAM at 100 MHz
- VGA controller
- I²S audio
- SNES input
- Multi-cycle divider
- doomgeneric port
- `push_program.py` host tool
- Cache invalidation MMIO (no use case yet)
- ECC, scrubbing, soft-error handling

---

## 13 · Acceptance criteria

The milestone is done when:

1. All 5 new testbenches pass cleanly in iverilog
2. All 4 existing testbenches still pass with the modified CPU ports
3. `make lint` passes Verilator's `--lint-only --Wall` with no new
   warnings in the new modules
4. Quartus synthesis of `top.v` completes without errors and reports:
   - LE usage ≤ 5500 / 6272 (target ≤ 88%)
   - M9K usage ≤ 19 / 30 blocks
   - No "memory inferred as logic" warnings
   - Timing met at 50 MHz (Slow 1200mV 85C corner)
5. The full integration testbench `tb_top_sdram.v` runs a 1 MB
   memtest in simulation with no errors and all SDRAM model
   timing assertions hold
