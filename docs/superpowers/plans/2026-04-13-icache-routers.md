# I-Cache & Memory Routers Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a 4 KB direct-mapped instruction cache between the CPU's IF stage and SDRAM, plus address-decode routers for both the instruction and data paths, so the CPU can fetch code from SDRAM at near-BRAM speed while data accesses route correctly to BRAM, MMIO, or SDRAM.

**Architecture:** The I-cache sits behind an `imem_router` that picks BRAM (boot ROM at `0x0000_xxxx`) or cache (SDRAM code at `0x2000_xxxx`). The `dmem_router` picks BRAM / MMIO / SDRAM for data accesses. Both routers produce a `ready` signal — always 1 for BRAM/MMIO, driven by the cache or SDRAM controller for SDRAM addresses. The CPU does NOT change in this plan — Plan 3 adds `imem_ready`/`dmem_ready` to the hazard unit. Here we build and test the cache and routers in isolation.

**Tech Stack:** Verilog-2001/2012, iverilog, vvp, Verilator lint. macOS.

---

## Background

**Required reading before starting:**
- [docs/sdram-design.html](../../sdram-design.html) — sections 4 (address mapping), 8 (burst), 11 (arbiter)
- [docs/superpowers/specs/2026-04-08-sdram-controller-design.md](../specs/2026-04-08-sdram-controller-design.md) — sections 6, 7, 8
- [rtl/memory/sdram_arbiter.v](../../../rtl/memory/sdram_arbiter.v) — the I-port interface (i_req_valid, i_req_addr, i_req_ready, i_rsp_data, i_rsp_valid, i_rsp_last)

**Key interfaces this plan connects to (already built in Plan 1):**

The arbiter's I-cache port:
```
i_req_valid  (out from cache → arbiter)    request a 4-word burst refill
i_req_addr   (out, 23-bit)                 line-aligned byte address in SDRAM
i_req_ready  (in from arbiter)             arbiter accepted the request
i_rsp_data   (in, 32-bit)                 one word of refill data
i_rsp_valid  (in)                          pulse per word (4 pulses per refill)
i_rsp_last   (in)                          pulse on 4th word — refill complete
```

The arbiter's D-side port:
```
d_req_valid, d_req_we, d_req_addr, d_req_wdata, d_req_be  (out from router → arbiter)
d_req_ready  (in from arbiter)
d_rsp_data   (in, 32-bit)
d_rsp_valid  (in)
```

**Memory map (revised in Plan 1):**
```
0x0000_0000 – 0x0000_0FFF   Boot ROM   4 KB   (bram_rom_4k)
0x0001_0000 – 0x0001_1FFF   Data BRAM  8 KB   (bram_data_8k)
0x2000_0000 – 0x207F_FFFF   SDRAM      8 MB   (via sdram_ctrl/arbiter)
0x4000_0000 – 0x4000_002F   MMIO       (UART, GPIO, Timer)
```

**I-cache geometry:**
```
Total data:     4 KB
Line size:      16 bytes (4 × 32-bit words)
Lines:          256
Associativity:  direct-mapped
Tag:            20 bits (addr[31:12])
Index:          8 bits (addr[11:4])
Word offset:    2 bits (addr[3:2])
Byte offset:    2 bits (addr[1:0]), always 0 for instruction fetch
```

---

## File Structure

### Created in this plan

| Path | Lines (est) | Responsibility |
|---|---|---|
| `rtl/memory/icache.v` | ~180 | 4 KB direct-mapped I-cache. FSM: RESET → IDLE → MISS_REQ → MISS_FILL → IDLE. Tag/data/valid arrays. Combinational hit path, burst refill from SDRAM arbiter. |
| `rtl/memory/imem_router.v` | ~40 | Address-decoded mux for instruction fetch. Routes `0x0000_xxxx` to boot ROM, `0x2000_xxxx` to I-cache. Produces `imem_data` and `imem_ready`. |
| `rtl/memory/dmem_router.v` | ~80 | Address-decoded mux for data load/store. Routes to BRAM, MMIO, or SDRAM D-port. Produces `dmem_rdata` and `dmem_ready`. Fans out write enables. |
| `sim/tb_icache.v` | ~300 | I-cache test against a mock SDRAM port. Tests cold miss, warm hit, conflict miss, burst refill, reset valid-clear. |
| `sim/tb_routers.v` | ~200 | Router tests with mock backends. Tests address decode for all regions, ready signal routing, write fanout. |
| `sim/tb_integrated.v` | ~250 | Full integration: CPU fetches from SDRAM through icache → arbiter → controller → model. Runs a hand-assembled program in SDRAM. |

### Modified in this plan

| Path | Change |
|---|---|
| `sim/Makefile` | Add `icache`, `routers`, `integrated` targets |
| `Makefile` (root) | Add convenience wrappers |
| `rtl/core/defines.vh` | Update memory map constants to match revised sizes |

### NOT touched in this plan

- `rtl/core/rv32im_cpu.v` — CPU port changes are Plan 3
- `rtl/core/rv32im_hazard.v` — stall changes are Plan 3
- `rtl/top.v` — full rewrite is Plan 3
- Existing testbenches — must still pass unchanged

---

## Phase A — I-Cache

### Task A1: I-cache skeleton with RESET state

**Files:**
- Create: `rtl/memory/icache.v`
- Create: `sim/tb_icache.v`

The cache starts in RESET, clears 256 valid bits over 256 cycles, then enters IDLE with `cpu_ready=0` during reset and `cpu_ready` driven by hit logic after.

- [ ] **Step 1: Create `sim/tb_icache.v` with a reset test**

```verilog
`timescale 1ns/1ps

