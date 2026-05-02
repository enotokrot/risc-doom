# SDRAM Memory Infrastructure Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Bring the Hynix HY57V641620ET-7 SDRAM chip up from cold reset and expose it as a working flat-memory port behind a clean ready/valid interface, validated end-to-end in simulation against a timing-accurate behavioural model.

**Architecture:** Build the SDRAM subsystem bottom-up: behavioural chip model first (so every later module can be tested against ground truth), then the controller FSM that drives the model, then the arbiter that fronts the controller. Replace the old BRAM modules with the new sized variants (4 KB boot ROM, 8 KB data BRAM) at the same time so the M9K budget matches the design spec. **No CPU changes in this plan** — that comes in Plan 3. Everything here is verified standalone in simulation.

**Tech Stack:** Verilog-2001/2012, Icarus Verilog (`iverilog -g2012`), `vvp` runtime, GTKWave for waveform inspection, Verilator for lint. macOS host, no FPGA bring-up in this plan.

---

## Background — read this before starting

You are implementing one piece of an RV32IM CPU project that will eventually boot Doom on a Cyclone IV FPGA. This plan **does not touch the CPU** — it builds the memory subsystem that the CPU will plug into later.

**Required reading before starting:**
- [docs/superpowers/specs/2026-04-08-sdram-controller-design.md](../specs/2026-04-08-sdram-controller-design.md) — the design spec this plan implements (sections 3, 4, 5 are critical)
- [docs/sdram-tutorial.html](../../sdram-tutorial.html) — open in a browser. Read sections 8–18 if you've never written an SDRAM controller before. You will be lost without this background.
- [docs/architecture.html](../../architecture.html) — sections 2 (M9K budget), 3 (system block diagram), 8 (SDRAM subsystem) for context

**Datasheet you'll need:**
- HY57V641620ET-7 datasheet (search "HY57V641620 datasheet pdf"). The AC characteristics table and command truth table are the references. All timing constants in this plan are pre-computed from the -7 worst-case values.

**Repository conventions:**
- All RTL lives under `rtl/`. Memory modules go in `rtl/memory/`. Existing modules: `rtl/memory/bram_dp.v` (will be replaced).
- All testbenches live under `sim/`. Naming convention: `tb_<module>.v`.
- The `sim/Makefile` has per-target rules. New testbenches need a corresponding rule.
- Top-level `Makefile` delegates to `sim/Makefile`. Add new convenience targets there if you want them visible at the top level.
- Commit messages use conventional commits: `feat:`, `fix:`, `test:`, `refactor:`, `docs:`, `chore:`. Always include the `Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>` trailer.
- Never use `git add -A` or `git add .` — always stage by file. Never use `git commit --amend` to fix a previous commit; create a new commit.

**Tools you'll use repeatedly:**
- `iverilog -g2012 -Wall -DSIMULATION -I rtl/core -o <out> <files>` — compile a Verilog testbench
- `vvp <out>` — run the compiled simulation
- `verilator --lint-only --Wall -I rtl/core -I rtl/memory <files>` — lint check
- `gtkwave sim/<tb>.vcd &` — view waveforms

**Key timing constants (from the spec, datasheet -7 worst case at 50 MHz):**
```
TRCD             = 2    // 20 ns + 1 cycle safety
TRP              = 2    // 20 ns + 1 cycle safety
TRAS             = 3    // 42 ns / 20 ns
TRC              = 4    // 63 ns / 20 ns
TRFC             = 4    // same as TRC
TMRD             = 2    // 2 CLK
TDPL             = 2    // 2 CLK write recovery
CAS_LATENCY      = 2
REFRESH_INTERVAL = 780  // 64 ms / 4096 rows / 20 ns
INIT_WAIT_CYC    = 10000  // 200 µs at 50 MHz
```

**M9K block budget reminder (we have 30 total, ~30 KB usable):**
- Each M9K block holds 1024 bytes of usable storage in any byte-organised configuration
- This plan uses: 4 blocks (boot ROM) + 8 blocks (data BRAM) = 12 blocks
- Plans 2–4 will add: I-cache (5 blocks)

---

## File Structure

This plan creates and modifies the following files. Read the responsibility column before you start — these boundaries are deliberate.

### Created in this plan

