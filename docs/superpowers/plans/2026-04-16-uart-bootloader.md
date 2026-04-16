# UART Bootloader Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a UART RX module and a bootloader in the boot ROM that receives a program over serial and loads it into SDRAM, so software can be iterated without rebuilding the FPGA bitstream.

**Architecture:** The UART RX module (`uart_rx.v`) is a companion to the existing `uart_tx.v`, mapped at a new MMIO address `0x4000_0004`. The bootloader is hand-assembled RV32IM code pre-loaded into the 4 KB boot ROM. It waits for a magic byte, reads a length, receives that many bytes into SDRAM starting at `0x2000_0000`, then jumps to `0x2000_0000`. The host-side tool is a Python script.

**Tech Stack:** Verilog, RV32IM hand-assembly, Python 3.

---

## Background

**What exists:**
- `uart_tx.v` at `0x4000_0000` — write a byte (data in [7:0] on store), read status (bit 0 = ready)
- Boot ROM (`bram_rom_4k`) at `0x0000_0000` — currently contains `LUI x1,0x20000; JALR x0,x1,0` (jump to SDRAM)
- CPU boots at `0x0000_0000`, runs from BRAM, can jump to SDRAM after SDRAM init

**What we're adding:**
- `uart_rx.v` — UART receiver module at `0x4000_0004`
- Bootloader code in the boot ROM — replaces the current 2-instruction jump stub
- MMIO wiring for the new RX module in `top.v`
- `tb_top_sdram.v` update — test the loader by feeding bytes into the UART RX

**UART RX MMIO interface:**
- Address `0x4000_0004`: read → `{23'd0, rx_valid, rx_data[7:0]}` (bit 8 = valid flag, bits [7:0] = data)
- Reading clears the valid flag (the byte is consumed)
- Write is ignored

**Bootloader protocol (minimal, no CRC for simplicity):**
1. Loader prints banner `"RD\n"` over UART TX (3 bytes — host can detect this)
2. Waits for magic byte `0xAA` on UART RX
3. Reads 4 bytes little-endian → program length in bytes (N)
4. Reads N bytes → stores to SDRAM starting at `0x2000_0000`, one byte at a time using `SB`
5. Prints `"OK\n"` over UART TX
6. Jumps to `0x2000_0000`

---

## File Structure

### Created

| Path | Lines (est) | Purpose |
|---|---|---|
| `rtl/peripherals/uart_rx.v` | ~70 | UART 8-N-1 receiver. Oversamples at 16× baud for edge detection. |
| `sw/loader/boot.hex` | ~40 | Hand-assembled bootloader in hex format, loaded into bram_rom_4k |

### Modified

| Path | Change |
|---|---|
| `rtl/top.v` | Add uart_rx instantiation, wire to MMIO at 0x4000_0004 |
| `sim/tb_top_sdram.v` | Add loader test: feed bytes into UART RX, verify program loads and runs |
| `sim/Makefile` | Update if needed |

---

## Task 1: UART RX module

**Files:**
- Create: `rtl/peripherals/uart_rx.v`

- [ ] **Step 1: Create the UART RX module**

Mirror the uart_tx structure but in reverse — detect start bit, sample 8 data bits at baud center, assert valid for one cycle when byte complete.

```verilog
`timescale 1ns/1ps