module tb_icache;
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst_n = 0;

    // CPU side
    reg  [31:0] cpu_addr = 32'h2000_0000;
    wire [31:0] cpu_data;
    wire        cpu_ready;

    // SDRAM side (mock — directly driven from testbench)
    wire        sdram_req_valid;
    wire [22:0] sdram_req_addr;
    reg         sdram_req_ready = 0;
    reg  [31:0] sdram_rsp_data  = 0;
    reg         sdram_rsp_valid = 0;
    reg         sdram_rsp_last  = 0;

    icache dut (
        .clk(clk), .rst_n(rst_n),
        .cpu_addr(cpu_addr), .cpu_data(cpu_data), .cpu_ready(cpu_ready),
        .sdram_req_valid(sdram_req_valid), .sdram_req_addr(sdram_req_addr),
        .sdram_req_ready(sdram_req_ready),
        .sdram_rsp_data(sdram_rsp_data), .sdram_rsp_valid(sdram_rsp_valid),
        .sdram_rsp_last(sdram_rsp_last)
    );

    integer pass_count = 0, fail_count = 0;
    task check(input [255:0] name, input cond);
    begin
        if (cond) begin
            $display("  PASS: %0s", name);
            pass_count = pass_count + 1;
        end else begin
            $display("  FAIL: %0s", name);
            fail_count = fail_count + 1;
        end
    end
    endtask

    initial begin
        $dumpfile("tb_icache.vcd");
        $dumpvars(0, tb_icache);

        // Test 1: cpu_ready is 0 during reset
        rst_n = 0;
        repeat(4) @(posedge clk);
        check("ready=0 during reset", cpu_ready == 1'b0);

        // Release reset
        rst_n = 1;

        // Test 2: cpu_ready stays 0 during valid-bit clear (256 cycles)
        repeat(10) @(posedge clk);
        check("ready=0 during valid clear", cpu_ready == 1'b0);

        // Test 3: after 256+ cycles, cache enters IDLE
        repeat(250) @(posedge clk);
        // Now it should be past the reset state
        // cpu_ready will be 0 because there's a miss (no valid data)
        // but the FSM should be in IDLE, not RESET
        check("FSM left RESET state", dut.state != 2'd0);  // assuming S_RESET=0

        $display("\n  %0d / %0d tests passed", pass_count, pass_count + fail_count);
        $finish;
    end

    initial begin #1000000; $display("TIMEOUT"); $finish; end
endmodule
```

- [ ] **Step 2: Run, expect compile failure**

```bash
cd sim && iverilog -g2012 -Wall -DSIMULATION -I ../rtl/core -o tb_icache ../rtl/memory/icache.v tb_icache.v
```

Expected: `Unknown module type: icache`

- [ ] **Step 3: Create `rtl/memory/icache.v` with RESET FSM and tag/data/valid arrays**

```verilog
`timescale 1ns/1ps

module icache (
    input  wire        clk,
    input  wire        rst_n,

    // CPU side
    input  wire [31:0] cpu_addr,
    output wire [31:0] cpu_data,
    output wire        cpu_ready,

    // SDRAM side (to arbiter I-port)
    output reg         sdram_req_valid,
    output reg  [22:0] sdram_req_addr,
    input  wire        sdram_req_ready,
    input  wire [31:0] sdram_rsp_data,
    input  wire        sdram_rsp_valid,
    input  wire        sdram_rsp_last
);

    // =========================================================================
    //  Geometry
    // =========================================================================
    localparam LINES      = 256;
    localparam WORDS_LINE = 4;
    localparam TAG_WIDTH  = 20;   // addr[31:12]
    localparam IDX_WIDTH  = 8;    // addr[11:4]

    // =========================================================================
    //  Storage — combinational read (async), registered write
    //  (Quartus will infer M9K for synthesis; iverilog treats as reg arrays)
    // =========================================================================
    reg [TAG_WIDTH-1:0] tag_ram  [0:LINES-1];
    reg [31:0]          data_ram [0:LINES*WORDS_LINE-1]; // 256 lines × 4 words = 1024 entries
    reg [LINES-1:0]     valid;

    // =========================================================================
    //  Address decode
    // =========================================================================
    wire [TAG_WIDTH-1:0] addr_tag  = cpu_addr[31:12];
    wire [IDX_WIDTH-1:0] addr_idx  = cpu_addr[11:4];
    wire [1:0]           addr_word = cpu_addr[3:2];

    // =========================================================================
    //  Hit logic (combinational)
    // =========================================================================
    wire hit = valid[addr_idx] && (tag_ram[addr_idx] == addr_tag);

    // Data output: select word from the cache line
    assign cpu_data = data_ram[{addr_idx, addr_word}];

    // =========================================================================
    //  FSM
    // =========================================================================
    localparam S_RESET    = 2'd0;
    localparam S_IDLE     = 2'd1;
    localparam S_MISS_REQ = 2'd2;
    localparam S_MISS_FILL = 2'd3;

    reg [1:0] state;
    reg [8:0] reset_cnt;       // 0..255 for valid-bit clear (9 bits to count to 256)
    reg [1:0] fill_word_cnt;   // 0..3 for burst refill
    reg [TAG_WIDTH-1:0] miss_tag;
    reg [IDX_WIDTH-1:0] miss_idx;

    // cpu_ready: high only when in IDLE and hit
    assign cpu_ready = (state == S_IDLE) && hit;

    // =========================================================================
    //  State machine
    // =========================================================================
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= S_RESET;
            reset_cnt      <= 9'd0;
            valid          <= {LINES{1'b0}};  // clear all valid bits immediately
            sdram_req_valid <= 1'b0;
            fill_word_cnt  <= 2'd0;
            miss_tag       <= {TAG_WIDTH{1'b0}};
            miss_idx       <= {IDX_WIDTH{1'b0}};
        end else begin
            case (state)
                S_RESET: begin
                    // Walk through valid bits (redundant since we cleared on reset,
                    // but matches the spec and gives a clean init period)
                    if (reset_cnt < LINES) begin
                        valid[reset_cnt[7:0]] <= 1'b0;
                        reset_cnt <= reset_cnt + 1;
                    end else begin
                        state <= S_IDLE;
                    end
                end

                S_IDLE: begin
                    sdram_req_valid <= 1'b0;
                    if (!hit && cpu_addr[31:28] == 4'h2) begin
                        // Miss on an SDRAM address — start refill
                        miss_tag       <= addr_tag;
                        miss_idx       <= addr_idx;
                        fill_word_cnt  <= 2'd0;
                        state          <= S_MISS_REQ;
                    end
                end

                S_MISS_REQ: begin
                    // Request a 4-word burst from SDRAM
                    sdram_req_valid <= 1'b1;
                    sdram_req_addr  <= {cpu_addr[22:4], 4'b0000}; // line-aligned
                    if (sdram_req_ready) begin
                        sdram_req_valid <= 1'b0;
                        state           <= S_MISS_FILL;
                    end
                end

                S_MISS_FILL: begin
                    sdram_req_valid <= 1'b0;
                    if (sdram_rsp_valid) begin
                        // Write arriving word into data RAM
                        data_ram[{miss_idx, fill_word_cnt}] <= sdram_rsp_data;
                        fill_word_cnt <= fill_word_cnt + 1;

                        if (sdram_rsp_last) begin
                            // All 4 words received — update tag and valid
                            tag_ram[miss_idx] <= miss_tag;
                            valid[miss_idx]   <= 1'b1;
                            state             <= S_IDLE;
                        end
                    end
                end

                default: state <= S_RESET;
            endcase
        end
    end

endmodule
```

- [ ] **Step 4: Compile and run**

```bash
cd sim && iverilog -g2012 -Wall -DSIMULATION -I ../rtl/core -o tb_icache \
  ../rtl/memory/icache.v tb_icache.v && vvp tb_icache
```

Expected: 3/3 tests pass.

- [ ] **Step 5: Commit**

```bash
git add rtl/memory/icache.v sim/tb_icache.v
git commit -m "feat(icache): 4KB direct-mapped I-cache with RESET FSM

256 lines × 16 bytes, 20-bit tags, combinational hit path.
RESET state clears valid bits over 256 cycles. cpu_ready driven
by hit logic in IDLE state.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

### Task A2: Cache miss → refill → hit path

Add tests for the core cache behavior: cold miss triggers refill, then the same address hits.

**Files:**
- Modify: `sim/tb_icache.v`

- [ ] **Step 1: Add a cold-miss → refill → hit test**

After the existing tests in the `initial` block, add:

```verilog
        // ===== Test 4: Cold miss triggers sdram_req_valid =====
        $display("\n--- Cold miss test ---");
        cpu_addr = 32'h2000_0100;  // SDRAM address, idx=16, tag=0x20000
        @(posedge clk);
        check("cold miss: cpu_ready=0", cpu_ready == 1'b0);
        check("cold miss: sdram_req_valid=1", sdram_req_valid == 1'b1);

        // ===== Test 5: Accept the refill request =====
        sdram_req_ready = 1;
        @(posedge clk);
        sdram_req_ready = 0;

        // ===== Test 6: Feed 4 words of refill data =====
        // Line at addr 0x2000_0100: words at offsets 0, 4, 8, 12
        @(posedge clk);
        sdram_rsp_valid = 1; sdram_rsp_data = 32'hAAAA_0000; sdram_rsp_last = 0;
        @(posedge clk);
        sdram_rsp_data = 32'hBBBB_1111;
        @(posedge clk);
        sdram_rsp_data = 32'hCCCC_2222;
        @(posedge clk);
        sdram_rsp_data = 32'hDDDD_3333; sdram_rsp_last = 1;
        @(posedge clk);
        sdram_rsp_valid = 0; sdram_rsp_last = 0;

        // ===== Test 7: Same address now hits =====
        @(posedge clk);
        @(posedge clk);
        check("warm hit: cpu_ready=1", cpu_ready == 1'b1);
        check("warm hit: word 0", cpu_data == 32'hAAAA_0000);

        // ===== Test 8: Different word in same line =====
        cpu_addr = 32'h2000_0104;  // word offset 1
        @(posedge clk);
        check("same line word 1", cpu_data == 32'hBBBB_1111);

        cpu_addr = 32'h2000_0108;  // word offset 2
        @(posedge clk);
        check("same line word 2", cpu_data == 32'hCCCC_2222);

        cpu_addr = 32'h2000_010C;  // word offset 3
        @(posedge clk);
        check("same line word 3", cpu_data == 32'hDDDD_3333);
```

- [ ] **Step 2: Run, expect PASS on all new tests**

```bash
cd sim && iverilog -g2012 -Wall -DSIMULATION -I ../rtl/core -o tb_icache \
  ../rtl/memory/icache.v tb_icache.v && vvp tb_icache
```

- [ ] **Step 3: Add conflict miss test**

Two addresses with the same index but different tags — the second should evict the first.

```verilog
        // ===== Test 9: Conflict miss — different tag, same index =====
        $display("\n--- Conflict miss test ---");
        // addr 0x2001_0100 has same idx as 0x2000_0100 but tag=0x20010
        cpu_addr = 32'h2001_0100;
        @(posedge clk);
        check("conflict miss: cpu_ready=0", cpu_ready == 1'b0);

        // Refill the new line
        sdram_req_ready = 1;
        @(posedge clk);
        sdram_req_ready = 0;
        @(posedge clk);
        sdram_rsp_valid = 1;
        sdram_rsp_data = 32'hEEEE_0000; sdram_rsp_last = 0;
        @(posedge clk); sdram_rsp_data = 32'hFFFF_1111;
        @(posedge clk); sdram_rsp_data = 32'h1111_2222;
        @(posedge clk); sdram_rsp_data = 32'h2222_3333; sdram_rsp_last = 1;
        @(posedge clk);
        sdram_rsp_valid = 0; sdram_rsp_last = 0;
        @(posedge clk); @(posedge clk);

        check("conflict: new data correct", cpu_data == 32'hEEEE_0000);
        check("conflict: cpu_ready=1", cpu_ready == 1'b1);

        // ===== Test 10: Original address now misses =====
        cpu_addr = 32'h2000_0100;
        @(posedge clk);
        check("evicted: cpu_ready=0", cpu_ready == 1'b0);
```

- [ ] **Step 4: Run, expect all pass**

- [ ] **Step 5: Commit**

```bash
git add sim/tb_icache.v
git commit -m "test(icache): cold miss, warm hit, conflict miss tests

Verifies: cold miss triggers refill, warm hit returns correct word
for all 4 word offsets, conflict miss evicts the old line, evicted
address now misses.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

### Task A3: Wire I-cache test into Makefile

**Files:**
- Modify: `sim/Makefile`

- [ ] **Step 1: Add icache target**

```makefile
# ------------------------------------------------------------------
#  I-cache unit test
# ------------------------------------------------------------------
icache: tb_icache
	@echo "--- Running I-cache test ---"
	vvp tb_icache

tb_icache: tb_icache.v $(MEM)/icache.v
	iverilog $(IVFLAGS) -o tb_icache $(MEM)/icache.v tb_icache.v
```

Add `icache` to `.PHONY` line. Add `tb_icache` and `tb_icache.vcd` to the `clean` target.

- [ ] **Step 2: Verify**

```bash
make -C sim icache
```

- [ ] **Step 3: Commit**

```bash
git add sim/Makefile
git commit -m "build(sim): add icache test target

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

## Phase B — Routers

### Task B1: imem_router

**Files:**
- Create: `rtl/memory/imem_router.v`

- [ ] **Step 1: Create the module**

```verilog
`timescale 1ns/1ps

module imem_router (
    // CPU side
    input  wire [31:0] cpu_addr,       // PC from IF stage
    output wire [31:0] imem_data,      // instruction word to CPU
    output wire        imem_ready,     // 1 = data is valid this cycle

    // Boot ROM (0x0000_xxxx)
    output wire [9:0]  rom_addr,       // word address into 4KB ROM
    input  wire [31:0] rom_data,       // ROM read data (1-cycle latency)

    // I-cache (0x2000_xxxx)
    output wire [31:0] cache_addr,     // full address to cache
    input  wire [31:0] cache_data,     // cache read data
    input  wire        cache_ready     // cache hit
);

    wire is_rom   = (cpu_addr[31:28] == 4'h0);
    wire is_sdram = (cpu_addr[31:28] == 4'h2);

    assign rom_addr   = cpu_addr[11:2];   // word address (4KB = 1024 words)
    assign cache_addr = cpu_addr;

    assign imem_data  = is_rom ? rom_data : cache_data;
    assign imem_ready = is_rom ? 1'b1     : (is_sdram ? cache_ready : 1'b1);

endmodule
```

Note: `imem_ready` for ROM is always 1. For the boot ROM with registered output (1-cycle latency), the CPU pipeline's IF stage already accounts for this 1-cycle delay — the instruction is captured in the IF/ID register on the next clock edge. So `imem_ready = 1` means "the pipeline can advance normally."

- [ ] **Step 2: Compile-check**

```bash
iverilog -g2012 -Wall -DSIMULATION -o /tmp/check_imem_router rtl/memory/imem_router.v
```

- [ ] **Step 3: Commit**

```bash
git add rtl/memory/imem_router.v
git commit -m "feat(imem_router): address-decoded mux for instruction fetch

Routes 0x0xxx_xxxx to boot ROM (always ready), 0x2xxx_xxxx to
I-cache (ready when hit). Purely combinational.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

### Task B2: dmem_router

**Files:**
- Create: `rtl/memory/dmem_router.v`

- [ ] **Step 1: Create the module**

```verilog
`timescale 1ns/1ps

module dmem_router (
    // CPU side
    input  wire [31:0] dmem_addr,
    input  wire [31:0] dmem_wdata,
    input  wire [3:0]  dmem_we,
    input  wire        dmem_re,
    output wire [31:0] dmem_rdata,
    output wire        dmem_ready,

    // Data BRAM (0x0001_xxxx)
    output wire [10:0] bram_addr,       // word address into 8KB
    output wire [31:0] bram_wdata,
    output wire [3:0]  bram_we,
    input  wire [31:0] bram_rdata,

    // MMIO (0x4000_xxxx) — directly exposed, top.v handles sub-decode
    output wire        mmio_select,
    output wire [31:0] mmio_wdata,
    output wire [3:0]  mmio_we,
    input  wire [31:0] mmio_rdata,

    // SDRAM D-port (0x2xxx_xxxx) — to arbiter
    output wire        sdram_req_valid,
    output wire        sdram_req_we,
    output wire [22:0] sdram_req_addr,
    output wire [31:0] sdram_req_wdata,
    output wire [3:0]  sdram_req_be,
    input  wire        sdram_req_ready,
    input  wire [31:0] sdram_rsp_data,
    input  wire        sdram_rsp_valid
);

    // Address decode
    wire is_bram  = (dmem_addr[31:16] == 16'h0001);
    wire is_mmio  = (dmem_addr[31:24] == 8'h40);
    wire is_sdram = (dmem_addr[31:28] == 4'h2);

    // ---- BRAM path ----
    assign bram_addr  = dmem_addr[12:2];  // word address, 2048 words
    assign bram_wdata = dmem_wdata;
    assign bram_we    = is_bram ? dmem_we : 4'b0000;

    // ---- MMIO path ----
    assign mmio_select = is_mmio;
    assign mmio_wdata  = dmem_wdata;
    assign mmio_we     = is_mmio ? dmem_we : 4'b0000;

    // ---- SDRAM path ----
    wire sdram_access = is_sdram && (|dmem_we || dmem_re);
    assign sdram_req_valid = sdram_access;
    assign sdram_req_we    = |dmem_we;
    assign sdram_req_addr  = dmem_addr[22:0];
    assign sdram_req_wdata = dmem_wdata;
    assign sdram_req_be    = dmem_we;      // for writes
    // Note: for reads, dmem_we=0 and req_be doesn't matter

    // ---- Read data mux ----
    assign dmem_rdata = is_bram  ? bram_rdata
                      : is_mmio  ? mmio_rdata
                      : is_sdram ? sdram_rsp_data
                                 : 32'h0;

    // ---- Ready signal ----
    // BRAM and MMIO are always ready (combinational/1-cycle)
    // SDRAM stalls until the controller responds
    wire sdram_read_done  = is_sdram && !sdram_req_we && sdram_rsp_valid;
    wire sdram_write_done = is_sdram && sdram_req_we  && sdram_req_ready;
    assign dmem_ready = is_sdram ? (sdram_read_done || sdram_write_done || !sdram_access)
                                 : 1'b1;

endmodule
```

- [ ] **Step 2: Compile-check**

```bash
iverilog -g2012 -Wall -DSIMULATION -o /tmp/check_dmem_router rtl/memory/dmem_router.v
```

- [ ] **Step 3: Commit**

```bash
git add rtl/memory/dmem_router.v
git commit -m "feat(dmem_router): address-decoded mux for data load/store

Routes 0x0001_xxxx to BRAM, 0x40xx_xxxx to MMIO, 0x2xxx_xxxx to
SDRAM D-port. BRAM/MMIO always ready; SDRAM stalls until controller
responds. Write enables fanned out to selected target only.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

### Task B3: Router unit tests

**Files:**
- Create: `sim/tb_routers.v`

- [ ] **Step 1: Create the testbench**

Test both routers with mock backends. Key scenarios:
- imem_router: ROM address → imem_ready=1, SDRAM address with cache miss → imem_ready=0, cache hit → imem_ready=1
- dmem_router: BRAM read → dmem_ready=1, MMIO read → dmem_ready=1, SDRAM read → dmem_ready depends on rsp_valid, write fanout goes to correct target only

```verilog
`timescale 1ns/1ps

module tb_routers;
    reg clk = 0;
    always #10 clk = ~clk;

    integer pass_count = 0, fail_count = 0;
    task check(input [255:0] name, input cond);
    begin
        if (cond) begin $display("  PASS: %0s", name); pass_count = pass_count + 1; end
        else begin $display("  FAIL: %0s", name); fail_count = fail_count + 1; end
    end
    endtask

    // ==========================================
    //  imem_router test signals
    // ==========================================
    reg  [31:0] i_cpu_addr;
    wire [31:0] i_imem_data;
    wire        i_imem_ready;
    wire [9:0]  i_rom_addr;
    reg  [31:0] i_rom_data;
    wire [31:0] i_cache_addr;
    reg  [31:0] i_cache_data;
    reg         i_cache_ready;

    imem_router u_imem (
        .cpu_addr(i_cpu_addr), .imem_data(i_imem_data), .imem_ready(i_imem_ready),
        .rom_addr(i_rom_addr), .rom_data(i_rom_data),
        .cache_addr(i_cache_addr), .cache_data(i_cache_data), .cache_ready(i_cache_ready)
    );

    // ==========================================
    //  dmem_router test signals
    // ==========================================
    reg  [31:0] d_addr, d_wdata;
    reg  [3:0]  d_we;
    reg         d_re;
    wire [31:0] d_rdata;
    wire        d_ready;

    wire [10:0] d_bram_addr;
    wire [31:0] d_bram_wdata;
    wire [3:0]  d_bram_we;
    reg  [31:0] d_bram_rdata;

    wire        d_mmio_sel;
    wire [31:0] d_mmio_wdata;
    wire [3:0]  d_mmio_we;
    reg  [31:0] d_mmio_rdata;

    wire        d_sdram_req_valid, d_sdram_req_we;
    wire [22:0] d_sdram_req_addr;
    wire [31:0] d_sdram_req_wdata;
    wire [3:0]  d_sdram_req_be;
    reg         d_sdram_req_ready;
    reg  [31:0] d_sdram_rsp_data;
    reg         d_sdram_rsp_valid;

    dmem_router u_dmem (
        .dmem_addr(d_addr), .dmem_wdata(d_wdata), .dmem_we(d_we), .dmem_re(d_re),
        .dmem_rdata(d_rdata), .dmem_ready(d_ready),
        .bram_addr(d_bram_addr), .bram_wdata(d_bram_wdata), .bram_we(d_bram_we), .bram_rdata(d_bram_rdata),
        .mmio_select(d_mmio_sel), .mmio_wdata(d_mmio_wdata), .mmio_we(d_mmio_we), .mmio_rdata(d_mmio_rdata),
        .sdram_req_valid(d_sdram_req_valid), .sdram_req_we(d_sdram_req_we),
        .sdram_req_addr(d_sdram_req_addr), .sdram_req_wdata(d_sdram_req_wdata),
        .sdram_req_be(d_sdram_req_be), .sdram_req_ready(d_sdram_req_ready),
        .sdram_rsp_data(d_sdram_rsp_data), .sdram_rsp_valid(d_sdram_rsp_valid)
    );

    initial begin
        $dumpfile("tb_routers.vcd");
        $dumpvars(0, tb_routers);

        // Defaults
        i_cpu_addr = 0; i_rom_data = 0; i_cache_data = 0; i_cache_ready = 0;
        d_addr = 0; d_wdata = 0; d_we = 0; d_re = 0;
        d_bram_rdata = 0; d_mmio_rdata = 0;
        d_sdram_req_ready = 0; d_sdram_rsp_data = 0; d_sdram_rsp_valid = 0;

        // ==========================================
        //  imem_router tests
        // ==========================================
        $display("\n=== imem_router tests ===");

        // IR-1: ROM address → ready=1, data from ROM
        i_cpu_addr = 32'h0000_0100;
        i_rom_data = 32'hDEAD_BEEF;
        i_cache_data = 32'h1234_5678;
        i_cache_ready = 0;
        #1;
        check("IR-1 rom addr: ready=1", i_imem_ready == 1);
        check("IR-1 rom addr: data from rom", i_imem_data == 32'hDEAD_BEEF);
        check("IR-1 rom addr: rom_addr correct", i_rom_addr == 10'h040);  // 0x100/4=64=0x40

        // IR-2: SDRAM address, cache miss → ready=0
        i_cpu_addr = 32'h2000_0000;
        i_cache_ready = 0;
        i_cache_data = 32'hFFFF_FFFF;
        #1;
        check("IR-2 sdram miss: ready=0", i_imem_ready == 0);
        check("IR-2 sdram miss: data from cache", i_imem_data == 32'hFFFF_FFFF);

        // IR-3: SDRAM address, cache hit → ready=1
        i_cache_ready = 1;
        i_cache_data = 32'hCAFE_BABE;
        #1;
        check("IR-3 sdram hit: ready=1", i_imem_ready == 1);
        check("IR-3 sdram hit: data from cache", i_imem_data == 32'hCAFE_BABE);

        // ==========================================
        //  dmem_router tests
        // ==========================================
        $display("\n=== dmem_router tests ===");

        // DR-1: BRAM read
        d_addr = 32'h0001_0040; d_re = 1; d_we = 0;
        d_bram_rdata = 32'hBBBB_0001;
        #1;
        check("DR-1 bram read: ready=1", d_ready == 1);
        check("DR-1 bram read: data from bram", d_rdata == 32'hBBBB_0001);
        check("DR-1 bram read: bram_addr", d_bram_addr == 11'h010);  // 0x40/4=16=0x10
        check("DR-1 bram read: bram_we=0", d_bram_we == 4'h0);

        // DR-2: BRAM write — we goes to BRAM only
        d_addr = 32'h0001_0080; d_we = 4'hF; d_re = 0;
        d_wdata = 32'h1234_5678;
        #1;
        check("DR-2 bram write: bram_we=F", d_bram_we == 4'hF);
        check("DR-2 bram write: mmio_we=0", d_mmio_we == 4'h0);
        check("DR-2 bram write: sdram_req_valid=0", d_sdram_req_valid == 0);

        // DR-3: MMIO read
        d_addr = 32'h4000_0020; d_re = 1; d_we = 0;
        d_mmio_rdata = 32'hTIME_0001;
        d_mmio_rdata = 32'h0000_CAFE;
        #1;
        check("DR-3 mmio read: ready=1", d_ready == 1);
        check("DR-3 mmio read: data from mmio", d_rdata == 32'h0000_CAFE);
        check("DR-3 mmio read: mmio_select=1", d_mmio_sel == 1);

        // DR-4: MMIO write — we goes to MMIO only
        d_addr = 32'h4000_0000; d_we = 4'h1; d_re = 0;
        #1;
        check("DR-4 mmio write: mmio_we=1", d_mmio_we == 4'h1);
        check("DR-4 mmio write: bram_we=0", d_bram_we == 4'h0);

        // DR-5: SDRAM read — not ready until rsp_valid
        d_addr = 32'h2000_1000; d_re = 1; d_we = 0;
        d_sdram_rsp_valid = 0;
        #1;
        check("DR-5 sdram read: ready=0 (waiting)", d_ready == 0);
        check("DR-5 sdram read: req_valid=1", d_sdram_req_valid == 1);
        check("DR-5 sdram read: req_we=0", d_sdram_req_we == 0);

        d_sdram_rsp_valid = 1;
        d_sdram_rsp_data = 32'hSDRA_0001;
        d_sdram_rsp_data = 32'hAAAA_BBBB;
        #1;
        check("DR-5 sdram read: ready=1 (data arrived)", d_ready == 1);
        check("DR-5 sdram read: data from sdram", d_rdata == 32'hAAAA_BBBB);

        // DR-6: SDRAM write — ready when req_ready
        d_addr = 32'h2000_2000; d_we = 4'hF; d_re = 0;
        d_wdata = 32'hWRIT_DATA;
        d_wdata = 32'h1111_2222;
        d_sdram_req_ready = 0; d_sdram_rsp_valid = 0;
        #1;
        check("DR-6 sdram write: req_valid=1", d_sdram_req_valid == 1);
        check("DR-6 sdram write: req_we=1", d_sdram_req_we == 1);
        check("DR-6 sdram write: ready=0 (waiting)", d_ready == 0);

        d_sdram_req_ready = 1;
        #1;
        check("DR-6 sdram write: ready=1 (accepted)", d_ready == 1);

        // ---- Summary ----
        $display("\n  %0d / %0d router tests passed", pass_count, pass_count + fail_count);
        if (fail_count == 0) $display("  ALL ROUTER TESTS PASSED");
        $finish;
    end

    initial begin #100000; $display("TIMEOUT"); $finish; end
endmodule
```

- [ ] **Step 2: Compile and run**

```bash
cd sim && iverilog -g2012 -Wall -DSIMULATION -I ../rtl/core -o tb_routers \
  ../rtl/memory/imem_router.v ../rtl/memory/dmem_router.v tb_routers.v && \
  vvp tb_routers
```

- [ ] **Step 3: Add to Makefile**

```makefile
routers: tb_routers
	@echo "--- Running router tests ---"
	vvp tb_routers

tb_routers: tb_routers.v $(MEM)/imem_router.v $(MEM)/dmem_router.v
	iverilog $(IVFLAGS) -o tb_routers $(MEM)/imem_router.v $(MEM)/dmem_router.v tb_routers.v
```

- [ ] **Step 4: Commit**

```bash
git add sim/tb_routers.v sim/Makefile rtl/memory/imem_router.v rtl/memory/dmem_router.v
git commit -m "test(routers): imem and dmem router tests

16 tests covering: ROM/cache address decode and ready mux,
BRAM/MMIO/SDRAM address decode, write-enable fanout, ready
signal routing for stall-capable SDRAM path.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

## Phase C — Integration Test

### Task C1: Full-path integration (icache → arbiter → controller → model)

This is the big one: wire the I-cache to the real arbiter + controller + model and run an instruction fetch through the full stack.

**Files:**
- Create: `sim/tb_integrated.v`

- [ ] **Step 1: Create the integrated testbench**

The test pre-loads a small program into the SDRAM model, then drives `cpu_addr` through the I-cache → arbiter → controller → model chain and verifies the cache fills and hits correctly.

```verilog
`timescale 1ns/1ps

module tb_integrated;
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst_n = 0;

    // CPU → I-cache
    reg  [31:0] cpu_addr;
    wire [31:0] cpu_data;
    wire        cpu_ready;

    // I-cache → arbiter I-port
    wire        ic_req_valid;
    wire [22:0] ic_req_addr;
    wire        ic_req_ready;
    wire [31:0] ic_rsp_data;
    wire        ic_rsp_valid;
    wire        ic_rsp_last;

    // Arbiter → controller
    wire        ctrl_req_valid, ctrl_req_we, ctrl_req_burst;
    wire [22:0] ctrl_req_addr;
    wire [31:0] ctrl_req_wdata;
    wire [3:0]  ctrl_req_be;
    wire        ctrl_req_ready;
    wire [31:0] ctrl_rsp_data;
    wire        ctrl_rsp_valid, ctrl_rsp_last;
    wire        init_done;

    // SDRAM pins
    wire sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n;
    wire [1:0] sdram_ba;
    wire [12:0] sdram_addr;
    wire [1:0] sdram_dqm;
    wire [15:0] sdram_dq;

    // ---- I-cache ----
    icache u_icache (
        .clk(clk), .rst_n(rst_n),
        .cpu_addr(cpu_addr), .cpu_data(cpu_data), .cpu_ready(cpu_ready),
        .sdram_req_valid(ic_req_valid), .sdram_req_addr(ic_req_addr),
        .sdram_req_ready(ic_req_ready),
        .sdram_rsp_data(ic_rsp_data), .sdram_rsp_valid(ic_rsp_valid),
        .sdram_rsp_last(ic_rsp_last)
    );

    // ---- Arbiter (only I-port used; D-port tied off) ----
    sdram_arbiter u_arb (
        .clk(clk), .rst_n(rst_n),
        .i_req_valid(ic_req_valid), .i_req_addr(ic_req_addr),
        .i_req_ready(ic_req_ready), .i_rsp_data(ic_rsp_data),
        .i_rsp_valid(ic_rsp_valid), .i_rsp_last(ic_rsp_last),
        // D-port tied off
        .d_req_valid(1'b0), .d_req_we(1'b0), .d_req_addr(23'd0),
        .d_req_wdata(32'd0), .d_req_be(4'd0),
        .d_req_ready(), .d_rsp_data(), .d_rsp_valid(),
        // Downstream
        .ctrl_req_valid(ctrl_req_valid), .ctrl_req_we(ctrl_req_we),
        .ctrl_req_addr(ctrl_req_addr), .ctrl_req_wdata(ctrl_req_wdata),
        .ctrl_req_be(ctrl_req_be), .ctrl_req_burst(ctrl_req_burst),
        .ctrl_req_ready(ctrl_req_ready),
        .ctrl_rsp_data(ctrl_rsp_data), .ctrl_rsp_valid(ctrl_rsp_valid),
        .ctrl_rsp_last(ctrl_rsp_last)
    );

    // ---- SDRAM controller ----
    sdram_ctrl u_ctrl (
        .clk(clk), .rst_n(rst_n),
        .req_valid(ctrl_req_valid), .req_we(ctrl_req_we), .req_addr(ctrl_req_addr),
        .req_wdata(ctrl_req_wdata), .req_be(ctrl_req_be), .req_burst(ctrl_req_burst),
        .req_ready(ctrl_req_ready),
        .rsp_data(ctrl_rsp_data), .rsp_valid(ctrl_rsp_valid), .rsp_last(ctrl_rsp_last),
        .init_done(init_done),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n),
        .sdram_ba(sdram_ba), .sdram_addr(sdram_addr),
        .sdram_dqm(sdram_dqm), .sdram_dq(sdram_dq)
    );

    // ---- SDRAM model ----
    sdram_model u_model (
        .clk(clk), .cke(sdram_cke),
        .cs_n(sdram_cs_n), .ras_n(sdram_ras_n),
        .cas_n(sdram_cas_n), .we_n(sdram_we_n),
        .ba(sdram_ba), .addr(sdram_addr),
        .dqm(sdram_dqm), .dq(sdram_dq)
    );

    integer pass_count = 0, fail_count = 0;
    task check(input [255:0] name, input cond);
    begin
        if (cond) begin $display("  PASS: %0s", name); pass_count = pass_count + 1; end
        else begin $display("  FAIL: %0s", name); fail_count = fail_count + 1; end
    end
    endtask

    // Pre-load a "program" into the SDRAM model
    // 8 instructions at 0x2000_0000 (bank=0, row=0, col=0..15)
    initial begin
        // Word 0 at 0x2000_0000: ADDI x1, x0, 10 → 0x00A00093
        u_model.mem[0][0*256 + 0] = 16'h0093;  // lo
        u_model.mem[0][0*256 + 1] = 16'h00A0;  // hi
        // Word 1 at 0x2000_0004: ADDI x2, x0, 20 → 0x01400113
        u_model.mem[0][0*256 + 2] = 16'h0113;
        u_model.mem[0][0*256 + 3] = 16'h0140;
        // Word 2 at 0x2000_0008: ADD x3, x1, x2 → 0x002081B3
        u_model.mem[0][0*256 + 4] = 16'h81B3;
        u_model.mem[0][0*256 + 5] = 16'h0020;
        // Word 3 at 0x2000_000C: NOP → 0x00000013
        u_model.mem[0][0*256 + 6] = 16'h0013;
        u_model.mem[0][0*256 + 7] = 16'h0000;

        // A second cache line at 0x2000_0010 (idx=1)
        // Word 4 at 0x2000_0010: LUI x4, 0xDEADB → 0xDEADB237
        u_model.mem[0][0*256 + 8]  = 16'hB237;
        u_model.mem[0][0*256 + 9]  = 16'hDEAD;
        // Word 5-7: NOPs
        u_model.mem[0][0*256 + 10] = 16'h0013;
        u_model.mem[0][0*256 + 11] = 16'h0000;
        u_model.mem[0][0*256 + 12] = 16'h0013;
        u_model.mem[0][0*256 + 13] = 16'h0000;
        u_model.mem[0][0*256 + 14] = 16'h0013;
        u_model.mem[0][0*256 + 15] = 16'h0000;
    end

    initial begin
        $dumpfile("tb_integrated.vcd");
        $dumpvars(0, tb_integrated);

        rst_n = 0;
        cpu_addr = 32'h2000_0000;
        #100;
        rst_n = 1;

        // Wait for SDRAM init + cache reset
        wait(init_done);
        $display("SDRAM init done at %0t", $time);
        repeat(300) @(posedge clk);  // wait for cache reset (256 cycles)

        // ===== Test 1: First fetch — cold miss, refill, then hit =====
        $display("\n--- Test 1: Cold miss + refill for 0x2000_0000 ---");
        cpu_addr = 32'h2000_0000;
        check("cold miss: ready=0", cpu_ready == 0);

        // Wait for cache to refill (miss → arbiter → controller → model → back)
        repeat(100) @(posedge clk);
        check("after refill: ready=1", cpu_ready == 1);
        check("word 0 = ADDI x1,x0,10", cpu_data == 32'h00A0_0093);

        // ===== Test 2: Same line, different words — instant hit =====
        $display("\n--- Test 2: Same-line hits ---");
        cpu_addr = 32'h2000_0004;
        @(posedge clk); #1;
        check("word 1 hit: ready=1", cpu_ready == 1);
        check("word 1 = ADDI x2,x0,20", cpu_data == 32'h0140_0113);

        cpu_addr = 32'h2000_0008;
        @(posedge clk); #1;
        check("word 2 hit", cpu_data == 32'h0020_81B3);

        cpu_addr = 32'h2000_000C;
        @(posedge clk); #1;
        check("word 3 hit (NOP)", cpu_data == 32'h0000_0013);

        // ===== Test 3: Next cache line — miss, refill, hit =====
        $display("\n--- Test 3: Next line miss + refill ---");
        cpu_addr = 32'h2000_0010;
        @(posedge clk); #1;
        check("line 1 cold miss: ready=0", cpu_ready == 0);

        repeat(100) @(posedge clk);
        check("line 1 after refill: ready=1", cpu_ready == 1);
        check("word 4 = LUI x4,0xDEADB", cpu_data == 32'hDEAD_B237);

        // ===== Test 4: Go back to first line — still cached =====
        $display("\n--- Test 4: First line still cached ---");
        cpu_addr = 32'h2000_0000;
        @(posedge clk); #1;
        check("line 0 still cached: ready=1", cpu_ready == 1);
        check("line 0 word 0 still correct", cpu_data == 32'h00A0_0093);

        // ===== Test 5: Measure miss latency =====
        $display("\n--- Test 5: Miss latency measurement ---");
        // Access a new line that hasn't been cached
        cpu_addr = 32'h2000_1000;  // idx=256→0 (wraps), different tag
        @(posedge clk);
        begin : measure_latency
            integer start_time, end_time, latency;
            start_time = $time;
            while (!cpu_ready) @(posedge clk);
            end_time = $time;
            latency = (end_time - start_time) / 20;
            $display("  Miss latency: %0d cycles", latency);
            check("miss latency reasonable (< 50 cycles)", latency < 50);
        end

        // ---- Summary ----
        $display("\n  %0d / %0d integrated tests passed", pass_count, pass_count + fail_count);
        if (fail_count == 0) $display("  ALL INTEGRATED TESTS PASSED");
        repeat(10) @(posedge clk);
        $finish;
    end

    initial begin
        #50_000_000;
        $display("TIMEOUT");
        $finish;
    end
endmodule
```

- [ ] **Step 2: Compile and run**

```bash
cd sim && iverilog -g2012 -Wall -DSIMULATION -I ../rtl/core -o tb_integrated \
  ../rtl/memory/icache.v ../rtl/memory/sdram_arbiter.v \
  ../rtl/memory/sdram_ctrl.v ../rtl/memory/sdram_model.v \
  tb_integrated.v && vvp tb_integrated
```

This is the first test where data flows through the full SDRAM stack. If the model fires a FATAL, the cache or arbiter is violating SDRAM protocol.

- [ ] **Step 3: Add to Makefile**

```makefile
integrated: tb_integrated
	@echo "--- Running integrated SDRAM+cache test ---"
	vvp tb_integrated

tb_integrated: tb_integrated.v $(MEM)/icache.v $(MEM)/sdram_arbiter.v $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v
	iverilog $(IVFLAGS) -o tb_integrated $(MEM)/icache.v $(MEM)/sdram_arbiter.v \
	  $(MEM)/sdram_ctrl.v $(MEM)/sdram_model.v tb_integrated.v
```

- [ ] **Step 4: Commit**

```bash
git add sim/tb_integrated.v sim/Makefile
git commit -m "test(integrated): full I-cache → arbiter → controller → model path

First test where instruction fetch goes through the entire SDRAM
stack. Pre-loads a program into the SDRAM model, fetches through
the cache, verifies cold miss + refill, same-line hits, cross-line
miss, cache persistence, and miss latency measurement.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

## Phase D — Update defines and verify

### Task D1: Update defines.vh memory map

**Files:**
- Modify: `rtl/core/defines.vh`

- [ ] **Step 1: Update the memory map constants**

Change the ROM and BRAM ranges to match the actual module sizes:

Old:
```verilog
`define ADDR_ROM_BASE   32'h0000_0000
`define ADDR_ROM_END    32'h0000_3FFF   // 16 KB boot ROM (BRAM)
`define ADDR_BRAM_BASE  32'h0001_0000
`define ADDR_BRAM_END   32'h0001_FFFF   // 64 KB BRAM  (stack / globals)
```

New:
```verilog
`define ADDR_ROM_BASE   32'h0000_0000
`define ADDR_ROM_END    32'h0000_0FFF   // 4 KB boot ROM (bram_rom_4k)
`define ADDR_BRAM_BASE  32'h0001_0000
`define ADDR_BRAM_END   32'h0001_1FFF   // 8 KB data BRAM (bram_data_8k)
```

- [ ] **Step 2: Verify all existing tests still pass**

```bash
make sim_suite && make -C sim bytelane && make sim_sdram_ctrl && make -C sim arbiter && make -C sim icache && make -C sim routers && make -C sim integrated
```

- [ ] **Step 3: Commit**

```bash
git add rtl/core/defines.vh
git commit -m "fix(defines): update memory map to actual ROM/BRAM sizes

ROM: 16KB → 4KB (0x0000_0FFF). BRAM: 64KB → 8KB (0x0001_1FFF).
Matches the bram_rom_4k and bram_data_8k modules from Plan 1.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

### Task D2: Full regression + lint

- [ ] **Step 1: Run all tests**

```bash
make sim && make -C sim icache && make -C sim routers && make -C sim integrated && make -C sim sdram_vp
```

All must pass. No FATAL from the model.

- [ ] **Step 2: Lint new modules**

```bash
verilator --lint-only --Wall rtl/memory/icache.v
verilator --lint-only --Wall rtl/memory/imem_router.v
verilator --lint-only --Wall rtl/memory/dmem_router.v
```

Fix any real warnings (unused signals are OK if intentional).

- [ ] **Step 3: Commit any lint fixes**

---

## Plan complete

After this plan, you should have:

- `rtl/memory/icache.v` — working 4 KB direct-mapped I-cache
- `rtl/memory/imem_router.v` — instruction address decode mux
- `rtl/memory/dmem_router.v` — data address decode mux
- 3 new testbenches: cache isolation, routers, full integration
- Updated `defines.vh` with correct memory sizes
- All previous tests still passing

**M9K budget after Plan 2:** 12 (Plan 1) + 5 (I-cache) = 17 / 30 blocks

**Next plan:** Plan 3 adds `imem_ready`/`dmem_ready` to the CPU hazard unit, rewrites `top.v` to wire everything together, and runs the first RV32IM program from SDRAM through the cache.
