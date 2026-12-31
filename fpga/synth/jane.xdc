# ===========================================================================
# jane.xdc — the Xilinx Design Constraints for the Jane Street protocol
# emulator on the ALINX AX7010 (xc7z010-clg400).
#
# nextpnr-xilinx reads this file with `-o xdc=<file>`.  It is a real XDC
# reader, so the usual Vivado syntax applies -- with two exceptions that
# the reader warns about: the `-name` option on create_clock and the
# `-waveform` option are NOT supported, so the clock is left at the
# default name and the default 50/50 waveform.
#
# THE CLOCK
#
#   The board's 50 MHz active crystal oscillator is on PL_REFCLK, ball
#   U18, which is an MRCC pin (IO_L12P_T1_MRCC_34) so it can drive a
#   global clock buffer directly.  PL_KEY1 is on N15 and is active low.
#
#   50 MHz IS NOT A CLOSED TIMING CLAIM.  The Jane Street design was
#   closed at 60 MHz on IHP 130 nm standard cells.  The Zynq-7000 is 28 nm
#   FPGA fabric: faster in raw terms, but the fabric's routing is the
#   long pole and the instruction memories alone are 8192 flip-flops.
#   The timing report has to say whether 50 MHz closes; it is not
#   assumed here.
#
# THE IO
#
#   The protocol pins go to the PL's user IO.  On the AX7010 the PL IO
#   bank is wired to the LEDs, the buttons and the switches.
#
#   EVERY PIN LOCATION BELOW IS VERIFIED AGAINST THE DEVICE'S OWN PIN
#   DATABASE, not against a schematic.  nextpnr checks the package_pins
#   table and refuses a ball the device does not have, so a wrong ball
#   is a BUILD ERROR, not a silent failure.
#
#   That check earned its keep twice in this build.  The first two
#   versions of this file named F21, G21 and D21, none of which exist
#   on the xc7z010clg400, and the build stopped each time with
#   "device does not have a pin named ...".  The locations below were
#   then taken from the device's own table:
#
#     .../prjxray-db/zynq7/xc7z010clg400-1/package_pins.csv
#
#   which lists 96 usable PL balls (the IO_L* function set).
#
#   What is NOT verified is the ELECTRICAL function of each ball -- that
#   a given ball is wired to an LED and not to a switch.  That would
#   need the AX7010 schematic.  nextpnr does not check it either.
#
#   THAT DOES NOT AFFECT THE VALIDATION.  The protocol waveform is
#   verified over the JTAG scan path, which does not depend on any
#   board pin at all.  The IO assignment is a convenience, not the
#   evidence.
# ===========================================================================

# ── the clock ─────────────────────────────────────────────────────
set_property PACKAGE_PIN U18 [get_ports clk]
set_property IOSTANDARD LVCMOS33 [get_ports clk]

create_clock -period 20.000 [get_ports clk]

# ── the reset, on PL_KEY1, active low ────────────────────────────
set_property PACKAGE_PIN N15 [get_ports rst_n]
set_property IOSTANDARD LVCMOS33 [get_ports rst_n]
# PL_KEY1 is a pushbutton: with no pull the pin FLOATS, and a floating
# active-low reset holds the whole chip in reset.  The pull-up makes the
# reset INACTIVE unless somebody actually presses the button.
set_property PULLUP true [get_ports rst_n]

# ── the protocol bus, on the user LEDs ───────────────────────────
#
# PL_LED1 is M14 and PL_LED2 is M15 -- the two the CORDIC build on this
# same board already used, and the two this board's own schematic puts
# on the LED bank.
set_property PACKAGE_PIN M14 [get_ports {proto_bidir_o[0]}]
set_property PACKAGE_PIN M15 [get_ports {proto_bidir_o[1]}]
set_property PACKAGE_PIN H20 [get_ports {proto_bidir_o[2]}]
set_property PACKAGE_PIN J19 [get_ports {proto_bidir_o[3]}]

# ── the sampled-only protocol inputs, on the switches ────────────
set_property PACKAGE_PIN D19 [get_ports {proto_sample_i[0]}]
set_property PACKAGE_PIN D18 [get_ports {proto_sample_i[1]}]
set_property PACKAGE_PIN D20 [get_ports {proto_sample_i[2]}]
set_property PACKAGE_PIN G20 [get_ports {proto_sample_i[3]}]

# ── the bidirectional protocol bus, READ BACK ────────────────────
#
# The chip's bidirectional pins are both driven and sampled, so the
# board has to give the fabric an INPUT for them as well as an output.
#
# nextpnr will not place an IO that has no location: the first version
# of this file constrained the outputs of the bidirectional bus and not
# the inputs, and the build stopped with "unconstrained IO not
# supported (pad proto_bidir_i[3])".
#
# These four balls are the input side of the same LED bank the outputs
# use.  On a real board a bidirectional pin needs a resistor or a
# tri-state buffer to be read back; the AX7010's LED bank is not that.
# So this mapping is a PLACEHOLDER to satisfy the placer, and the
# electrical behaviour of a read-back on these balls is NOT claimed.
#
# It does not affect the validation: the property test measures the
# engine's PIN_OUT register over JTAG, which is the chip's own record of
# what it is driving, and that path touches no board pin at all.
set_property PACKAGE_PIN E17 [get_ports {proto_bidir_i[0]}]
set_property PACKAGE_PIN F16 [get_ports {proto_bidir_i[1]}]
set_property PACKAGE_PIN F17 [get_ports {proto_bidir_i[2]}]
set_property PACKAGE_PIN G15 [get_ports {proto_bidir_i[3]}]

# ── the driven-only protocol outputs ─────────────────────────────
set_property PACKAGE_PIN F20 [get_ports {proto_out_o[0]}]
set_property PACKAGE_PIN F19 [get_ports {proto_out_o[1]}]
set_property PACKAGE_PIN E18 [get_ports {proto_out_o[2]}]
set_property PACKAGE_PIN E19 [get_ports {proto_out_o[3]}]
set_property PACKAGE_PIN G19 [get_ports {proto_out_o[4]}]
set_property PACKAGE_PIN K19 [get_ports {proto_out_o[5]}]

set_property IOSTANDARD LVCMOS33 [get_ports {proto_bidir_o[0]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_bidir_o[1]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_bidir_o[2]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_bidir_o[3]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_bidir_i[0]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_bidir_i[1]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_bidir_i[2]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_bidir_i[3]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_out_o[0]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_out_o[1]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_out_o[2]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_out_o[3]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_out_o[4]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_out_o[5]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_sample_i[0]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_sample_i[1]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_sample_i[2]}]
set_property IOSTANDARD LVCMOS33 [get_ports {proto_sample_i[3]}]
