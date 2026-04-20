#!/usr/bin/env python3
"""
load_program.py — Load a program onto the FPGA via re-synthesis

Since JTAG Virtual JTAG requires host-side Quartus tools (not available on macOS),
this script takes the "bake into bitstream" approach:
  1. Reads a binary file
  2. Generates a Verilog ROM case statement
  3. Patches bram_rom_4k.v
  4. Runs Quartus synthesis via Docker
  5. Programs the FPGA via openFPGALoader

Usage:
    ./sw/load_program.py program.bin

The program will be placed at SDRAM address 0x2000_0000. The boot ROM contains
a small loader stub that copies the program to SDRAM and jumps to it.

Actually — with the LUT-based ROM approach, we can put programs up to ~256
instructions (1 KB) directly in the ROM, running from 0x0000_0000. For larger
programs, the ROM holds a "jump to SDRAM" stub and the SDRAM must be initialized
separately (future: JTAG bridge or UART).

For now: programs up to 256 words (1 KB) run directly from ROM.
"""

import sys
import struct
import subprocess
import os

def binary_to_case_statements(bin_path, max_words=256):
    """Convert a binary file to Verilog case statements."""
    with open(bin_path, 'rb') as f:
        data = f.read()

    words = []
    for i in range(0, len(data), 4):
        chunk = data[i:i+4]
        if len(chunk) < 4:
            chunk = chunk + b'\x00' * (4 - len(chunk))
        word = struct.unpack('<I', chunk)[0]
        words.append(word)

    if len(words) > max_words:
        print(f"WARNING: Program is {len(words)} words, truncating to {max_words}")
        words = words[:max_words]

    lines = []
    for i, word in enumerate(words):
        lines.append(f"            10'd{i}: rdata = 32'h{word:08X};")

    return lines, len(words)

def patch_rom(case_lines):
    """Patch bram_rom_4k.v with new ROM contents."""
    rom_path = "rtl/memory/bram_rom_4k.v"

    new_content = """`timescale 1ns/1ps

module bram_rom_4k #(
    parameter INIT_FILE = ""
) (
    input  wire        clk,
    input  wire [9:0]  addr,
    output reg  [31:0] rdata
);

`ifdef SIMULATION
    reg [31:0] mem [0:1023];
    initial begin
        integer i;
        for (i = 0; i < 1024; i = i + 1) mem[i] = 32'h0000_0013;
        if (INIT_FILE != "") $readmemh(INIT_FILE, mem);
    end
    always @(posedge clk) rdata <= mem[addr];
`else
    always @(*) begin
        case (addr)
"""
    new_content += "\n".join(case_lines)
    new_content += """
            default: rdata = 32'h0000_0013;
        endcase
    end
`endif

endmodule
"""
    with open(rom_path, 'w') as f:
        f.write(new_content)
    print(f"  Patched {rom_path}")

def synthesize():
    """Run Quartus synthesis via Docker."""
    print("  Running synthesis (~50s)...")
    result = subprocess.run(
        ["./syn.sh"],
        capture_output=True, text=True, timeout=300
    )
    if "was successful" in result.stdout and "Error:" not in result.stdout.split("was successful")[0]:
        print("  Synthesis OK")
        return True
    else:
        print("  Synthesis FAILED:")
        for line in result.stdout.split('\n'):
            if 'Error' in line:
                print(f"    {line}")
        return False

def convert_rbf():
    """Convert SOF to RBF."""
    result = subprocess.run([
        "docker", "run", "--rm", "--platform", "linux/amd64",
        "-v", f"{os.getcwd()}:/work", "-w", "/work/quartus",
        "raetro/quartus:20.1",
        "quartus_cpf", "-c", "output_files/risc_doom.sof", "output_files/risc_doom.rbf"
    ], capture_output=True, text=True, timeout=60)
    return "was successful" in result.stdout

def program_fpga():
    """Program via openFPGALoader."""
    print("  Programming FPGA...")
    result = subprocess.run([
        "openFPGALoader", "--cable", "usb-blaster",
        "quartus/output_files/risc_doom.rbf"
    ], capture_output=True, text=True, timeout=30)
    if "Done" in result.stdout:
        print("  Done!")
        return True
    else:
        print(f"  Programming failed: {result.stdout} {result.stderr}")
        return False

def main():
    if len(sys.argv) < 2:
        print("Usage: ./sw/load_program.py <program.bin>")
        print("       ./sw/load_program.py <program.hex>  (text hex, one word per line)")
        sys.exit(1)

    bin_path = sys.argv[1]
    print(f"=== Loading {bin_path} onto FPGA ===")

    # Detect format
    if bin_path.endswith('.hex'):
        # Text hex format (one 32-bit hex word per line)
        with open(bin_path) as f:
            words = [int(line.strip(), 16) for line in f if line.strip()]
        case_lines = [f"            10'd{i}: rdata = 32'h{w:08X};" for i, w in enumerate(words)]
        num_words = len(words)
    else:
        # Binary format
        case_lines, num_words = binary_to_case_statements(bin_path)

    print(f"  Program: {num_words} words ({num_words * 4} bytes)")

    # Patch ROM
    patch_rom(case_lines)

    # Synthesize
    if not synthesize():
        sys.exit(1)

    # Convert
    convert_rbf()

    # Program
    if not program_fpga():
        sys.exit(1)

    print(f"\n=== {bin_path} is now running on the FPGA ===")

if __name__ == "__main__":
    main()