module uart_rx #(
    parameter CLK_HZ = 50_000_000,
    parameter BAUD   = 115_200
)(
    input  wire       clk,
    input  wire       rst_n,

    input  wire       rx,          // serial input (idle = 1)

    output reg  [7:0] dout,        // received byte
    output reg        valid,       // 1-cycle pulse when byte ready
    input  wire       clear        // pulse to clear valid (CPU read acknowledged)
);

    localparam integer CLKS_PER_BIT = CLK_HZ / BAUD;       // 434 @ 50 MHz
    localparam integer HALF_BIT     = CLKS_PER_BIT / 2;    // 217 — sample at center

    // FSM
    localparam S_IDLE  = 2'd0;
    localparam S_START = 2'd1;
    localparam S_DATA  = 2'd2;
    localparam S_STOP  = 2'd3;

    reg [1:0]  state;
    reg [$clog2(CLKS_PER_BIT)-1:0] baud_cnt;
    reg [2:0]  bit_idx;
    reg [7:0]  shift;

    // Double-flop synchronizer for metastability
    reg rx_sync1, rx_sync2;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_sync1 <= 1'b1;
            rx_sync2 <= 1'b1;
        end else begin
            rx_sync1 <= rx;
            rx_sync2 <= rx_sync1;
        end
    end
    wire rx_in = rx_sync2;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= S_IDLE;
            baud_cnt <= 0;
            bit_idx  <= 0;
            shift    <= 0;
            dout     <= 0;
            valid    <= 0;
        end else begin
            // Clear valid when CPU reads (or after 1 cycle if not cleared externally)
            if (clear)
                valid <= 0;

            case (state)
                S_IDLE: begin
                    baud_cnt <= 0;
                    bit_idx  <= 0;
                    if (rx_in == 1'b0) begin    // start bit detected (falling edge)
                        state <= S_START;
                    end
                end

                S_START: begin
                    // Wait half a bit period to reach center of start bit
                    if (baud_cnt == HALF_BIT - 1) begin
                        baud_cnt <= 0;
                        if (rx_in == 1'b0)      // still low — valid start
                            state <= S_DATA;
                        else
                            state <= S_IDLE;     // glitch — abort
                    end else begin
                        baud_cnt <= baud_cnt + 1;
                    end
                end

                S_DATA: begin
                    if (baud_cnt == CLKS_PER_BIT - 1) begin
                        baud_cnt <= 0;
                        shift    <= {rx_in, shift[7:1]};   // LSB first
                        if (bit_idx == 3'd7) begin
                            state <= S_STOP;
                        end else begin
                            bit_idx <= bit_idx + 1;
                        end
                    end else begin
                        baud_cnt <= baud_cnt + 1;
                    end
                end

                S_STOP: begin
                    if (baud_cnt == CLKS_PER_BIT - 1) begin
                        baud_cnt <= 0;
                        dout     <= shift;
                        valid    <= 1'b1;
                        state    <= S_IDLE;
                    end else begin
                        baud_cnt <= baud_cnt + 1;
                    end
                end
            endcase
        end
    end
endmodule
```

- [ ] **Step 2: Compile-check**

```bash
iverilog -g2012 -Wall -DSIMULATION -o /tmp/check_uart_rx rtl/peripherals/uart_rx.v
```

- [ ] **Step 3: Commit**

```bash
git add rtl/peripherals/uart_rx.v
git commit -m "feat(uart_rx): UART 8-N-1 receiver module

Companion to uart_tx. Detects start bit, samples 8 data bits at
baud center using half-bit-period offset, outputs byte on valid
pulse. Double-flop synchronizer on RX input for metastability.
Parametric CLK_HZ and BAUD (default 50 MHz / 115200).

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

## Task 2: Wire UART RX into top.v

**Files:**
- Modify: `rtl/top.v`

- [ ] **Step 1: Add uart_rx instantiation**

Near the existing uart_tx instance, add:

```verilog
// ---- UART RX ----
wire [7:0] uart_rx_data;
wire       uart_rx_valid;
wire       uart_rx_clear;

uart_rx #(.CLK_HZ(50_000_000), .BAUD(115_200)) u_uart_rx (
    .clk   (clk_cpu),
    .rst_n (rst_n),
    .rx    (uart_rxd),       // physical pin input
    .dout  (uart_rx_data),
    .valid (uart_rx_valid),
    .clear (uart_rx_clear)
);
```

Add `uart_rxd` as a top-level input port.

- [ ] **Step 2: Update MMIO read mux**

Add `0x4000_0004` to the MMIO rdata mux:

```verilog
else if (dmem_addr == 32'h4000_0004)
    mmio_rdata = {23'd0, uart_rx_valid, uart_rx_data};
```

- [ ] **Step 3: Wire the clear signal**

The CPU clears the RX valid flag by reading the register. Generate a clear pulse when the CPU reads from `0x4000_0004`:

```verilog
assign uart_rx_clear = dmem_re && (dmem_addr == 32'h4000_0004);
```

Wait — `dmem_re` comes from the CPU and may be held for multiple cycles during a stall. We need the clear to be a single-cycle pulse when the read actually completes. Use `dmem_ready` to gate it:

```verilog
assign uart_rx_clear = dmem_re && dmem_ready && (dmem_addr == 32'h4000_0004);
```

Actually for MMIO reads, `dmem_ready` is always 1, so this simplifies to:

```verilog
assign uart_rx_clear = dmem_re && (dmem_addr == 32'h4000_0004);
```

But we need to be careful about stalls — when the pipeline is stalled, `dmem_re` might be held. The `exmem_mem_read` signal that drives `dmem_re` is held during `stall_exmem`. So the clear pulse fires once on the first cycle, and if the pipeline stalls, `dmem_re` stays high but the byte is already consumed. This is fine — the CPU reads the byte once, gets the value, and the valid flag clears.

- [ ] **Step 4: Commit**

```bash
git add rtl/top.v
git commit -m "feat(top): wire UART RX at 0x4000_0004

Read returns {23'd0, rx_valid, rx_data[7:0]}. Reading clears
the valid flag. CPU polls bit 8 to check if a byte is available.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

## Task 3: Bootloader code

**Files:**
- Create: `sw/loader/boot.hex`
- Create: `sw/loader/boot.S` (source — for documentation, not assembled by toolchain)

The bootloader lives in the boot ROM at `0x0000_0000`. It's hand-assembled because we don't have a cross-compiler set up yet. The boot ROM is only 4 KB = 1024 words, and the loader uses ~30 instructions.

- [ ] **Step 1: Write the bootloader assembly**

```asm
# ============================================
#  risc-doom UART bootloader
#
#  Protocol:
#    1. Print "RD\n" (banner)
#    2. Wait for magic byte 0xAA
#    3. Read 4-byte length (little-endian)
#    4. Read N bytes → SDRAM at 0x2000_0000
#    5. Print "OK\n"
#    6. Jump to 0x2000_0000
#
#  Register usage:
#    x1  = UART base (0x4000_0000)
#    x2  = SDRAM base (0x2000_0000)
#    x3  = temp / byte read
#    x4  = byte count (length)
#    x5  = temp
# ============================================

        # x1 = 0x4000_0000 (UART base)
        LUI   x1, 0x40000           # 0000: 40000_0B7

        # --- Print "RD\n" ---
        ADDI  x3, x0, 0x52          # 0004: 05200193    'R'
        SW    x3, 0(x1)             # 0008: 0030A023
        ADDI  x3, x0, 0x44          # 000C: 04400193    'D'
        SW    x3, 0(x1)             # 0010: 0030A023
        ADDI  x3, x0, 0x0A          # 0014: 00A00193    '\n'
        SW    x3, 0(x1)             # 0018: 0030A023

        # --- Wait for magic 0xAA ---
wait_magic:
        LW    x3, 4(x1)             # 001C: 0040A183    read UART RX
        ANDI  x5, x3, 0x100         # 0020: 1001F293    check bit 8 (valid)
        BEQ   x5, x0, wait_magic    # 0024: FE028CE3    if not valid, loop
        ANDI  x3, x3, 0xFF          # 0028: 0FF1F193    mask data byte
        ADDI  x5, x0, 0xAA          # 002C: 0AA00293    magic value
        # Note: 0xAA = 170 which doesn't fit in signed 12-bit. 
        # Use: ADDI x5, x0, -86 (0xFFFFFFAA & 0xFF = 0xAA)
        # Actually: ADDI sign-extends. 0xAA = 170. Max positive imm = 2047. 170 fits!
        # Wait — 0xAA = 170 decimal. ADDI imm is signed 12-bit: range -2048 to +2047. 170 fits.
        BNE   x3, x5, wait_magic    # 0030: FE029AE3    if not 0xAA, keep waiting

        # --- Read 4-byte length (little-endian) ---
        # x4 = len_byte0 | (len_byte1 << 8) | (len_byte2 << 16) | (len_byte3 << 24)
        ADDI  x4, x0, 0             # 0034: 00000213    x4 = 0

        # Byte 0
        JAL   x6, read_byte         # 0038: call read_byte → x3
        OR    x4, x4, x3            # 003C: 00326233    x4 |= byte0

        # Byte 1
        JAL   x6, read_byte         # 0040: call
        SLLI  x3, x3, 8             # 0044: 00819193
        OR    x4, x4, x3            # 0048: 00326233

        # Byte 2
        JAL   x6, read_byte         # 004C: call
        SLLI  x3, x3, 16            # 0050: 01019193
        OR    x4, x4, x3            # 0054: 00326233

        # Byte 3
        JAL   x6, read_byte         # 0058: call
        SLLI  x3, x3, 24            # 005C: 01819193
        OR    x4, x4, x3            # 0060: 00326233

        # --- Read N bytes into SDRAM ---
        LUI   x2, 0x20000           # 0064: 20000137    x2 = 0x2000_0000

recv_loop:
        BEQ   x4, x0, recv_done     # 0068: 00020663    if count==0, done
        JAL   x6, read_byte          # 006C: call
        SB    x3, 0(x2)             # 0070: 00310023    store byte to SDRAM
        ADDI  x2, x2, 1             # 0074: 00110113    ptr++
        ADDI  x4, x4, -1            # 0078: FFF20213    count--
        JAL   x0, recv_loop         # 007C: FEDFF06F    loop

recv_done:
        # --- Print "OK\n" ---
        ADDI  x3, x0, 0x4F          # 0080: 04F00193    'O'
        SW    x3, 0(x1)             # 0084: 0030A023
        ADDI  x3, x0, 0x4B          # 0088: 04B00193    'K'
        SW    x3, 0(x1)             # 008C: 0030A023
        ADDI  x3, x0, 0x0A          # 0090: 00A00193    '\n'
        SW    x3, 0(x1)             # 0094: 0030A023

        # --- Jump to SDRAM ---
        LUI   x2, 0x20000           # 0098: 20000137
        JALR  x0, x2, 0             # 009C: 000100E7

        # --- read_byte subroutine ---
        # Returns byte in x3. Uses x5 as temp. Return addr in x6.
read_byte:
        LW    x3, 4(x1)             # 00A0: 0040A183    read UART RX
        ANDI  x5, x3, 0x100         # 00A4: 1001F293    check valid bit
        BEQ   x5, x0, read_byte     # 00A8: FE028CE3    loop if not valid
        ANDI  x3, x3, 0xFF          # 00AC: 0FF1F193    mask data
        JALR  x0, x6, 0             # 00B0: 000300E7    return
```

- [ ] **Step 2: Hand-assemble into hex**

Create `sw/loader/boot.hex`. This is a hex file loaded by `$readmemh` — one 32-bit word per line, no address prefix.

I need to carefully encode each instruction. Let me do this properly using a Python script or by carefully computing each encoding.

IMPORTANT: This step requires very careful hand-assembly. Each instruction must be encoded according to the RV32I/M specification. The boot.hex file has one 32-bit hex word per line, starting at word address 0.

- [ ] **Step 3: Verify by running in the existing tb_top_sdram test**

Modify `sim/tb_top_sdram.v` to:
1. Load `sw/loader/boot.hex` into the boot ROM instead of the current 2-instruction stub
2. Simulate UART RX by feeding bytes into the uart_rx module (or by directly pre-loading SDRAM and testing that the jump-to-SDRAM path still works)

For a proper loader test, we need to simulate the serial line — feed bits at baud rate into `uart_rxd`. This is complex. A simpler first test: pre-load SDRAM directly (as we do now) and just verify the bootloader's jump-to-SDRAM still works with the new boot ROM code.

- [ ] **Step 4: Commit**

```bash
git add sw/loader/boot.S sw/loader/boot.hex
git commit -m "feat(loader): UART bootloader for boot ROM

Hand-assembled RV32IM bootloader: prints banner, waits for magic
byte 0xAA, reads 4-byte length, receives N bytes into SDRAM at
0x2000_0000, prints OK, jumps to SDRAM.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>"
```

---

## Task 4: Bootloader simulation test

**Files:**
- Create: `sim/tb_loader.v`

This test simulates the full loader flow:
1. Instantiate the full system (CPU + memory hierarchy + UART RX/TX)
2. Pre-load boot ROM with the bootloader hex
3. Simulate a serial transmitter feeding bytes into `uart_rxd`:
   - Magic byte `0xAA`
   - Length: 24 (6 instructions × 4 bytes, little-endian: `0x18, 0x00, 0x00, 0x00`)
   - 24 bytes of a simple program (ADDI x1,x0,42 / ADDI x10,x0,0 / ADDI x17,x0,93 / ECALL + NOPs)
4. Wait for CPU to halt (ECALL from the loaded program)
5. Check x1 = 42

The serial feed is done by a task that drives `uart_rxd` at baud rate:

```verilog
task send_byte(input [7:0] data);
    integer i;
begin
    uart_rxd = 0;                              // start bit
    repeat(CLKS_PER_BIT) @(posedge clk);
    for (i = 0; i < 8; i = i + 1) begin
        uart_rxd = data[i];                    // LSB first
        repeat(CLKS_PER_BIT) @(posedge clk);
    end
    uart_rxd = 1;                              // stop bit
    repeat(CLKS_PER_BIT) @(posedge clk);
end
endtask
```

This test takes a long time in simulation (115200 baud = ~87µs per byte × 29 bytes ≈ 2.5ms = 125K cycles). Set a generous timeout.

- [ ] **Step 1: Create the testbench**
- [ ] **Step 2: Add Makefile target**
- [ ] **Step 3: Run and verify**
- [ ] **Step 4: Commit**

---

## Task 5: Full regression

- [ ] **Step 1: Run all tests**

```bash
make sim                        # existing tests (must not break)
make sim_sdram_ctrl             # controller
make sim_arbiter                # arbiter
make sim_icache                 # I-cache
make sim_routers                # routers
make sim_integrated             # cache→SDRAM
make -C sim top_sdram           # full system
make -C sim loader              # new loader test
```

- [ ] **Step 2: Update CLAUDE.md**
- [ ] **Step 3: Commit**

---

## Plan complete

After this plan:
- UART RX module receives serial data
- Bootloader in boot ROM receives programs over UART and loads them into SDRAM
- Full simulation test proves the loader works end-to-end
- The iteration loop for software development is: edit code → cross-compile → push over UART → run

**Next steps (beyond Plan 4):**
- VGA controller (320×200 @ 70Hz, palette indexed)
- SNES controller input
- Cross-compile doomgeneric
- Run Doom!
