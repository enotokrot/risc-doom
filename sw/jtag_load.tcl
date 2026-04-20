# =============================================================================
#  jtag_load.tcl — Load a binary program into FPGA SDRAM via Virtual JTAG
#
#  Usage (from project root):
#    docker run --rm --platform linux/amd64 \
#      -v $(pwd):/work -w /work \
#      --privileged \
#      raetro/quartus:20.1 \
#      quartus_stp -t sw/jtag_load.tcl <binary_file>
#
#  Or on a machine with Quartus installed:
#    quartus_stp -t sw/jtag_load.tcl program.bin
#
#  Protocol: sends magic(0xAA) + 4-byte length + N data bytes
#            via Virtual JTAG shift-DR, one byte at a time
# =============================================================================

proc shift_byte {byte} {
    # Shift 8 bits into the Virtual JTAG DR, LSB first
    device_virtual_dr_shift -instance_index 0 \
        -length 8 \
        -dr_value [format %02X $byte] \
        -value_in_hex
}

# Get filename from command line
if {$argc < 1} {
    puts "Usage: quartus_stp -t jtag_load.tcl <binary_file>"
    exit 1
}
set filename [lindex $argv 0]

# Read binary file
set fp [open $filename rb]
set data [read $fp]
close $fp
set length [string length $data]

puts "=== JTAG Program Loader ==="
puts "  File: $filename"
puts "  Size: $length bytes"

# Open JTAG connection
if {[catch {open_device -hardware_name "USB-Blaster \[USB-*\]" -device_name "@1*"} err]} {
    # Try alternative naming
    if {[catch {open_device} err2]} {
        puts "Error: Cannot open JTAG device: $err2"
        puts "  Make sure the USB Blaster is connected and the FPGA is programmed."
        exit 1
    }
}

puts "  JTAG connected."
puts "  Sending magic byte..."

# Send magic byte
shift_byte 0xAA

# Send length (4 bytes, little-endian)
puts "  Sending length ($length bytes)..."
shift_byte [expr {$length & 0xFF}]
shift_byte [expr {($length >> 8) & 0xFF}]
shift_byte [expr {($length >> 16) & 0xFF}]
shift_byte [expr {($length >> 24) & 0xFF}]

# Send data bytes
puts "  Sending data..."
set progress 0
for {set i 0} {$i < $length} {incr i} {
    set byte [scan [string index $data $i] %c]
    shift_byte $byte

    # Progress update every 1 KB
    set new_progress [expr {$i * 100 / $length}]
    if {$new_progress != $progress && $new_progress % 10 == 0} {
        set progress $new_progress
        puts "    $progress% ($i / $length bytes)"
    }
}

puts "  100% ($length / $length bytes)"
puts "  Done! Program loaded into SDRAM."
puts "  CPU should jump to 0x2000_0000 now."

close_device
