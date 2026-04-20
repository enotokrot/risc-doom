// =============================================================================
//  jtag_bridge.v — JTAG-to-SDRAM loader via Virtual JTAG
//
//  Uses Intel's sld_virtual_jtag megafunction to receive data from the
//  USB Blaster and write it directly to SDRAM, bypassing the CPU.
//
//  Protocol (host → FPGA):
//    1. Shift in 8 bits at a time (one byte) in DR mode
//    2. Each byte is accumulated into a buffer
//    3. After the header (magic + length), bytes are written to SDRAM
//       starting at 0x2000_0000
//    4. When all bytes received, assert jtag_done (triggers CPU jump)
//
//  Same protocol as UART bootloader:
//    Magic: 0xAA
//    Length: 4 bytes little-endian
//    Data: N bytes
//
//  Interface to top.v:
//    - Directly writes to a byte buffer
//    - top.v drains the buffer into SDRAM via the D-port
// =============================================================================
`timescale 1ns/1ps

module jtag_bridge (
    input  wire        clk,
    input  wire        rst_n,

    // Output: byte stream to be written to SDRAM
    output reg  [7:0]  out_byte,
    output reg         out_valid,    // 1-cycle pulse when new byte available
    input  wire        out_ready,    // downstream consumed the byte

    // Status
    output reg         loading,      // 1 while receiving data
    output reg         done          // 1 when all bytes received
);

    // =========================================================================
    //  Virtual JTAG instance
    // =========================================================================
    wire tck;
    wire tdi;
    reg  tdo;
    wire virtual_state_cdr;   // Capture-DR
    wire virtual_state_sdr;   // Shift-DR
    wire virtual_state_udr;   // Update-DR
    wire virtual_state_e1dr;  // Exit1-DR

    sld_virtual_jtag #(
        .sld_auto_instance_index ("YES"),
        .sld_instance_index      (0),
        .sld_ir_width            (1),
        .sld_sim_n_scan          (0),
        .sld_sim_total_length    (0)
    ) u_vjtag (
        .tck                (tck),
        .tdi                (tdi),
        .tdo                (tdo),
        .virtual_state_cdr  (virtual_state_cdr),
        .virtual_state_sdr  (virtual_state_sdr),
        .virtual_state_udr  (virtual_state_udr),
        .virtual_state_e1dr (virtual_state_e1dr),
        // Unused
        .ir_in              (),
        .ir_out             (1'b0),
        .virtual_state_cir  (),
        .virtual_state_pdr  (),
        .virtual_state_uir  (),
        .virtual_state_e2dr ()
    );

    // =========================================================================
    //  Shift register — accumulate 8 bits from JTAG
    // =========================================================================
    reg [7:0] shift_reg;
    reg [2:0] bit_cnt;

    // TDO: loop back for chain (required but we don't use IR)
    always @(posedge tck) begin
        tdo <= shift_reg[0];
    end

    // Shift in data bits
    always @(posedge tck) begin
        if (virtual_state_cdr) begin
            bit_cnt <= 3'd0;
        end else if (virtual_state_sdr) begin
            shift_reg <= {tdi, shift_reg[7:1]};
            bit_cnt   <= bit_cnt + 3'd1;
        end
    end

    // =========================================================================
    //  Byte output — cross from TCK domain to CLK domain
    // =========================================================================
    // When Update-DR fires after 8 bits shifted, we have a complete byte
    reg       byte_pending_tck;  // in TCK domain
    reg [7:0] byte_data_tck;

    always @(posedge tck) begin
        if (virtual_state_udr) begin
            byte_data_tck    <= shift_reg;
            byte_pending_tck <= 1'b1;
        end else begin
            byte_pending_tck <= 1'b0;
        end
    end

    // Double-flop synchronizer: TCK → CLK
    reg sync1, sync2, sync3;
    reg [7:0] sync_data;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sync1 <= 0; sync2 <= 0; sync3 <= 0;
            out_valid <= 0;
            out_byte  <= 8'd0;
        end else begin
            sync1 <= byte_pending_tck;
            sync2 <= sync1;
            sync3 <= sync2;

            // Rising edge of sync2 = new byte arrived
            if (sync2 && !sync3) begin
                out_byte  <= byte_data_tck;
                out_valid <= 1'b1;
            end else begin
                out_valid <= 1'b0;
            end
        end
    end

    // =========================================================================
    //  Protocol state machine (in CLK domain)
    //  Same as UART bootloader: wait magic 0xAA, read 4-byte length, then N bytes
    // =========================================================================
    localparam S_WAIT_MAGIC = 3'd0;
    localparam S_LEN0       = 3'd1;
    localparam S_LEN1       = 3'd2;
    localparam S_LEN2       = 3'd3;
    localparam S_LEN3       = 3'd4;
    localparam S_DATA       = 3'd5;
    localparam S_DONE       = 3'd6;

    reg [2:0]  state;
    reg [31:0] byte_count;
    reg [31:0] bytes_received;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= S_WAIT_MAGIC;
            loading        <= 1'b0;
            done           <= 1'b0;
            byte_count     <= 32'd0;
            bytes_received <= 32'd0;
        end else if (out_valid) begin
            case (state)
                S_WAIT_MAGIC: begin
                    if (out_byte == 8'hAA) begin
                        state   <= S_LEN0;
                        loading <= 1'b1;
                    end
                end
                S_LEN0: begin
                    byte_count[7:0] <= out_byte;
                    state <= S_LEN1;
                end
                S_LEN1: begin
                    byte_count[15:8] <= out_byte;
                    state <= S_LEN2;
                end
                S_LEN2: begin
                    byte_count[23:16] <= out_byte;
                    state <= S_LEN3;
                end
                S_LEN3: begin
                    byte_count[31:24] <= out_byte;
                    state <= S_DATA;
                    bytes_received <= 32'd0;
                end
                S_DATA: begin
                    bytes_received <= bytes_received + 32'd1;
                    if (bytes_received + 1 >= byte_count) begin
                        state   <= S_DONE;
                        loading <= 1'b0;
                        done    <= 1'b1;
                    end
                end
                S_DONE: begin
                    // Stay done
                end
            endcase
        end
    end

endmodule