| Path | Lines (est) | Responsibility |
|---|---|---|
| `rtl/memory/sdram_model.v` | ~200 | Behavioural model of HY57V641620ET-7 with timing assertions. Sim only. Used as the "real chip" for every subsequent SDRAM test. |
| `rtl/memory/sdram_ctrl.v` | ~280 | The controller FSM that drives the chip's pins per JEDEC SDR protocol. Hides the 16-bit data bus behind a 32-bit word port. Hides bank/row/col addressing behind a flat 23-bit byte address. Hides CL/burst/refresh entirely. |
| `rtl/memory/sdram_arbiter.v` | ~80 | 3-state arbiter (IDLE/BUSY_I/BUSY_D) sitting between two upstream clients (I-cache, D-side router) and one downstream port (sdram_ctrl). D-side has priority on grant; once granted, runs to completion. |
| `rtl/memory/bram_rom_4k.v` | ~40 | New: 4 KB single-port boot ROM BRAM. Initialised from a hex file. Replaces the boot-ROM use of `bram_dp.v`. |
| `rtl/memory/bram_data_8k.v` | ~50 | New: 8 KB byte-enable dual-port data BRAM. Replaces the 64 KB version planned in CLAUDE.md (which doesn't fit). |
| `sim/tb_sdram_model.v` | ~120 | Smoke test of the behavioural model alone — issues commands directly, verifies the model accepts them and asserts on violations. |
| `sim/tb_sdram_ctrl.v` | ~280 | The main controller test. Connects `sdram_ctrl` to `sdram_model`. Tests init sequence, single read, single write, burst read, refresh-during-load, random transactions. |
| `sim/tb_arbiter.v` | ~150 | Arbiter test with mock ctrl + mock clients. Tests every grant priority case. |

### Modified in this plan

| Path | Change | Why |
|---|---|---|
| `sim/Makefile` | Add 3 new sim targets (`sdram_model`, `sdram_ctrl`, `arbiter`) and add them to the `all` rule | Make them runnable |
| `Makefile` (root) | Add new target wrappers (`sim_sdram_model`, `sim_sdram_ctrl`, `sim_arbiter`) | Top-level convenience |

### NOT touched in this plan

- `rtl/core/*` (CPU core untouched — Plan 3 modifies it)
- `rtl/peripherals/*` (UART untouched)
- `rtl/top.v` (untouched — Plan 3 rewrites it)
- `rtl/memory/bram_dp.v` (legacy module, leave it for now; Plan 3 may delete it)
- Any existing testbench (existing 48-test suite + tb_bytelane must still pass after this plan)

---

## Test Strategy

You'll be writing testbenches in Verilog. If you've only written software tests before, here's what's different:

- **No mocking framework.** You instantiate the DUT and drive its inputs directly. "Mocks" are tiny Verilog modules that mimic an interface.
- **Time, not assertions, drives execution.** A test runs for N simulated clock cycles. You check signals at specific times.
- **Failure = `$display("FAIL: …"); $finish;`.** No exceptions. The test prints what it expected and what it got, then exits.
- **Use `$display` liberally.** Every test should print PASS/FAIL with context. The runner reads stdout for results.

**Test pattern for every testbench in this plan:**

```verilog
`timescale 1ns/1ps

module tb_<name>;
    reg clk = 0;
    always #10 clk = ~clk;          // 50 MHz

    reg rst_n = 0;
    initial begin
        rst_n = 0;
        repeat(4) @(posedge clk);
        rst_n = 1;
    end

    // ... DUT instantiation ...

    integer fail_count = 0;
    integer pass_count = 0;

    task check(input [127:0] name, input [31:0] got, input [31:0] expected);
        if (got !== expected) begin
            $display("  FAIL %-20s got=%08h expected=%08h", name, got, expected);
            fail_count = fail_count + 1;
        end else begin
            $display("  OK   %-20s %08h", name, got);
            pass_count = pass_count + 1;
        end
    endtask

    initial begin
        $dumpfile("sim/tb_<name>.vcd");
        $dumpvars(0, tb_<name>);

        // ... wait for reset ...
        // ... test sequences ...

        $display("");
        $display("=== %0d/%0d tests passed ===", pass_count, pass_count + fail_count);
        if (fail_count == 0)
            $display("=== ALL TESTS PASSED ===");
        else
            $display("=== %0d TESTS FAILED ===", fail_count);
        $finish;
    end

    // Watchdog
    initial begin
        #1000000;  // 1 ms simulated time
        $display("TIMEOUT");
        $finish;
    end
endmodule
```

Use this skeleton for every testbench. The skeleton handles clock, reset, output formatting, and watchdog so each test only has to focus on the actual sequences.

---

## Phase A — Behavioural SDRAM model

### Task A1: Skeleton sdram_model with command decode + assertions

**Files:**
- Create: `rtl/memory/sdram_model.v`
- Test: `sim/tb_sdram_model.v`

This is the foundation. The model must respond to JEDEC SDR commands and assert on protocol violations. We'll test it directly in this task with a tiny testbench that just issues commands and watches the model react. We'll add memory storage in Task A2.

- [ ] **Step 1: Write `sim/tb_sdram_model.v` with a NOP sequence test**

Use the test skeleton above. The DUT is `sdram_model`. Wire up all the SDRAM pins as `reg`s driven from the testbench. The first test just drives NOP for 100 cycles after reset, then checks that no assertion fired.

```verilog
`timescale 1ns/1ps

module tb_sdram_model;
    reg clk = 0;
    always #10 clk = ~clk;

    reg cke   = 1'b0;
    reg cs_n  = 1'b1;
    reg ras_n = 1'b1;
    reg cas_n = 1'b1;
    reg we_n  = 1'b1;
    reg [1:0]  ba   = 2'd0;
    reg [12:0] addr = 13'd0;
    reg [1:0]  dqm  = 2'b11;
    wire [15:0] dq;
    reg  [15:0] dq_drive;
    reg         dq_oe;
    assign dq = dq_oe ? dq_drive : 16'hzzzz;

    sdram_model dut (
        .clk(clk), .cke(cke), .cs_n(cs_n),
        .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
        .ba(ba), .addr(addr), .dqm(dqm), .dq(dq)
    );

    integer fail_count = 0, pass_count = 0;

    task nop;
        begin
            cs_n  = 1'b0;
            ras_n = 1'b1; cas_n = 1'b1; we_n = 1'b1;
            @(posedge clk);
        end
    endtask

    initial begin
        $dumpfile("sim/tb_sdram_model.vcd");
        $dumpvars(0, tb_sdram_model);

        cke = 0;
        repeat(20) @(posedge clk);
        cke = 1;

        // Test 1: NOP for 100 cycles, no assertion
        repeat(100) nop;
        $display("OK   NOP-only sequence (100 cyc), no assertion");
        pass_count = pass_count + 1;

        $display("");
        $display("=== %0d/%0d tests passed ===", pass_count, pass_count + fail_count);
        $finish;
    end

    initial begin
        #1000000;
        $display("TIMEOUT");
        $finish;
    end
endmodule
```

- [ ] **Step 2: Run the test, expect compile failure (sdram_model doesn't exist yet)**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_sdram_model \
  rtl/memory/sdram_model.v sim/tb_sdram_model.v
```

Expected output:
```
sim/tb_sdram_model.v:18: error: Unknown module type: sdram_model
```

- [ ] **Step 3: Create the minimal `sdram_model.v` with command decode**

```verilog
// rtl/memory/sdram_model.v
//
// Behavioural model of Hynix HY57V641620ET-7 SDR SDRAM.
// Sim-only. Decodes commands and asserts on protocol violations.
// Memory storage is added in a later task.

`timescale 1ns/1ps

module sdram_model (
    input  wire        clk,
    input  wire        cke,
    input  wire        cs_n,
    input  wire        ras_n,
    input  wire        cas_n,
    input  wire        we_n,
    input  wire [1:0]  ba,
    input  wire [12:0] addr,
    input  wire [1:0]  dqm,
    inout  wire [15:0] dq
);

    // Command decoding (CS=0, then RAS/CAS/WE pattern)
    localparam CMD_NOP    = 4'b0111;
    localparam CMD_ACT    = 4'b0011;
    localparam CMD_READ   = 4'b0101;
    localparam CMD_WRITE  = 4'b0100;
    localparam CMD_PRE    = 4'b0010;
    localparam CMD_REF    = 4'b0001;
    localparam CMD_LMR    = 4'b0000;
    localparam CMD_BST    = 4'b0110;
    // CS=1 → command bus ignored
    localparam CMD_DESEL  = 4'b1xxx;

    wire [3:0] cmd = {cs_n, ras_n, cas_n, we_n};

    reg dq_out_en = 1'b0;
    reg [15:0] dq_out = 16'd0;
    assign dq = dq_out_en ? dq_out : 16'hzzzz;

    // Tracks whether we've seen the init sequence yet (just a flag for now)
    reg powered_up = 1'b0;

    always @(posedge clk) begin
        if (cke) begin
            powered_up <= 1'b1;
            casez (cmd)
                CMD_NOP:    /* nothing */ ;
                CMD_DESEL:  /* nothing */ ;
                CMD_ACT:    $display("[%0t] sdram_model: ACTIVE  bank=%0d row=%0d", $time, ba, addr[11:0]);
                CMD_READ:   $display("[%0t] sdram_model: READ    bank=%0d col=%0d a10=%0d", $time, ba, addr[7:0], addr[10]);
                CMD_WRITE:  $display("[%0t] sdram_model: WRITE   bank=%0d col=%0d a10=%0d", $time, ba, addr[7:0], addr[10]);
                CMD_PRE:    $display("[%0t] sdram_model: PRE     bank=%0d allbanks=%0d", $time, ba, addr[10]);
                CMD_REF:    $display("[%0t] sdram_model: REFRESH", $time);
                CMD_LMR:    $display("[%0t] sdram_model: LMR     mode=0x%03x", $time, addr);
                CMD_BST:    $display("[%0t] sdram_model: BURST-TERMINATE", $time);
                default:    $display("[%0t] sdram_model: UNKNOWN cmd=%b", $time, cmd);
            endcase
        end
    end

endmodule
```

- [ ] **Step 4: Re-run, expect PASS**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_sdram_model \
  rtl/memory/sdram_model.v sim/tb_sdram_model.v && vvp sim/tb_sdram_model
```

Expected output (last lines):
```
OK   NOP-only sequence (100 cyc), no assertion
=== 1/1 tests passed ===
```

- [ ] **Step 5: Commit**

```bash
git add rtl/memory/sdram_model.v sim/tb_sdram_model.v
git commit -m "$(cat <<'EOF'
feat(sdram_model): skeleton with command decode

Adds a behavioural Verilog model of HY57V641620 that decodes the
JEDEC SDR command set (NOP/ACT/READ/WRITE/PRE/REF/LMR/BST) and
prints diagnostic messages on every command. No memory storage or
timing assertions yet — those come in subsequent tasks.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task A2: Add per-bank state tracking to sdram_model

The model needs to know whether each bank is IDLE or has a row open, so it can later assert on illegal command sequences (e.g., READ to a closed bank).

**Files:**
- Modify: `rtl/memory/sdram_model.v` (add state, update on commands)
- Modify: `sim/tb_sdram_model.v` (add an ACT-then-PRECHARGE test)

- [ ] **Step 1: Add the failing test for ACTIVE → PRECHARGE state tracking**

In `tb_sdram_model.v`, add helper tasks for ACT and PRE, then a test that issues ACT to bank 0 and verifies the model's `bank_active[0]` flag goes high, then PRE and verifies it goes low.

```verilog
    // Add these tasks near `task nop;`
    task act(input [1:0] bank, input [11:0] row);
        begin
            cs_n=0; ras_n=0; cas_n=1; we_n=1;
            ba=bank; addr={1'b0, row};
            @(posedge clk);
            cs_n=1; ras_n=1; cas_n=1; we_n=1;
        end
    endtask

    task pre(input [1:0] bank, input allbanks);
        begin
            cs_n=0; ras_n=0; cas_n=1; we_n=0;
            ba=bank; addr={2'b0, allbanks, 10'b0};
            @(posedge clk);
            cs_n=1; ras_n=1; cas_n=1; we_n=1;
        end
    endtask
```

Then add this test after the NOP test in the `initial` block:

```verilog
        // Test 2: ACTIVE bank 0, then PRECHARGE
        act(2'd0, 12'd5);
        @(posedge clk);
        if (dut.bank_active[0] !== 1'b1) begin
            $display("  FAIL bank_active[0] after ACT got=%b expected=1", dut.bank_active[0]);
            fail_count = fail_count + 1;
        end else begin
            $display("  OK   bank_active[0] = 1 after ACT");
            pass_count = pass_count + 1;
        end

        pre(2'd0, 1'b0);
        @(posedge clk);
        if (dut.bank_active[0] !== 1'b0) begin
            $display("  FAIL bank_active[0] after PRE got=%b expected=0", dut.bank_active[0]);
            fail_count = fail_count + 1;
        end else begin
            $display("  OK   bank_active[0] = 0 after PRE");
            pass_count = pass_count + 1;
        end
```

- [ ] **Step 2: Run the test, expect compile failure (`bank_active` doesn't exist)**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_sdram_model \
  rtl/memory/sdram_model.v sim/tb_sdram_model.v
```

Expected:
```
sim/tb_sdram_model.v:N: error: Unable to find item bank_active in tb_sdram_model.dut
```

- [ ] **Step 3: Add per-bank state to `sdram_model.v`**

Add these declarations after the existing `reg powered_up` line:

```verilog
    // Per-bank state
    reg [3:0]  bank_active;       // 1 bit per bank, 1 = row currently open
    reg [11:0] bank_row [0:3];    // which row is open in each bank
```

In the `always @(posedge clk)` block, update the existing CMD_ACT and CMD_PRE cases:

```verilog
                CMD_ACT: begin
                    $display("[%0t] sdram_model: ACTIVE  bank=%0d row=%0d", $time, ba, addr[11:0]);
                    bank_active[ba] <= 1'b1;
                    bank_row[ba]    <= addr[11:0];
                end
                CMD_PRE: begin
                    $display("[%0t] sdram_model: PRE     bank=%0d allbanks=%0d", $time, ba, addr[10]);
                    if (addr[10]) begin
                        bank_active <= 4'b0000;   // PRECHARGE-ALL
                    end else begin
                        bank_active[ba] <= 1'b0;
                    end
                end
```

Add an `initial` block to clear `bank_active` on power-up:

```verilog
    initial begin
        bank_active = 4'b0000;
    end
```

- [ ] **Step 4: Re-run, expect PASS**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_sdram_model \
  rtl/memory/sdram_model.v sim/tb_sdram_model.v && vvp sim/tb_sdram_model
```

Expected (last 5 lines):
```
OK   bank_active[0] = 1 after ACT
OK   bank_active[0] = 0 after PRE
=== 3/3 tests passed ===
```

- [ ] **Step 5: Commit**

```bash
git add rtl/memory/sdram_model.v sim/tb_sdram_model.v
git commit -m "$(cat <<'EOF'
feat(sdram_model): per-bank ACTIVE/PRECHARGE state tracking

Tracks bank_active[3:0] and bank_row[3:0] so the model knows the
state of each bank. This is the foundation for the protocol
assertions in the next task.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task A3: Add timing assertions to sdram_model

This is the most important part of the model. It enforces tRCD, tRP, tRAS_min, tRC, tDPL via `$fatal` on violation. With these in place, every later test gets free protocol validation.

**Files:**
- Modify: `rtl/memory/sdram_model.v` (add timing assertion logic)
- Modify: `sim/tb_sdram_model.v` (add a timing-violation test that should fire `$fatal`)

- [ ] **Step 1: Add per-bank timestamp tracking to `sdram_model.v`**

After the existing `reg [11:0] bank_row [0:3];` line, add:

```verilog
    // Timestamps (in clock cycles since reset) of last events per bank
    integer last_active   [0:3];   // cycle of last ACTIVE
    integer last_precharge[0:3];   // cycle of last PRECHARGE
    integer last_write    [0:3];   // cycle of last WRITE
    integer last_refresh;          // cycle of last AUTO-REFRESH (any bank)
    integer cycle_counter;

    initial begin
        bank_active     = 4'b0000;
        last_active[0]  = -1000;  last_active[1]  = -1000;
        last_active[2]  = -1000;  last_active[3]  = -1000;
        last_precharge[0] = -1000; last_precharge[1] = -1000;
        last_precharge[2] = -1000; last_precharge[3] = -1000;
        last_write[0] = -1000; last_write[1] = -1000;
        last_write[2] = -1000; last_write[3] = -1000;
        last_refresh    = -1000;
        cycle_counter   = 0;
    end

    always @(posedge clk) cycle_counter <= cycle_counter + 1;
```

- [ ] **Step 2: Add the assertions to each command case**

Update the command cases in the `always @(posedge clk)` block. Here's the full updated block:

```verilog
    // Timing constants in CLOCK CYCLES at 50 MHz (20 ns/cyc)
    localparam TRCD_MIN = 1;   // 20 ns spec, FSM uses 2 with safety, model checks the spec
    localparam TRP_MIN  = 1;
    localparam TRAS_MIN = 3;   // 42 ns / 20 ns = 2.1 → 3
    localparam TRC_MIN  = 4;   // 63 ns / 20 ns = 3.15 → 4
    localparam TDPL_MIN = 2;

    always @(posedge clk) begin
        if (cke) begin
            powered_up <= 1'b1;
            casez (cmd)
                CMD_NOP:    /* nothing */ ;
                CMD_DESEL:  /* nothing */ ;
                CMD_ACT: begin
                    $display("[%0t] sdram_model: ACTIVE  bank=%0d row=%0d", $time, ba, addr[11:0]);
                    if (bank_active[ba]) begin
                        $display("[%0t] FATAL: ACTIVE on bank %0d which already has row %0d open",
                                 $time, ba, bank_row[ba]);
                        $finish;
                    end
                    if (cycle_counter - last_precharge[ba] < TRP_MIN) begin
                        $display("[%0t] FATAL: tRP violation on bank %0d (gap = %0d cyc, min %0d)",
                                 $time, ba, cycle_counter - last_precharge[ba], TRP_MIN);
                        $finish;
                    end
                    if (cycle_counter - last_active[ba] < TRC_MIN && last_active[ba] >= 0) begin
                        $display("[%0t] FATAL: tRC violation on bank %0d (gap = %0d cyc, min %0d)",
                                 $time, ba, cycle_counter - last_active[ba], TRC_MIN);
                        $finish;
                    end
                    bank_active[ba] <= 1'b1;
                    bank_row[ba]    <= addr[11:0];
                    last_active[ba] <= cycle_counter;
                end
                CMD_READ: begin
                    $display("[%0t] sdram_model: READ    bank=%0d col=%0d a10=%0d", $time, ba, addr[7:0], addr[10]);
                    if (!bank_active[ba]) begin
                        $display("[%0t] FATAL: READ on bank %0d which has no row open", $time, ba);
                        $finish;
                    end
                    if (cycle_counter - last_active[ba] < TRCD_MIN) begin
                        $display("[%0t] FATAL: tRCD violation on bank %0d (gap = %0d, min %0d)",
                                 $time, ba, cycle_counter - last_active[ba], TRCD_MIN);
                        $finish;
                    end
                end
                CMD_WRITE: begin
                    $display("[%0t] sdram_model: WRITE   bank=%0d col=%0d a10=%0d", $time, ba, addr[7:0], addr[10]);
                    if (!bank_active[ba]) begin
                        $display("[%0t] FATAL: WRITE on bank %0d which has no row open", $time, ba);
                        $finish;
                    end
                    if (cycle_counter - last_active[ba] < TRCD_MIN) begin
                        $display("[%0t] FATAL: tRCD violation on bank %0d", $time, ba);
                        $finish;
                    end
                    last_write[ba] <= cycle_counter;
                end
                CMD_PRE: begin
                    $display("[%0t] sdram_model: PRE     bank=%0d allbanks=%0d", $time, ba, addr[10]);
                    if (addr[10]) begin
                        // PRECHARGE-ALL: check tRAS / tDPL on every active bank
                        for (integer b = 0; b < 4; b = b + 1) begin
                            if (bank_active[b]) begin
                                if (cycle_counter - last_active[b] < TRAS_MIN) begin
                                    $display("[%0t] FATAL: tRAS violation on bank %0d (PRE-ALL, gap %0d, min %0d)",
                                             $time, b, cycle_counter - last_active[b], TRAS_MIN);
                                    $finish;
                                end
                                if (last_write[b] >= 0 &&
                                    cycle_counter - last_write[b] < TDPL_MIN) begin
                                    $display("[%0t] FATAL: tDPL violation on bank %0d", $time, b);
                                    $finish;
                                end
                            end
                            last_precharge[b] <= cycle_counter;
                        end
                        bank_active <= 4'b0000;
                    end else begin
                        if (bank_active[ba]) begin
                            if (cycle_counter - last_active[ba] < TRAS_MIN) begin
                                $display("[%0t] FATAL: tRAS violation on bank %0d (gap %0d, min %0d)",
                                         $time, ba, cycle_counter - last_active[ba], TRAS_MIN);
                                $finish;
                            end
                        end
                        bank_active[ba]   <= 1'b0;
                        last_precharge[ba] <= cycle_counter;
                    end
                end
                CMD_REF: begin
                    $display("[%0t] sdram_model: REFRESH", $time);
                    if (bank_active != 4'b0000) begin
                        $display("[%0t] FATAL: REFRESH while banks active = %b", $time, bank_active);
                        $finish;
                    end
                    last_refresh <= cycle_counter;
                end
                CMD_LMR: begin
                    $display("[%0t] sdram_model: LMR     mode=0x%03x", $time, addr);
                    if (bank_active != 4'b0000) begin
                        $display("[%0t] FATAL: LMR while banks active = %b", $time, bank_active);
                        $finish;
                    end
                end
                CMD_BST:    $display("[%0t] sdram_model: BURST-TERMINATE", $time);
                default:    $display("[%0t] sdram_model: UNKNOWN cmd=%b", $time, cmd);
            endcase
        end
    end
```

- [ ] **Step 3: Add a "should fail" test to verify assertions actually fire**

This test deliberately violates tRP and we expect the simulation to terminate with a FATAL message. Because `$finish` ends the simulation, we put this at the END of the test sequence, after the passing tests.

In `sim/tb_sdram_model.v`, add this to the bottom of the `initial` block, **after** the existing pass-counting tests but **before** the final `$display` of the test summary. Wrap it in a comment indicating intent:

```verilog
        // Test 3 (final): deliberate tRP violation — expect FATAL and $finish
        // We finish-early on success, so the lines after this will not execute.
        $display("");
        $display("--- Final test: deliberate tRP violation, expecting FATAL ---");
        act(2'd0, 12'd1);
        @(posedge clk); @(posedge clk); @(posedge clk);  // wait tRAS
        pre(2'd0, 1'b0);
        // Immediately try to ACT again with no tRP wait — should fire FATAL
        act(2'd0, 12'd2);
        // If we reach here, the assertion failed to fire.
        $display("FAIL: expected FATAL on tRP violation but execution continued");
        fail_count = fail_count + 1;
        $finish;
```

Move the final summary `$display` lines and `$finish` ABOVE the violation test (or omit them — the violation test always ends with `$finish` either way).

Actually, restructure: have all passing tests first, print the summary, THEN run the violation test as a separate concluding section. The summary should reflect the pre-violation tests.

```verilog
        $display("");
        $display("=== %0d/%0d tests passed (pre-violation) ===", pass_count, pass_count + fail_count);

        // Test: deliberate tRP violation — expect FATAL
        $display("");
        $display("--- Deliberate tRP violation test (expect FATAL below) ---");
        act(2'd0, 12'd1);
        repeat(3) @(posedge clk);
        pre(2'd0, 1'b0);
        act(2'd0, 12'd2);
        $display("FAIL: tRP assertion did not fire");
        $finish;
```

- [ ] **Step 4: Run the test, expect successful assertion firing**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_sdram_model \
  rtl/memory/sdram_model.v sim/tb_sdram_model.v && vvp sim/tb_sdram_model
```

Expected output (key lines):
```
=== 3/3 tests passed (pre-violation) ===

--- Deliberate tRP violation test (expect FATAL below) ---
[...] FATAL: tRP violation on bank 0 (gap = 0 cyc, min 1)
```

The simulation should terminate with the FATAL message, NOT print "FAIL: tRP assertion did not fire."

- [ ] **Step 5: Commit**

```bash
git add rtl/memory/sdram_model.v sim/tb_sdram_model.v
git commit -m "$(cat <<'EOF'
feat(sdram_model): timing assertions for tRCD/tRP/tRAS/tRC/tDPL

Adds protocol assertions that fire \$finish on violations of:
- tRCD (ACTIVE → READ/WRITE)
- tRP (PRECHARGE → next ACTIVE)
- tRAS min (ACTIVE → PRECHARGE)
- tRC (ACTIVE → next ACTIVE same bank)
- tDPL (WRITE → PRECHARGE)
Plus the cardinal rules: no READ/WRITE without ACTIVE, no REFRESH/LMR
with banks active. Verified with a deliberate-violation test in
tb_sdram_model that confirms the assertion fires.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task A4: Add memory storage to sdram_model

The model now decodes commands and tracks state. Time to actually store data so reads return what was written.

**Files:**
- Modify: `rtl/memory/sdram_model.v`
- Modify: `sim/tb_sdram_model.v`

- [ ] **Step 1: Plan the storage**

The chip is 4 banks × 4096 rows × 256 cols × 16 bits = 8 MB. A flat Verilog array would be:
```
reg [15:0] mem [0 : 4*4096*256 - 1];
```
That's 4 million 16-bit entries. iverilog handles it but it's slow on cold start. Use a sparse 2D array indexed by (bank, row*256 + col).

```verilog
reg [15:0] mem [0:3] [0 : 4096*256 - 1];   // [bank][row*256 + col]
```

This is per-bank and lazy: iverilog only allocates entries when they're written.

Add this after the cycle_counter declaration:

```verilog
    // 4 banks × 1M 16-bit words each
    reg [15:0] mem [0:3] [0 : 4096*256 - 1];
```

- [ ] **Step 2: Add WRITE storage logic**

The chip's mode register is set to burst length 4 (per the spec), so a single WRITE command is followed by 3 more data beats on consecutive cycles. For now we'll handle just the first beat — burst writes are extended in a later task if needed.

Actually, our spec uses burst length 4 for reads but writes are single-word at the controller level (the controller drives 2 beats per word for the 16-bit bus, then BURST-TERMINATEs). For the model, simpler is to handle the WRITE command beat-by-beat: the cycle of the WRITE command captures DQ as the first beat, the next cycle captures the second beat (still under the same column counter, auto-incrementing).

Add a state machine in the model that tracks "write in progress, capture N more beats":

```verilog
    // Write tracking — when a WRITE command lands, we expect (BL-1) more beats
    reg [2:0]  write_beats_left;  // counts down
    reg [1:0]  write_bank;
    reg [7:0]  write_col;
    reg [11:0] write_row;

    initial write_beats_left = 0;
```

In the WRITE case, set up the write tracker:

```verilog
                CMD_WRITE: begin
                    $display("[%0t] sdram_model: WRITE   bank=%0d col=%0d a10=%0d data=%04h",
                             $time, ba, addr[7:0], addr[10], dq);
                    if (!bank_active[ba]) begin
                        $display("[%0t] FATAL: WRITE on bank %0d which has no row open", $time, ba);
                        $finish;
                    end
                    if (cycle_counter - last_active[ba] < TRCD_MIN) begin
                        $display("[%0t] FATAL: tRCD violation on bank %0d", $time, ba);
                        $finish;
                    end
                    // First data beat is on the same cycle as WRITE
                    mem[ba][bank_row[ba]*256 + addr[7:0]] <= dq;
                    write_beats_left <= 3;  // 3 more beats coming (BL=4)
                    write_bank       <= ba;
                    write_col        <= addr[7:0] + 1;
                    write_row        <= bank_row[ba];
                    last_write[ba]   <= cycle_counter;
                end
```

Add a separate always block (or extend the same one) to capture continuing burst beats:

```verilog
    // Burst write continuation (separate from command decode)
    always @(posedge clk) begin
        if (cke && write_beats_left > 0) begin
            mem[write_bank][write_row*256 + write_col] <= dq;
            write_col        <= write_col + 1;
            write_beats_left <= write_beats_left - 1;
            $display("[%0t] sdram_model: write beat data=%04h col=%0d", $time, dq, write_col);
        end
    end
```

- [ ] **Step 3: Add READ output logic**

When a READ command lands, the model needs to drive DQ with the right value CL=2 cycles later, for BL=4 beats total. Use a small pipeline of pending read events.

```verilog
    // Read pipeline — captures READ cmds and schedules DQ outputs
    reg [15:0] read_pipe_data [0:7];   // up to 8 future cycles
    reg [7:0]  read_pipe_valid;
    integer i;

    initial begin
        read_pipe_valid = 8'b0;
        for (i = 0; i < 8; i = i + 1) read_pipe_data[i] = 16'h0000;
    end

    // Each cycle, shift the pipe and drive DQ from slot 0
    always @(posedge clk) begin
        if (cke) begin
            dq_out      <= read_pipe_data[0];
            dq_out_en   <= read_pipe_valid[0];
            for (i = 0; i < 7; i = i + 1) begin
                read_pipe_data[i]  <= read_pipe_data[i+1];
                read_pipe_valid[i] <= read_pipe_valid[i+1];
            end
            read_pipe_data[7]  <= 16'd0;
            read_pipe_valid[7] <= 1'b0;
        end
    end
```

Add `dq_out_en` and `dq_out` to the existing tristate logic at the top of the module (replace the existing `reg dq_out_en = 1'b0;` and `reg [15:0] dq_out = 16'd0;` if they're hardcoded, with these now being driven from the pipe).

Then in the READ case, populate the pipe at offsets [1] through [4] (CL=2 means data appears on cycle WRITE+2, so offset 1 in the shift register that shifts at cycle end):

```verilog
                CMD_READ: begin
                    $display("[%0t] sdram_model: READ    bank=%0d col=%0d a10=%0d",
                             $time, ba, addr[7:0], addr[10]);
                    if (!bank_active[ba]) begin
                        $display("[%0t] FATAL: READ on bank %0d which has no row open", $time, ba);
                        $finish;
                    end
                    if (cycle_counter - last_active[ba] < TRCD_MIN) begin
                        $display("[%0t] FATAL: tRCD violation on bank %0d", $time, ba);
                        $finish;
                    end
                    // CL=2: data appears 2 cycles after the READ cmd.
                    // Pipe shifts each cycle, so 2 cycles from now = slot[1].
                    // Burst length 4 → 4 beats at slots [1], [2], [3], [4].
                    read_pipe_data[1]  <= mem[ba][bank_row[ba]*256 + addr[7:0]];
                    read_pipe_data[2]  <= mem[ba][bank_row[ba]*256 + addr[7:0] + 1];
                    read_pipe_data[3]  <= mem[ba][bank_row[ba]*256 + addr[7:0] + 2];
                    read_pipe_data[4]  <= mem[ba][bank_row[ba]*256 + addr[7:0] + 3];
                    read_pipe_valid[1] <= 1'b1;
                    read_pipe_valid[2] <= 1'b1;
                    read_pipe_valid[3] <= 1'b1;
                    read_pipe_valid[4] <= 1'b1;
                end
```

In the BST (burst-terminate) case, clear the pipe:

```verilog
                CMD_BST: begin
                    $display("[%0t] sdram_model: BURST-TERMINATE", $time);
                    read_pipe_valid <= 8'b0;
                end
```

- [ ] **Step 4: Add a write-then-read test to `tb_sdram_model.v`**

Add helper tasks for write and read, then test write 0xCAFE to bank 0 col 5, then read it back. Insert before the violation test.

```verilog
    task write_word(input [1:0] bank, input [7:0] col, input [15:0] data);
        begin
            cs_n=0; ras_n=1; cas_n=0; we_n=0;
            ba=bank; addr={3'b0, 1'b0, 1'b0, col};   // a10=0, no auto-pre
            dq_drive = data;
            dq_oe = 1'b1;
            @(posedge clk);
            cs_n=1; ras_n=1; cas_n=1; we_n=1;
            dq_oe = 1'b0;
        end
    endtask

    task read_word_cmd(input [1:0] bank, input [7:0] col);
        begin
            cs_n=0; ras_n=1; cas_n=0; we_n=1;
            ba=bank; addr={3'b0, 1'b0, 1'b0, col};
            @(posedge clk);
            cs_n=1; ras_n=1; cas_n=1; we_n=1;
        end
    endtask
```

Then add the write+read test after the existing tests, before the violation test:

```verilog
        // Test: write 0xCAFE then read it back
        act(2'd0, 12'd10);
        @(posedge clk);              // tRCD
        write_word(2'd0, 8'd5, 16'hCAFE);
        // After 4 burst beats from the write, wait a few cycles
        repeat(5) @(posedge clk);
        pre(2'd0, 1'b0);
        repeat(2) @(posedge clk);    // tRP

        // Now read it back
        act(2'd0, 12'd10);
        @(posedge clk);              // tRCD
        read_word_cmd(2'd0, 8'd5);
        // CL=2: data on cycle 2 after read cmd
        @(posedge clk); @(posedge clk);
        if (dq !== 16'hCAFE) begin
            $display("  FAIL write/read got=%04h expected=CAFE", dq);
            fail_count = fail_count + 1;
        end else begin
            $display("  OK   write/read CAFE roundtrip");
            pass_count = pass_count + 1;
        end
        repeat(3) @(posedge clk);
        pre(2'd0, 1'b1);
        repeat(2) @(posedge clk);
```

- [ ] **Step 5: Run, expect pass on the new test then FATAL on the existing violation test**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_sdram_model \
  rtl/memory/sdram_model.v sim/tb_sdram_model.v && vvp sim/tb_sdram_model
```

Expected (relevant lines):
```
OK   write/read CAFE roundtrip
=== 4/4 tests passed (pre-violation) ===
...
FATAL: tRP violation ...
```

- [ ] **Step 6: Commit**

```bash
git add rtl/memory/sdram_model.v sim/tb_sdram_model.v
git commit -m "$(cat <<'EOF'
feat(sdram_model): memory storage and read/write data path

Adds 4 banks × 1M-word storage, write capture (with burst-write
beat-by-beat tracking), and a CL=2 read pipeline that drives DQ
two cycles after a READ command for 4 beats.

A write-then-read roundtrip test in tb_sdram_model verifies the
end-to-end data path on 0xCAFE.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task A5: Wire model test into the Makefile

**Files:**
- Modify: `sim/Makefile`
- Modify: `Makefile` (root)

- [ ] **Step 1: Add `sdram_model` target to `sim/Makefile`**

Find the section where existing test targets are defined (around the `bytelane:` rule). Add:

```makefile
# ------------------------------------------------------------------
#  SDRAM behavioural model unit test
# ------------------------------------------------------------------
sdram_model: tb_sdram_model
	@echo "--- Running SDRAM model test ---"
	vvp tb_sdram_model

tb_sdram_model: tb_sdram_model.v ../rtl/memory/sdram_model.v
	iverilog $(IVFLAGS) -o tb_sdram_model ../rtl/memory/sdram_model.v tb_sdram_model.v
```

Update the `.PHONY` line to include `sdram_model`:

```makefile
.PHONY: all alu cpu bytelane sdram_model lint wave_alu wave_cpu wave_bytelane clean help
```

Update the `all:` target to include it:

```makefile
all: alu cpu suite bytelane sdram_model
```

Update the `clean:` target to include the new artifacts:

```makefile
clean:
	rm -f tb_alu tb_cpu tb_suite tb_bytelane tb_sdram_model \
	      tb_alu.vcd tb_cpu.vcd tb_suite.vcd tb_bytelane.vcd tb_sdram_model.vcd
```

- [ ] **Step 2: Add `sim_sdram_model` to root `Makefile`**

Find the existing `sim_*` targets and add:

```makefile
sim_sdram_model:
	$(MAKE) -C sim sdram_model
```

Update `.PHONY`:

```makefile
.PHONY: sim sim_alu sim_cpu sim_suite sim_sdram_model lint syn pgm clean help
```

- [ ] **Step 3: Test from project root**

```bash
make sim_sdram_model
```

Expected: builds, runs, prints `=== 4/4 tests passed (pre-violation) ===`, then the FATAL message from the violation test, then exits.

- [ ] **Step 4: Test that existing tests still pass**

```bash
make sim_suite && make sim_cpu && make sim_alu && make -C sim bytelane
```

Expected: all four still pass.

- [ ] **Step 5: Commit**

```bash
git add sim/Makefile Makefile
git commit -m "$(cat <<'EOF'
build(sim): wire sdram_model test into sim/Makefile and root Makefile

Adds sim/sdram_model and root sim_sdram_model targets and includes
the new test in the default 'all' run.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Phase B — SDRAM controller FSM

The model is now reliable enough to serve as the "real chip" for testing the controller. Now we build the controller.

### Task B1: Controller skeleton with INIT FSM

**Files:**
- Create: `rtl/memory/sdram_ctrl.v`
- Create: `sim/tb_sdram_ctrl.v`

- [ ] **Step 1: Write the failing test for the init sequence**

Create `sim/tb_sdram_ctrl.v` using the test skeleton. The DUT is `sdram_ctrl`, connected to `sdram_model` via the SDRAM pins. The first test waits for the controller to finish init (signaled by an `init_done` output) and verifies it happens within ~12000 cycles (200 µs + some margin).

```verilog
`timescale 1ns/1ps

module tb_sdram_ctrl;
    reg clk = 0;
    always #10 clk = ~clk;

    reg rst_n = 0;
    initial begin
        rst_n = 0;
        repeat(4) @(posedge clk);
        rst_n = 1;
    end

    // Controller request port
    reg         req_valid  = 1'b0;
    reg         req_we     = 1'b0;
    reg  [22:0] req_addr   = 23'd0;
    reg  [31:0] req_wdata  = 32'd0;
    reg  [3:0]  req_be     = 4'b1111;
    reg         req_burst  = 1'b0;
    wire        req_ready;
    wire [31:0] rsp_data;
    wire        rsp_valid;
    wire        rsp_last;
    wire        init_done;

    // SDRAM pins (between ctrl and model)
    wire        sdram_cke;
    wire        sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n;
    wire [1:0]  sdram_ba;
    wire [12:0] sdram_addr;
    wire [1:0]  sdram_dqm;
    wire [15:0] sdram_dq;

    sdram_ctrl dut (
        .clk(clk), .rst_n(rst_n),
        .req_valid(req_valid), .req_we(req_we), .req_addr(req_addr),
        .req_wdata(req_wdata), .req_be(req_be), .req_burst(req_burst),
        .req_ready(req_ready),
        .rsp_data(rsp_data), .rsp_valid(rsp_valid), .rsp_last(rsp_last),
        .init_done(init_done),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n),
        .sdram_ba(sdram_ba), .sdram_addr(sdram_addr),
        .sdram_dqm(sdram_dqm), .sdram_dq(sdram_dq)
    );

    sdram_model model (
        .clk(clk), .cke(sdram_cke),
        .cs_n(sdram_cs_n), .ras_n(sdram_ras_n),
        .cas_n(sdram_cas_n), .we_n(sdram_we_n),
        .ba(sdram_ba), .addr(sdram_addr),
        .dqm(sdram_dqm), .dq(sdram_dq)
    );

    integer fail_count = 0, pass_count = 0;

    initial begin
        $dumpfile("sim/tb_sdram_ctrl.vcd");
        $dumpvars(0, tb_sdram_ctrl);

        // Wait for init done
        wait (init_done);
        $display("OK   init_done asserted at cycle %0d", $time/20);
        pass_count = pass_count + 1;

        $display("");
        $display("=== %0d/%0d tests passed ===", pass_count, pass_count + fail_count);
        $finish;
    end

    // Watchdog
    initial begin
        #500000;  // 500 µs simulated
        $display("FAIL: timeout waiting for init_done");
        $finish;
    end
endmodule
```

- [ ] **Step 2: Run, expect compile error**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_sdram_ctrl \
  rtl/memory/sdram_ctrl.v rtl/memory/sdram_model.v sim/tb_sdram_ctrl.v
```

Expected:
```
sim/tb_sdram_ctrl.v:N: error: Unknown module type: sdram_ctrl
```

- [ ] **Step 3: Create `rtl/memory/sdram_ctrl.v` skeleton with INIT FSM**

```verilog
// rtl/memory/sdram_ctrl.v
//
// SDRAM controller for HY57V641620ET-7 at 50 MHz.
// Hides JEDEC SDR protocol behind a 32-bit ready/valid memory port.
// Burst-len = 4 in mode register; D-side single-word reads use BURST-TERMINATE.

`timescale 1ns/1ps

module sdram_ctrl (
    input  wire        clk,
    input  wire        rst_n,

    // Request port
    input  wire        req_valid,
    input  wire        req_we,
    input  wire [22:0] req_addr,
    input  wire [31:0] req_wdata,
    input  wire [3:0]  req_be,
    input  wire        req_burst,
    output reg         req_ready,

    // Response port
    output reg  [31:0] rsp_data,
    output reg         rsp_valid,
    output reg         rsp_last,

    // Status
    output reg         init_done,

    // SDRAM pins
    output reg         sdram_cke,
    output reg         sdram_cs_n,
    output reg         sdram_ras_n,
    output reg         sdram_cas_n,
    output reg         sdram_we_n,
    output reg  [1:0]  sdram_ba,
    output reg  [12:0] sdram_addr,
    output reg  [1:0]  sdram_dqm,
    inout  wire [15:0] sdram_dq
);

    // Timing constants (50 MHz, -7 worst case + safety)
    localparam INIT_WAIT_CYC = 10000;
    localparam TRP  = 2;
    localparam TRC  = 4;
    localparam TMRD = 2;

    // Mode register value: CL=2, BL=4, sequential, write burst = read burst
    // A[12:10] = 000, A9 = 0, A[8:7] = 00, A[6:4] = 010, A3 = 0, A[2:0] = 010
    localparam [12:0] MODE_REG = 13'b0_0_00_010_0_010;

    // Command encodings (same as the model)
    localparam [3:0] CMD_NOP   = 4'b0111;
    localparam [3:0] CMD_ACT   = 4'b0011;
    localparam [3:0] CMD_READ  = 4'b0101;
    localparam [3:0] CMD_WRITE = 4'b0100;
    localparam [3:0] CMD_PRE   = 4'b0010;
    localparam [3:0] CMD_REF   = 4'b0001;
    localparam [3:0] CMD_LMR   = 4'b0000;

    // FSM states (more added in later tasks)
    localparam S_INIT_WAIT  = 5'd0;
    localparam S_INIT_PRE   = 5'd1;
    localparam S_INIT_PRE_W = 5'd2;
    localparam S_INIT_RFA   = 5'd3;
    localparam S_INIT_RFA_W = 5'd4;
    localparam S_INIT_RFB   = 5'd5;
    localparam S_INIT_RFB_W = 5'd6;
    localparam S_INIT_LMR   = 5'd7;
    localparam S_INIT_LMR_W = 5'd8;
    localparam S_IDLE       = 5'd9;

    reg [4:0]  state, next_state;
    reg [13:0] timer;   // big enough for INIT_WAIT_CYC

    // Default outputs (driven from state in always block below)
    always @(*) begin
        // Defaults
        next_state   = state;
        sdram_cke    = 1'b1;
        {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = CMD_NOP;
        sdram_ba     = 2'b00;
        sdram_addr   = 13'd0;
        sdram_dqm    = 2'b11;

        case (state)
            S_INIT_WAIT: begin
                sdram_cke = 1'b0;
                if (timer >= INIT_WAIT_CYC) next_state = S_INIT_PRE;
            end
            S_INIT_PRE: begin
                {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = CMD_PRE;
                sdram_addr[10] = 1'b1;   // PRECHARGE-ALL
                next_state = S_INIT_PRE_W;
            end
            S_INIT_PRE_W: begin
                if (timer >= TRP) next_state = S_INIT_RFA;
            end
            S_INIT_RFA: begin
                {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = CMD_REF;
                next_state = S_INIT_RFA_W;
            end
            S_INIT_RFA_W: begin
                if (timer >= TRC) next_state = S_INIT_RFB;
            end
            S_INIT_RFB: begin
                {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = CMD_REF;
                next_state = S_INIT_RFB_W;
            end
            S_INIT_RFB_W: begin
                if (timer >= TRC) next_state = S_INIT_LMR;
            end
            S_INIT_LMR: begin
                {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = CMD_LMR;
                sdram_addr = MODE_REG;
                sdram_ba   = 2'b00;
                next_state = S_INIT_LMR_W;
            end
            S_INIT_LMR_W: begin
                if (timer >= TMRD) next_state = S_IDLE;
            end
            S_IDLE: begin
                // No requests handled yet — that's the next task
            end
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= S_INIT_WAIT;
            timer     <= 14'd0;
            init_done <= 1'b0;
            req_ready <= 1'b0;
            rsp_valid <= 1'b0;
            rsp_last  <= 1'b0;
            rsp_data  <= 32'd0;
        end else begin
            if (state != next_state) timer <= 14'd0;
            else                     timer <= timer + 14'd1;
            state <= next_state;
            if (next_state == S_IDLE) init_done <= 1'b1;
        end
    end

endmodule
```

- [ ] **Step 4: Re-run, expect PASS**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_sdram_ctrl \
  rtl/memory/sdram_ctrl.v rtl/memory/sdram_model.v sim/tb_sdram_ctrl.v && \
vvp sim/tb_sdram_ctrl
```

Expected:
```
[... lots of model debug output as the init sequence runs ...]
OK   init_done asserted at cycle ~10020
=== 1/1 tests passed ===
```

The simulation should NOT print any FATAL messages from the model — that would indicate the controller violated the protocol during init.

- [ ] **Step 5: Commit**

```bash
git add rtl/memory/sdram_ctrl.v sim/tb_sdram_ctrl.v
git commit -m "$(cat <<'EOF'
feat(sdram_ctrl): controller skeleton with init FSM

Implements the JEDEC SDR power-up sequence: 200 µs wait, PRECHARGE-ALL,
2× AUTO-REFRESH, LOAD-MODE-REGISTER (CL=2, BL=4), then enters IDLE.
Verified against the timing-asserting sdram_model — no protocol
violations during init.

Read/write transactions are not implemented yet.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task B2: Single-word read transaction

Now the controller can serve a read. We add the IDLE→ACTIVE→READ→DATA→PRECHARGE path for D-side single-word reads (req_burst=0).

**Files:**
- Modify: `rtl/memory/sdram_ctrl.v`
- Modify: `sim/tb_sdram_ctrl.v`

- [ ] **Step 1: Pre-load the model with known data via $writememh-style hack**

We need a way to put data into the model so a read can find it. Since the model uses a regular `mem` array, we can reach into it from the testbench using hierarchical access:

In `tb_sdram_ctrl.v`, before the `wait(init_done)` line, add:

```verilog
        // Pre-load the model with a known value
        // bank=0, row=10, col=5, value 0xDEADBEEF (low half 0xBEEF, high half 0xDEAD)
        model.mem[0][10*256 + 5] = 16'hBEEF;
        model.mem[0][10*256 + 6] = 16'hDEAD;
```

- [ ] **Step 2: Write the failing read test**

After `wait(init_done)`, add:

```verilog
        // Test: read 32 bits from byte address (bank=0, row=10, col=5)
        // 23-bit byte addr layout: bank[22:21]=0, row[20:9]=10, col[8:1]=5, byte[0]=0
        // So byte addr = (10 << 9) | (5 << 1) = 5130 = 0x140A
        @(posedge clk);
        req_addr  = 23'h140A;
        req_we    = 1'b0;
        req_burst = 1'b0;
        req_valid = 1'b1;
        // Wait until controller accepts
        @(posedge clk);
        while (!req_ready) @(posedge clk);
        req_valid = 1'b0;

        // Wait for response
        while (!rsp_valid) @(posedge clk);
        if (rsp_data !== 32'hDEADBEEF) begin
            $display("  FAIL single read got=%08h expected=DEADBEEF", rsp_data);
            fail_count = fail_count + 1;
        end else begin
            $display("  OK   single read DEADBEEF");
            pass_count = pass_count + 1;
        end
```

- [ ] **Step 3: Run, expect FAIL (the controller has no read path yet — the test will time out)**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_sdram_ctrl \
  rtl/memory/sdram_ctrl.v rtl/memory/sdram_model.v sim/tb_sdram_ctrl.v && \
vvp sim/tb_sdram_ctrl
```

Expected: timeout after ~25000 cycles, "FAIL: timeout waiting for init_done" or test hangs at rsp_valid.

Lengthen the watchdog if needed (set `#500000` to `#1000000`).

- [ ] **Step 4: Add read path states to the controller**

Add new state constants and update the state machine:

```verilog
    // Add to the state localparams:
    localparam S_ACTIVE   = 5'd10;
    localparam S_ACT_WAIT = 5'd11;
    localparam S_READ     = 5'd12;
    localparam S_READ_CL  = 5'd13;
    localparam S_READ_D0  = 5'd14;
    localparam S_READ_D1  = 5'd15;
    localparam S_READ_TERM= 5'd16;
    localparam S_PRE      = 5'd17;
    localparam S_PRE_WAIT = 5'd18;

    localparam TRCD = 2;

    // Save the request when accepted
    reg        latched_we;
    reg [22:0] latched_addr;
    reg        latched_burst;
    reg [3:0]  latched_be;
    reg [31:0] latched_wdata;

    wire [1:0]  req_bank = latched_addr[22:21];
    wire [11:0] req_row  = latched_addr[20:9];
    wire [7:0]  req_col  = latched_addr[8:1];

    // For capturing read data
    reg [15:0] dq_lo, dq_hi;
```

Update `S_IDLE` and add the new cases in the combinational always block:

```verilog
            S_IDLE: begin
                req_ready = 1'b1;
                if (req_valid) next_state = S_ACTIVE;
            end
            S_ACTIVE: begin
                {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = CMD_ACT;
                sdram_ba       = req_bank;
                sdram_addr     = {1'b0, req_row};
                next_state     = S_ACT_WAIT;
            end
            S_ACT_WAIT: begin
                if (timer >= TRCD - 1) next_state = (latched_we ? S_WRITE : S_READ);
            end
            S_READ: begin
                {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = CMD_READ;
                sdram_ba   = req_bank;
                sdram_addr = {3'b0, 1'b0, 1'b0, req_col};   // a10=0, no auto-pre
                sdram_dqm  = 2'b00;
                next_state = S_READ_CL;
            end
            S_READ_CL: begin
                sdram_dqm = 2'b00;
                if (timer >= 0) next_state = S_READ_D0;   // CL=2, 1 cyc here
            end
            S_READ_D0: begin
                sdram_dqm = 2'b00;
                next_state = S_READ_D1;
            end
            S_READ_D1: begin
                sdram_dqm = 2'b00;
                // For single-word D-side read, terminate the burst here
                next_state = latched_burst ? S_READ_D1 : S_READ_TERM;
                // (cache burst path is added in a later task)
            end
            S_READ_TERM: begin
                {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = 4'b0110;  // BURST-TERMINATE
                next_state = S_PRE;
            end
            S_WRITE: begin
                // placeholder, implemented in next task
                next_state = S_PRE;
            end
            S_PRE: begin
                {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = CMD_PRE;
                sdram_addr[10] = 1'b1;
                next_state = S_PRE_WAIT;
            end
            S_PRE_WAIT: begin
                if (timer >= TRP - 1) next_state = S_IDLE;
            end
```

Add the missing state localparam:

```verilog
    localparam S_WRITE     = 5'd19;
```

Update the sequential always block to:
- latch the request on accept
- capture the two read beats
- assert rsp_valid

Replace the existing sequential block with:

```verilog
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state         <= S_INIT_WAIT;
            timer         <= 14'd0;
            init_done     <= 1'b0;
            rsp_valid     <= 1'b0;
            rsp_last      <= 1'b0;
            rsp_data      <= 32'd0;
            latched_we    <= 1'b0;
            latched_addr  <= 23'd0;
            latched_burst <= 1'b0;
            latched_be    <= 4'd0;
            latched_wdata <= 32'd0;
            dq_lo         <= 16'd0;
            dq_hi         <= 16'd0;
        end else begin
            if (state != next_state) timer <= 14'd0;
            else                     timer <= timer + 14'd1;
            state <= next_state;
            if (next_state == S_IDLE) init_done <= 1'b1;

            // Latch request on transition IDLE→ACTIVE
            if (state == S_IDLE && next_state == S_ACTIVE) begin
                latched_we    <= req_we;
                latched_addr  <= req_addr;
                latched_burst <= req_burst;
                latched_be    <= req_be;
                latched_wdata <= req_wdata;
            end

            // Capture read data
            if (state == S_READ_D0) dq_lo <= sdram_dq;
            if (state == S_READ_D1) begin
                dq_hi    <= sdram_dq;
                rsp_data <= {sdram_dq, dq_lo};
                rsp_valid <= 1'b1;
                rsp_last  <= 1'b1;
            end else begin
                rsp_valid <= 1'b0;
                rsp_last  <= 1'b0;
            end
        end
    end
```

- [ ] **Step 5: Run, expect PASS**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_sdram_ctrl \
  rtl/memory/sdram_ctrl.v rtl/memory/sdram_model.v sim/tb_sdram_ctrl.v && \
vvp sim/tb_sdram_ctrl
```

Expected:
```
OK   init_done asserted at cycle ~10020
OK   single read DEADBEEF
=== 2/2 tests passed ===
```

If the model fires a FATAL, you've got a tRCD/tRP/tRAS violation in the controller — read the FATAL message and fix the offending state's timer wait.

- [ ] **Step 6: Commit**

```bash
git add rtl/memory/sdram_ctrl.v sim/tb_sdram_ctrl.v
git commit -m "$(cat <<'EOF'
feat(sdram_ctrl): single-word random read transaction

Implements ACTIVE → READ → CL → DATA → BURST-TERMINATE → PRECHARGE
for D-side single-word reads. Reads two 16-bit beats and packs them
into a 32-bit response word.

Verified end-to-end against the model: pre-load 0xDEADBEEF, read it
back via the request port, get the correct 32-bit value.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task B3: Single-word write transaction

**Files:**
- Modify: `rtl/memory/sdram_ctrl.v`
- Modify: `sim/tb_sdram_ctrl.v`

- [ ] **Step 1: Add a write-then-read test to `tb_sdram_ctrl.v`**

After the existing read test, add:

```verilog
        // Test: write 0xCAFEBABE to a different address, then read it back
        // bank=0, row=20, col=10 → byte addr = (20<<9)|(10<<1) = 10260 + 20 = 10260 = 0x2814
        @(posedge clk);
        req_addr  = 23'h2814;
        req_we    = 1'b1;
        req_wdata = 32'hCAFEBABE;
        req_be    = 4'b1111;
        req_burst = 1'b0;
        req_valid = 1'b1;
        @(posedge clk);
        while (!req_ready) @(posedge clk);
        req_valid = 1'b0;
        // Wait for the write to complete (no rsp_valid for writes; just wait for ready again)
        repeat(15) @(posedge clk);

        // Now read it back
        @(posedge clk);
        req_addr  = 23'h2814;
        req_we    = 1'b0;
        req_burst = 1'b0;
        req_valid = 1'b1;
        @(posedge clk);
        while (!req_ready) @(posedge clk);
        req_valid = 1'b0;
        while (!rsp_valid) @(posedge clk);
        if (rsp_data !== 32'hCAFEBABE) begin
            $display("  FAIL write/read got=%08h expected=CAFEBABE", rsp_data);
            fail_count = fail_count + 1;
        end else begin
            $display("  OK   write/read CAFEBABE roundtrip");
            pass_count = pass_count + 1;
        end
```

- [ ] **Step 2: Run, expect FAIL (no write path yet)**

```bash
make sim_sdram_ctrl 2>&1 | tail -30
```

(Add `sim_sdram_ctrl` to root Makefile if not present yet — see Task B5.)

Expected: write completes (no error from model), but read returns the original mem state for that address (16'h0000), not 0xCAFEBABE. The fail message says `got=00000000`.

- [ ] **Step 3: Implement the write path in `sdram_ctrl.v`**

Add new state constants:

```verilog
    localparam S_WRITE_HI  = 5'd20;
    localparam S_WRITE_END = 5'd21;
    localparam TDPL = 2;
```

Replace the placeholder S_WRITE case in the combinational block:

```verilog
            S_WRITE: begin
                {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = CMD_WRITE;
                sdram_ba   = req_bank;
                sdram_addr = {3'b0, 1'b0, 1'b0, req_col};
                // First beat (low halfword)
                sdram_dqm  = {~latched_be[1], ~latched_be[0]};
                next_state = S_WRITE_HI;
            end
            S_WRITE_HI: begin
                // Second beat (high halfword) — chip auto-incremented col
                sdram_dqm  = {~latched_be[3], ~latched_be[2]};
                next_state = S_WRITE_END;
            end
            S_WRITE_END: begin
                if (timer >= TDPL - 1) next_state = S_PRE;
            end
```

Add a `dq` driver for writes. After the existing `inout wire [15:0] sdram_dq;` declaration in the port list, the controller needs to drive `sdram_dq` during S_WRITE and S_WRITE_HI. Add this near the top of the module:

```verilog
    reg        dq_oe;
    reg [15:0] dq_drive;
    assign sdram_dq = dq_oe ? dq_drive : 16'hzzzz;
```

Drive `dq_oe` and `dq_drive` from the combinational always block. Add to the defaults section:

```verilog
        dq_oe    = 1'b0;
        dq_drive = 16'd0;
```

And in the cases:

```verilog
            S_WRITE: begin
                // ... existing assignments ...
                dq_oe    = 1'b1;
                dq_drive = latched_wdata[15:0];
            end
            S_WRITE_HI: begin
                // ... existing ...
                dq_oe    = 1'b1;
                dq_drive = latched_wdata[31:16];
            end
```

- [ ] **Step 4: Run, expect PASS**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_sdram_ctrl \
  rtl/memory/sdram_ctrl.v rtl/memory/sdram_model.v sim/tb_sdram_ctrl.v && \
vvp sim/tb_sdram_ctrl
```

Expected:
```
OK   single read DEADBEEF
OK   write/read CAFEBABE roundtrip
=== 3/3 tests passed ===
```

- [ ] **Step 5: Commit**

```bash
git add rtl/memory/sdram_ctrl.v sim/tb_sdram_ctrl.v
git commit -m "$(cat <<'EOF'
feat(sdram_ctrl): single-word write transaction

Implements ACTIVE → WRITE (lo beat) → WRITE_HI (hi beat) → tDPL
→ PRECHARGE for single-word D-side writes. Drives DQ as a tristate
output during the write beats and uses DQM to honour byte enables.

Verified with a write/read roundtrip of 0xCAFEBABE through tb_sdram_ctrl.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task B4: 4-word burst read for I-cache refill

**Files:**
- Modify: `rtl/memory/sdram_ctrl.v`
- Modify: `sim/tb_sdram_ctrl.v`

- [ ] **Step 1: Pre-load 4 consecutive words and add a burst-read test**

In `tb_sdram_ctrl.v`, before the existing pre-load lines, also pre-load 4 consecutive halfwords at bank=0, row=30, col=0..7 (= 4 words = 8 halfwords):

```verilog
        // Pre-load for burst test
        model.mem[0][30*256 + 0] = 16'h1111;  // word 0 low
        model.mem[0][30*256 + 1] = 16'h2222;  // word 0 high
        model.mem[0][30*256 + 2] = 16'h3333;  // word 1 low
        model.mem[0][30*256 + 3] = 16'h4444;  // word 1 high
        model.mem[0][30*256 + 4] = 16'h5555;  // word 2 low
        model.mem[0][30*256 + 5] = 16'h6666;  // word 2 high
        model.mem[0][30*256 + 6] = 16'h7777;  // word 3 low
        model.mem[0][30*256 + 7] = 16'h8888;  // word 3 high
```

Add the burst test after the write test:

```verilog
        // Test: burst-of-4 read
        @(posedge clk);
        // bank=0, row=30, col=0 → byte = (30<<9) = 15360 = 0x3C00
        req_addr  = 23'h3C00;
        req_we    = 1'b0;
        req_burst = 1'b1;
        req_valid = 1'b1;
        @(posedge clk);
        while (!req_ready) @(posedge clk);
        req_valid = 1'b0;

        // Expect 4 rsp_valid pulses with the 4 packed words
        begin : burst_check
            reg [31:0] expected [0:3];
            integer i;
            expected[0] = 32'h22221111;
            expected[1] = 32'h44443333;
            expected[2] = 32'h66665555;
            expected[3] = 32'h88887777;
            for (i = 0; i < 4; i = i + 1) begin
                while (!rsp_valid) @(posedge clk);
                if (rsp_data !== expected[i]) begin
                    $display("  FAIL burst beat %0d got=%08h expected=%08h", i, rsp_data, expected[i]);
                    fail_count = fail_count + 1;
                end else begin
                    $display("  OK   burst beat %0d %08h", i, rsp_data);
                    pass_count = pass_count + 1;
                end
                if (i == 3 && !rsp_last)
                    $display("  WARN rsp_last not asserted on final beat");
                @(posedge clk);
            end
        end
```

- [ ] **Step 2: Run, expect FAIL**

The test will time out or get wrong data — the controller currently always burst-terminates after 1 word.

- [ ] **Step 3: Update the read FSM to handle burst mode**

We need to read 4 × 32-bit words = 8 × 16-bit beats from the chip when `latched_burst` is set, asserting `rsp_valid` for each completed 32-bit word.

Add states:

```verilog
    localparam S_READ_D2 = 5'd22;
    localparam S_READ_D3 = 5'd23;
    localparam S_READ_D4 = 5'd24;
    localparam S_READ_D5 = 5'd25;
    localparam S_READ_D6 = 5'd26;
    localparam S_READ_D7 = 5'd27;
```

Replace the read-data section of the combinational block with:

```verilog
            S_READ_D0: begin
                sdram_dqm  = 2'b00;
                next_state = S_READ_D1;
            end
            S_READ_D1: begin
                sdram_dqm  = 2'b00;
                next_state = latched_burst ? S_READ_D2 : S_READ_TERM;
            end
            S_READ_D2: begin sdram_dqm = 2'b00; next_state = S_READ_D3; end
            S_READ_D3: begin sdram_dqm = 2'b00; next_state = S_READ_D4; end
            S_READ_D4: begin sdram_dqm = 2'b00; next_state = S_READ_D5; end
            S_READ_D5: begin sdram_dqm = 2'b00; next_state = S_READ_D6; end
            S_READ_D6: begin sdram_dqm = 2'b00; next_state = S_READ_D7; end
            S_READ_D7: begin sdram_dqm = 2'b00; next_state = S_PRE; end
```

Update the sequential block to capture all 8 beats and emit 4 rsp_valid pulses:

```verilog
            // Capture read data — extended for burst
            rsp_valid <= 1'b0;
            rsp_last  <= 1'b0;
            if (state == S_READ_D0) dq_lo <= sdram_dq;
            if (state == S_READ_D1) begin
                rsp_data  <= {sdram_dq, dq_lo};
                rsp_valid <= 1'b1;
                rsp_last  <= !latched_burst;
            end
            if (state == S_READ_D2) dq_lo <= sdram_dq;
            if (state == S_READ_D3) begin
                rsp_data  <= {sdram_dq, dq_lo};
                rsp_valid <= 1'b1;
            end
            if (state == S_READ_D4) dq_lo <= sdram_dq;
            if (state == S_READ_D5) begin
                rsp_data  <= {sdram_dq, dq_lo};
                rsp_valid <= 1'b1;
            end
            if (state == S_READ_D6) dq_lo <= sdram_dq;
            if (state == S_READ_D7) begin
                rsp_data  <= {sdram_dq, dq_lo};
                rsp_valid <= 1'b1;
                rsp_last  <= 1'b1;
            end
```

(Replace the previous capture block — don't keep both.)

- [ ] **Step 4: Run, expect PASS**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_sdram_ctrl \
  rtl/memory/sdram_ctrl.v rtl/memory/sdram_model.v sim/tb_sdram_ctrl.v && \
vvp sim/tb_sdram_ctrl
```

Expected:
```
OK   single read DEADBEEF
OK   write/read CAFEBABE roundtrip
OK   burst beat 0 22221111
OK   burst beat 1 44443333
OK   burst beat 2 66665555
OK   burst beat 3 88887777
=== 7/7 tests passed ===
```

- [ ] **Step 5: Commit**

```bash
git add rtl/memory/sdram_ctrl.v sim/tb_sdram_ctrl.v
git commit -m "$(cat <<'EOF'
feat(sdram_ctrl): 4-word burst read for I-cache refill path

Adds the burst read path: when req_burst=1, the controller streams
all 8 16-bit beats (4 packed 32-bit words) through the response port,
asserting rsp_valid per word and rsp_last on the final beat.

Verified by pre-loading 8 sequential halfwords and reading them back
as 4 packed 32-bit values via tb_sdram_ctrl.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task B5: Refresh handling

The controller needs to inject AUTO-REFRESH commands every 780 cycles.

**Files:**
- Modify: `rtl/memory/sdram_ctrl.v`
- Modify: `sim/tb_sdram_ctrl.v`

- [ ] **Step 1: Add a long-running test that waits for ≥5 refreshes**

After the burst test in `tb_sdram_ctrl.v`:

```verilog
        // Test: refresh actually happens. Wait for ~5 refresh intervals
        // and check the model recorded multiple REFRESH commands.
        // Simplest: rely on the model's debug $display output and just
        // wait long enough that several should have fired.
        $display("--- Waiting for 5 refresh intervals (~3900 cycles) ---");
        repeat(5000) @(posedge clk);
        $display("OK   ran 5000 cycles past init with no FATAL");
        pass_count = pass_count + 1;
```

The real check here is that the model doesn't fire FATAL (refresh starvation isn't checked yet, but tRP/tRAS/etc still apply).

- [ ] **Step 2: Add refresh-pending counter and S_REFRESH state**

```verilog
    localparam REFRESH_INTERVAL = 780;
    localparam S_REFRESH         = 5'd28;
    localparam S_REFRESH_W       = 5'd29;
    localparam TRFC = 4;

    reg [9:0] refresh_counter;
    reg       refresh_pending;
```

Add to the sequential block:

```verilog
            // Refresh interval counter
            if (state == S_REFRESH) begin
                refresh_counter <= 10'd0;
                refresh_pending <= 1'b0;
            end else if (init_done) begin
                if (refresh_counter >= REFRESH_INTERVAL) begin
                    refresh_pending <= 1'b1;
                end else begin
                    refresh_counter <= refresh_counter + 10'd1;
                end
            end
```

Initialize in the reset clause:

```verilog
            refresh_counter <= 10'd0;
            refresh_pending <= 1'b0;
```

Update S_IDLE to check refresh_pending first:

```verilog
            S_IDLE: begin
                req_ready = !refresh_pending;
                if (refresh_pending)        next_state = S_REFRESH;
                else if (req_valid)         next_state = S_ACTIVE;
            end
            S_REFRESH: begin
                {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = CMD_REF;
                next_state = S_REFRESH_W;
            end
            S_REFRESH_W: begin
                if (timer >= TRFC - 1) next_state = S_IDLE;
            end
```

- [ ] **Step 3: Run, expect PASS**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_sdram_ctrl \
  rtl/memory/sdram_ctrl.v rtl/memory/sdram_model.v sim/tb_sdram_ctrl.v && \
vvp sim/tb_sdram_ctrl
```

Expected: at least 5 lines like `[time] sdram_model: REFRESH` from the model debug output, plus the test summary `=== 8/8 tests passed ===`.

- [ ] **Step 4: Commit**

```bash
git add rtl/memory/sdram_ctrl.v sim/tb_sdram_ctrl.v
git commit -m "$(cat <<'EOF'
feat(sdram_ctrl): periodic AUTO-REFRESH

Adds a 780-cycle refresh interval counter and an S_REFRESH state.
Refresh preempts new requests in IDLE so it can never be starved.
Verified by running 5000 idle cycles and confirming the model
records multiple REFRESH commands without firing any timing
assertions.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task B6: Random transaction stress test

A targeted stress test that issues 100 random reads/writes and verifies the controller never violates the protocol or returns wrong data.

**Files:**
- Modify: `sim/tb_sdram_ctrl.v`

- [ ] **Step 1: Add a random transaction loop**

After the refresh test:

```verilog
        // Stress: 100 random transactions
        $display("--- Stress: 100 random transactions ---");
        begin : stress
            integer t;
            reg [22:0] saddr;
            reg [31:0] sdata;
            reg [31:0] golden [0:127];
            reg [22:0] addrs  [0:127];
            integer addr_count;
            addr_count = 0;
            for (t = 0; t < 100; t = t + 1) begin
                saddr = ($random & 23'h7FFFFF) & ~23'h1;  // even (16-bit aligned)
                if ((t & 1) == 0) begin
                    // Write
                    sdata = $random;
                    @(posedge clk);
                    req_addr  = saddr;
                    req_we    = 1'b1;
                    req_wdata = sdata;
                    req_be    = 4'b1111;
                    req_burst = 1'b0;
                    req_valid = 1'b1;
                    @(posedge clk);
                    while (!req_ready) @(posedge clk);
                    req_valid = 1'b0;
                    addrs[addr_count]  = saddr;
                    golden[addr_count] = sdata;
                    addr_count = addr_count + 1;
                    repeat(15) @(posedge clk);
                end else if (addr_count > 0) begin
                    // Read a previously-written address
                    integer idx;
                    idx = $random % addr_count;
                    if (idx < 0) idx = -idx;
                    @(posedge clk);
                    req_addr  = addrs[idx];
                    req_we    = 1'b0;
                    req_burst = 1'b0;
                    req_valid = 1'b1;
                    @(posedge clk);
                    while (!req_ready) @(posedge clk);
                    req_valid = 1'b0;
                    while (!rsp_valid) @(posedge clk);
                    if (rsp_data !== golden[idx]) begin
                        $display("  FAIL stress idx=%0d addr=%06h got=%08h expected=%08h",
                                 idx, addrs[idx], rsp_data, golden[idx]);
                        fail_count = fail_count + 1;
                    end
                end
            end
            $display("OK   stress complete (%0d ops)", t);
            pass_count = pass_count + 1;
        end
```

- [ ] **Step 2: Run, expect PASS**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_sdram_ctrl \
  rtl/memory/sdram_ctrl.v rtl/memory/sdram_model.v sim/tb_sdram_ctrl.v && \
vvp sim/tb_sdram_ctrl
```

Expected: `OK   stress complete (100 ops)`. If any read returns wrong data, the controller has a bug — examine the failed address and the corresponding waveform in `sim/tb_sdram_ctrl.vcd` with GTKWave.

If you see FATAL from the model, the controller is violating timing. Most common cause: forgetting to wait after PRECHARGE before starting a new transaction in a different bank.

- [ ] **Step 3: Commit**

```bash
git add sim/tb_sdram_ctrl.v
git commit -m "$(cat <<'EOF'
test(sdram_ctrl): 100-op random stress test

Issues alternating writes and reads to random aligned 23-bit
addresses, comparing reads against a golden dictionary. This
test catches refresh-during-write bugs and bank-switching
timing errors that the targeted tests miss.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task B7: Wire controller test into Makefile

**Files:**
- Modify: `sim/Makefile`
- Modify: `Makefile` (root)

- [ ] **Step 1: Add `sdram_ctrl` target to `sim/Makefile`**

```makefile
sdram_ctrl: tb_sdram_ctrl
	@echo "--- Running SDRAM controller test ---"
	vvp tb_sdram_ctrl

tb_sdram_ctrl: tb_sdram_ctrl.v ../rtl/memory/sdram_ctrl.v ../rtl/memory/sdram_model.v
	iverilog $(IVFLAGS) -o tb_sdram_ctrl ../rtl/memory/sdram_ctrl.v ../rtl/memory/sdram_model.v tb_sdram_ctrl.v
```

Add to `.PHONY` and `all` and `clean` (same pattern as Task A5).

- [ ] **Step 2: Add `sim_sdram_ctrl` to root `Makefile`**

```makefile
sim_sdram_ctrl:
	$(MAKE) -C sim sdram_ctrl
```

Add to `.PHONY`.

- [ ] **Step 3: Verify**

```bash
make sim_sdram_ctrl
make sim_suite && make -C sim bytelane && make sim_sdram_model
```

Expected: all pass.

- [ ] **Step 4: Commit**

```bash
git add sim/Makefile Makefile
git commit -m "$(cat <<'EOF'
build(sim): wire sdram_ctrl test into Makefiles

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Phase C — SDRAM arbiter

The arbiter sits between two upstream clients (I-cache and D-side router) and the single downstream `sdram_ctrl` port. D-side has priority on grant; once a transaction starts, it runs to completion.

### Task C1: Arbiter with mock clients

**Files:**
- Create: `rtl/memory/sdram_arbiter.v`
- Create: `sim/tb_arbiter.v`

- [ ] **Step 1: Write the failing test for "D wins when both request"**

Create `sim/tb_arbiter.v` using the test skeleton. Instead of instantiating `sdram_ctrl` (which is slow because of init), instantiate a tiny mock controller that just acknowledges requests immediately and produces fake responses.

```verilog
`timescale 1ns/1ps

module tb_arbiter;
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst_n = 0;
    initial begin
        rst_n = 0;
        repeat(4) @(posedge clk);
        rst_n = 1;
    end

    // I-cache port
    reg         i_req_valid = 1'b0;
    reg  [22:0] i_req_addr  = 23'd0;
    wire        i_req_ready;
    wire [31:0] i_rsp_data;
    wire        i_rsp_valid;
    wire        i_rsp_last;

    // D-side port
    reg         d_req_valid = 1'b0;
    reg         d_req_we    = 1'b0;
    reg  [22:0] d_req_addr  = 23'd0;
    reg  [31:0] d_req_wdata = 32'd0;
    reg  [3:0]  d_req_be    = 4'b1111;
    wire        d_req_ready;
    wire [31:0] d_rsp_data;
    wire        d_rsp_valid;

    // Downstream → mock ctrl
    wire        ctrl_req_valid;
    wire        ctrl_req_we;
    wire [22:0] ctrl_req_addr;
    wire [31:0] ctrl_req_wdata;
    wire [3:0]  ctrl_req_be;
    wire        ctrl_req_burst;
    reg         ctrl_req_ready  = 1'b0;
    reg  [31:0] ctrl_rsp_data   = 32'd0;
    reg         ctrl_rsp_valid  = 1'b0;
    reg         ctrl_rsp_last   = 1'b0;

    sdram_arbiter dut (
        .clk(clk), .rst_n(rst_n),
        .i_req_valid(i_req_valid), .i_req_addr(i_req_addr),
        .i_req_ready(i_req_ready), .i_rsp_data(i_rsp_data),
        .i_rsp_valid(i_rsp_valid), .i_rsp_last(i_rsp_last),
        .d_req_valid(d_req_valid), .d_req_we(d_req_we),
        .d_req_addr(d_req_addr), .d_req_wdata(d_req_wdata),
        .d_req_be(d_req_be),
        .d_req_ready(d_req_ready), .d_rsp_data(d_rsp_data),
        .d_rsp_valid(d_rsp_valid),
        .ctrl_req_valid(ctrl_req_valid), .ctrl_req_we(ctrl_req_we),
        .ctrl_req_addr(ctrl_req_addr), .ctrl_req_wdata(ctrl_req_wdata),
        .ctrl_req_be(ctrl_req_be), .ctrl_req_burst(ctrl_req_burst),
        .ctrl_req_ready(ctrl_req_ready),
        .ctrl_rsp_data(ctrl_rsp_data), .ctrl_rsp_valid(ctrl_rsp_valid),
        .ctrl_rsp_last(ctrl_rsp_last)
    );

    integer fail_count = 0, pass_count = 0;

    initial begin
        $dumpfile("sim/tb_arbiter.vcd");
        $dumpvars(0, tb_arbiter);

        wait (rst_n);
        repeat(4) @(posedge clk);

        // Test: Both I and D request the same cycle. Mock ctrl is ready.
        // Expect: D wins.
        i_req_valid = 1'b1;
        i_req_addr  = 23'h111111;
        d_req_valid = 1'b1;
        d_req_we    = 1'b0;
        d_req_addr  = 23'h222222;
        ctrl_req_ready = 1'b1;
        @(posedge clk);
        // The arbiter should now be presenting D's request to ctrl
        if (ctrl_req_addr !== 23'h222222 || ctrl_req_we !== 1'b0) begin
            $display("  FAIL D-priority: ctrl_req_addr=%06h ctrl_req_we=%b", ctrl_req_addr, ctrl_req_we);
            fail_count = fail_count + 1;
        end else if (!d_req_ready || i_req_ready) begin
            $display("  FAIL D-priority: d_ready=%b i_ready=%b (expected 1, 0)", d_req_ready, i_req_ready);
            fail_count = fail_count + 1;
        end else begin
            $display("  OK   D wins same-cycle priority");
            pass_count = pass_count + 1;
        end

        $display("");
        $display("=== %0d/%0d tests passed ===", pass_count, pass_count + fail_count);
        $finish;
    end

    initial begin
        #100000;
        $display("TIMEOUT");
        $finish;
    end
endmodule
```

- [ ] **Step 2: Run, expect compile failure**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_arbiter \
  rtl/memory/sdram_arbiter.v sim/tb_arbiter.v
```

Expected: `Unknown module type: sdram_arbiter`

- [ ] **Step 3: Create `rtl/memory/sdram_arbiter.v`**

```verilog
// rtl/memory/sdram_arbiter.v
//
// 2-port arbiter for the SDRAM controller. D-side has priority on grant;
// once a transaction starts it runs to completion (no preemption).

`timescale 1ns/1ps

module sdram_arbiter (
    input  wire        clk,
    input  wire        rst_n,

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

    localparam S_IDLE   = 2'd0;
    localparam S_BUSY_I = 2'd1;
    localparam S_BUSY_D = 2'd2;

    reg [1:0] state, next_state;

    always @(*) begin
        next_state = state;
        case (state)
            S_IDLE: begin
                if (d_req_valid && ctrl_req_ready)      next_state = S_BUSY_D;
                else if (i_req_valid && ctrl_req_ready) next_state = S_BUSY_I;
            end
            S_BUSY_D: begin
                if (ctrl_rsp_valid)                     next_state = S_IDLE;
            end
            S_BUSY_I: begin
                if (ctrl_rsp_last)                      next_state = S_IDLE;
            end
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) state <= S_IDLE;
        else        state <= next_state;
    end

    // Forward downstream request based on which client is granted
    wire grant_d = (state == S_IDLE && d_req_valid && ctrl_req_ready) ||
                   (state == S_BUSY_D);
    wire grant_i = (state == S_IDLE && !d_req_valid && i_req_valid && ctrl_req_ready) ||
                   (state == S_BUSY_I);

    assign ctrl_req_valid  = grant_d ? d_req_valid : (grant_i ? i_req_valid : 1'b0);
    assign ctrl_req_we     = grant_d ? d_req_we    : 1'b0;
    assign ctrl_req_addr   = grant_d ? d_req_addr  : (grant_i ? i_req_addr : 23'd0);
    assign ctrl_req_wdata  = grant_d ? d_req_wdata : 32'd0;
    assign ctrl_req_be     = grant_d ? d_req_be    : 4'b1111;
    assign ctrl_req_burst  = grant_i;       // I-side always bursts; D never does

    // Ready to upstream client only when granted to that client
    assign d_req_ready = (state == S_IDLE) && ctrl_req_ready &&  d_req_valid;
    assign i_req_ready = (state == S_IDLE) && ctrl_req_ready && !d_req_valid && i_req_valid;

    // Route responses to the granted client
    assign d_rsp_data  = ctrl_rsp_data;
    assign d_rsp_valid = (state == S_BUSY_D) && ctrl_rsp_valid;

    assign i_rsp_data  = ctrl_rsp_data;
    assign i_rsp_valid = (state == S_BUSY_I) && ctrl_rsp_valid;
    assign i_rsp_last  = (state == S_BUSY_I) && ctrl_rsp_last;

endmodule
```

- [ ] **Step 4: Run, expect PASS**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_arbiter \
  rtl/memory/sdram_arbiter.v sim/tb_arbiter.v && vvp sim/tb_arbiter
```

Expected:
```
OK   D wins same-cycle priority
=== 1/1 tests passed ===
```

- [ ] **Step 5: Commit**

```bash
git add rtl/memory/sdram_arbiter.v sim/tb_arbiter.v
git commit -m "$(cat <<'EOF'
feat(sdram_arbiter): 2-port arbiter with D-side priority

Three-state FSM (IDLE, BUSY_I, BUSY_D) that grants D-side first
when both clients request the same cycle. Once granted, the
transaction runs to completion (no preemption). Verified with
a same-cycle priority test against a mock controller.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task C2: Arbiter — non-preemption test

When an I-burst is in progress and D arrives, D must wait until I-burst completes.

**Files:**
- Modify: `sim/tb_arbiter.v`

- [ ] **Step 1: Add the non-preemption test**

After the existing test:

```verilog
        // Reset signals
        i_req_valid = 1'b0;
        d_req_valid = 1'b0;
        ctrl_req_ready  = 1'b0;
        ctrl_rsp_valid  = 1'b0;
        ctrl_rsp_last   = 1'b0;
        @(posedge clk);

        // Test: I-burst starts, then D requests mid-burst → D waits
        i_req_valid = 1'b1;
        i_req_addr  = 23'h333333;
        ctrl_req_ready = 1'b1;
        @(posedge clk);
        // Should be in BUSY_I now
        ctrl_req_ready = 1'b0;  // ctrl no longer accepting (busy with burst)
        // Simulate 3 of 4 burst beats
        ctrl_rsp_valid = 1'b1;
        ctrl_rsp_last  = 1'b0;
        @(posedge clk);
        @(posedge clk);
        @(posedge clk);
        // D arrives in the middle
        d_req_valid = 1'b1;
        d_req_addr  = 23'h444444;
        @(posedge clk);
        if (d_req_ready) begin
            $display("  FAIL D got ready while I-burst in progress");
            fail_count = fail_count + 1;
        end else begin
            $display("  OK   D blocked while I-burst in progress");
            pass_count = pass_count + 1;
        end
        // Final beat of I burst
        ctrl_rsp_last = 1'b1;
        @(posedge clk);
        ctrl_rsp_valid = 1'b0;
        ctrl_rsp_last  = 1'b0;
        ctrl_req_ready = 1'b1;
        @(posedge clk);
        // Now D should be granted
        if (ctrl_req_addr !== 23'h444444) begin
            $display("  FAIL D not granted after I-burst, ctrl_req_addr=%06h", ctrl_req_addr);
            fail_count = fail_count + 1;
        end else begin
            $display("  OK   D granted after I-burst completes");
            pass_count = pass_count + 1;
        end
        i_req_valid = 1'b0;
        d_req_valid = 1'b0;
```

- [ ] **Step 2: Run, expect PASS**

```bash
iverilog -g2012 -Wall -DSIMULATION -o sim/tb_arbiter \
  rtl/memory/sdram_arbiter.v sim/tb_arbiter.v && vvp sim/tb_arbiter
```

Expected:
```
OK   D wins same-cycle priority
OK   D blocked while I-burst in progress
OK   D granted after I-burst completes
=== 3/3 tests passed ===
```

- [ ] **Step 3: Commit**

```bash
git add sim/tb_arbiter.v
git commit -m "$(cat <<'EOF'
test(sdram_arbiter): non-preemption of in-flight I-burst

Verifies that when an I-cache refill burst is in progress, a D-side
request arriving mid-burst must wait until the burst completes
before being granted.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task C3: Wire arbiter test into Makefile

**Files:**
- Modify: `sim/Makefile`
- Modify: `Makefile` (root)

- [ ] **Step 1: Add `arbiter` target to `sim/Makefile`**

```makefile
arbiter: tb_arbiter
	@echo "--- Running SDRAM arbiter test ---"
	vvp tb_arbiter

tb_arbiter: tb_arbiter.v ../rtl/memory/sdram_arbiter.v
	iverilog $(IVFLAGS) -o tb_arbiter ../rtl/memory/sdram_arbiter.v tb_arbiter.v
```

Update `.PHONY`, `all`, and `clean` accordingly (add `arbiter` and `tb_arbiter`).

- [ ] **Step 2: Add `sim_arbiter` to root `Makefile`**

```makefile
sim_arbiter:
	$(MAKE) -C sim arbiter
```

- [ ] **Step 3: Run everything**

```bash
make sim
```

Expected: all tests pass — old (alu, cpu, suite, bytelane) and new (sdram_model, sdram_ctrl, arbiter).

- [ ] **Step 4: Commit**

```bash
git add sim/Makefile Makefile
git commit -m "$(cat <<'EOF'
build(sim): wire sdram_arbiter test into Makefiles

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Phase D — New BRAM modules

Replace the oversized BRAM allocations from CLAUDE.md with sized variants that fit the M9K budget.

### Task D1: 4 KB single-port boot ROM module

**Files:**
- Create: `rtl/memory/bram_rom_4k.v`

- [ ] **Step 1: Create the module**

```verilog
// rtl/memory/bram_rom_4k.v
//
// 4 KB single-port boot ROM. Inferred to 4 M9K blocks (1 KB each).
// Initialised from a hex file specified by the INIT_FILE parameter.

`timescale 1ns/1ps

module bram_rom_4k #(
    parameter INIT_FILE = ""
) (
    input  wire        clk,
    input  wire [9:0]  addr,    // 1024 word addresses (4 KB / 4)
    output reg  [31:0] rdata
);

    reg [31:0] mem [0:1023];

    initial begin
        integer i;
        for (i = 0; i < 1024; i = i + 1) mem[i] = 32'h0000_0013;  // NOP
        if (INIT_FILE != "") $readmemh(INIT_FILE, mem);
    end

    always @(posedge clk) begin
        rdata <= mem[addr];
    end

endmodule
```

- [ ] **Step 2: Verify it compiles standalone**

```bash
iverilog -g2012 -Wall -DSIMULATION -o /tmp/bram_rom_4k_compile_check \
  rtl/memory/bram_rom_4k.v
```

Expected: clean compile, no warnings.

- [ ] **Step 3: Commit**

```bash
git add rtl/memory/bram_rom_4k.v
git commit -m "$(cat <<'EOF'
feat(memory): 4 KB single-port boot ROM module

Replaces the 16 KB boot ROM allocation from CLAUDE.md (which doesn't
fit in the EP4CE6's M9K budget). Uses 4 M9K blocks. Inferred as
synchronous BRAM by Quartus. Initialised from a hex file at synthesis
or simulation time via the INIT_FILE parameter.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task D2: 8 KB byte-enable dual-port data BRAM

**Files:**
- Create: `rtl/memory/bram_data_8k.v`

- [ ] **Step 1: Create the module**

```verilog
// rtl/memory/bram_data_8k.v
//
// 8 KB byte-enable dual-port data BRAM. Inferred to 8 M9K blocks
// (one per byte plane × 2 ports). 2048 32-bit word addresses.
//
// Port A is for CPU instruction fetch from the data region (rare —
// the CPU normally fetches from the boot ROM or via the I-cache).
// Port B is for CPU loads/stores.

`timescale 1ns/1ps

module bram_data_8k (
    input  wire        clk,

    // Port A — read-only
    input  wire [10:0] a_addr,    // 2048 words
    output reg  [31:0] a_rdata,

    // Port B — read/write with byte enables
    input  wire [10:0] b_addr,
    input  wire [3:0]  b_we,
    input  wire [31:0] b_wdata,
    output reg  [31:0] b_rdata
);

    // Four byte planes for byte-enable writes
    reg [7:0] mem0 [0:2047];
    reg [7:0] mem1 [0:2047];
    reg [7:0] mem2 [0:2047];
    reg [7:0] mem3 [0:2047];

    initial begin
        integer i;
        for (i = 0; i < 2048; i = i + 1) begin
            mem0[i] = 8'd0; mem1[i] = 8'd0;
            mem2[i] = 8'd0; mem3[i] = 8'd0;
        end
    end

    always @(posedge clk) begin
        // Port A
        a_rdata <= {mem3[a_addr], mem2[a_addr], mem1[a_addr], mem0[a_addr]};

        // Port B
        if (b_we[0]) mem0[b_addr] <= b_wdata[ 7: 0];
        if (b_we[1]) mem1[b_addr] <= b_wdata[15: 8];
        if (b_we[2]) mem2[b_addr] <= b_wdata[23:16];
        if (b_we[3]) mem3[b_addr] <= b_wdata[31:24];
        b_rdata <= {mem3[b_addr], mem2[b_addr], mem1[b_addr], mem0[b_addr]};
    end

endmodule
```

- [ ] **Step 2: Verify compiles**

```bash
iverilog -g2012 -Wall -DSIMULATION -o /tmp/bram_data_8k_compile_check \
  rtl/memory/bram_data_8k.v
```

- [ ] **Step 3: Commit**

```bash
git add rtl/memory/bram_data_8k.v
git commit -m "$(cat <<'EOF'
feat(memory): 8 KB byte-enable dual-port data BRAM

Replaces the 64 KB data BRAM from CLAUDE.md (which doesn't fit
in the EP4CE6's M9K budget). Uses 8 M9K blocks across 4 byte
planes. The byte-enable trick avoids read-modify-write cycles
on store-byte operations.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Phase E — Final verification

### Task E1: Run all tests, then lint everything

**Files:** none modified

- [ ] **Step 1: Run the full simulation suite**

```bash
make sim
```

Expected output (last lines, after the existing test results):
```
=== ALL TESTS PASSED (48 tests) ===           ← from sim_suite
=== ALL 13 BYTE-LANE TESTS PASSED ===          ← from bytelane
=== 4/4 tests passed (pre-violation) ===       ← from sdram_model
[FATAL message — expected]
=== 8/8 tests passed ===                       ← from sdram_ctrl
=== 3/3 tests passed ===                       ← from arbiter
```

If any test fails, fix it before proceeding. Do not commit a regression.

- [ ] **Step 2: Run Verilator lint on all new memory modules**

```bash
verilator --lint-only --Wall \
  -I rtl/core -I rtl/memory \
  rtl/memory/sdram_ctrl.v rtl/memory/sdram_arbiter.v \
  rtl/memory/bram_rom_4k.v rtl/memory/bram_data_8k.v
```

Expected: no errors, possibly some style warnings. If you see real warnings (unused signals, width mismatches, latches), fix them.

`sdram_model.v` is sim-only and intentionally uses non-synthesizable constructs (`$display`, `$finish`, hierarchical access from tests) — don't lint it.

- [ ] **Step 3: Verify the M9K budget on paper**

Open `docs/architecture.html` section 02 in your head and check that the new BRAMs match:
- Boot ROM: 4 KB → 4 M9K blocks ✓
- Data BRAM: 8 KB × 2 ports (with byte planes) → 8 M9K blocks ✓
- Total used so far: 12 / 30 blocks
- Remaining for I-cache (Plan 2) + peripherals: 18 blocks ✓

If the math doesn't work, the design has a problem — stop and discuss before proceeding to Plan 2.

- [ ] **Step 4: Final commit (if any lint fixes were needed)**

If you had to fix lint warnings:

```bash
git add <files>
git commit -m "$(cat <<'EOF'
fix(memory): clean up Verilator lint warnings

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

If there were no fixes, no commit is needed for this step.

---

### Task E2: Update CLAUDE.md status

**Files:**
- Modify: `CLAUDE.md`

The status section in CLAUDE.md still says "SDRAM controller: next to build". Update it.

- [ ] **Step 1: Read the current status section**

```bash
cat CLAUDE.md
```

- [ ] **Step 2: Update the status section**

Find the `## Status` section and edit:

Old:
```
## Status
- CPU core complete and verified — 48/48 tests pass
- BRAM, UART, top.v scaffolded
- SDRAM controller: next to build
- VGA controller: after SDRAM
- Target software: doomgeneric (RV32IM cross-compiled)
```

New:
```
## Status
- CPU core complete and verified — 48/48 tests pass
- BRAM, UART, top.v scaffolded
- SDRAM behavioural model + controller + arbiter complete (Plan 1) — sim-verified
- New 4 KB boot ROM and 8 KB data BRAM modules ready
- Next: I-cache + routers (Plan 2), then CPU integration (Plan 3), then bootloader (Plan 4)
- VGA controller: after Plan 4
- Target software: doomgeneric (RV32IM cross-compiled)
```

Also update the memory map section (the original had 16 KB boot ROM + 64 KB data BRAM):

Old:
```
## Memory map
- 0x0000_0000  Boot ROM  16KB BRAM
- 0x0001_0000  Data RAM  64KB BRAM
- 0x2000_0000  SDRAM     8MB (next milestone)
```

New:
```
## Memory map
- 0x0000_0000  Boot ROM   4 KB BRAM (UART loader, Plan 4)
- 0x0001_0000  Data RAM   8 KB BRAM (stack)
- 0x2000_0000  SDRAM      8 MB (HY57V641620ET-7, Plan 1 complete)
```

- [ ] **Step 3: Commit**

```bash
git add CLAUDE.md
git commit -m "$(cat <<'EOF'
docs: update CLAUDE.md status after SDRAM Plan 1 complete

Reflects completion of SDRAM behavioural model, controller, arbiter,
and new BRAM modules. Updates the memory map to the actual sizes
that fit on the EP4CE6.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Plan complete

After this plan, you should have:

- `rtl/memory/sdram_model.v` — timing-asserting behavioural model
- `rtl/memory/sdram_ctrl.v` — working controller with init, read, write, burst, refresh
- `rtl/memory/sdram_arbiter.v` — D-priority arbiter with non-preemption
- `rtl/memory/bram_rom_4k.v` — boot ROM module
- `rtl/memory/bram_data_8k.v` — data BRAM module
- 3 new testbenches all passing
- All previous tests still passing
- M9K budget: 12 / 30 blocks used so far

**Next plan:** Plan 2 builds the I-cache and the imem/dmem routers, validated against the controller from this plan.
