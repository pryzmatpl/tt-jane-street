// A simulation shim for the IHP standard-cell models.
//
// WHY THIS EXISTS
//
// The IHP cell models route every signal through a "delayed" copy:
//
//     wire delayed_D, delayed_RESET_B, delayed_CLK;
//     not (int_fwire_r, delayed_RESET_B);
//     buf (raw_X, int_fwire_IQ);
//     ihp_dff_r (int_fwire_IQ, power_aware_notifier, delayed_CLK, delayed_D, ...);
//
// The delayed copies are meant to be driven by the `specify` block's
// timing checks -- the `$setuphold`, `$recrem` and `$width` calls. Icarus
// Verilog does not implement those, and says so once per cell:
//
//     warning: timing checks are not supported and delayed signal
//              "delayed_CLK" will not be driven.
//
// So `delayed_D`, `delayed_RESET_B` and `delayed_CLK` are declared and
// NEVER DRIVEN, and an undriven wire is `x`.
//
// And `x` in these three places is fatal:
//
//   * `delayed_CLK` = x  -> the flip-flop never sees a clock edge, so it
//     never clocks.
//   * `delayed_RESET_B` = x -> `not (int_fwire_r, x)` = x, so the reset
//     input of the primitive is x, and per its truth table an x on `r`
//     leaves the output x.
//   * `delayed_D` = x  -> the data input is x.
//
// The result is that every register in the design is permanently `x`, and
// every output reads `x`. A gate-level run then fails at its FIRST check --
// the reset check expects `uo_out[1] == 0` and reads `x` -- which looks
// exactly like a design bug and is not one. The RTL run passes the same
// check with the same testbench.
//
// THE FIX
//
// Tie each delayed signal to its undelayed source, so the model behaves as
// a zero-delay simulation:
//
//     delayed_CLK      = CLK
//     delayed_RESET_B  = RESET_B
//     delayed_D        = D
//
// This is what a timing-annotation-free simulation should do, and it is
// what the models were written to allow: the `delayed_` names exist so
// that a simulator WITH timing support can substitute an annotated
// version. Without one, they are zero-delay pass-throughs.
//
// The `notifier` is the same problem: it is declared `reg notifier;` and
// fed to the flip-flop primitive as its `v` (clock-enable) input, and
// nothing drives it either. An `x` there means the flip-flop never
// clocks. It is tied to a constant 1, which is what a timing check would
// leave it as.
//
// HOW IT IS APPLIED
//
// The PDK is the foundry's and is NOT modified. The cell models are copied
// to a scratch directory and patched there, at compile time:
//
//     sed 's/^\(\s*\)reg notifier;$/\1reg notifier = 1'"'"'b1;/'
//     sed 's/^\(\s*\)wire delayed_\(.*\);$/\1wire delayed_\2 = \2;/'
//
// The compile step asserts that the patch matched, so a change in the
// cell models cannot silently turn this into a no-op.
//
// THE HONEST LIMIT
//
// This is a FUNCTIONAL gate-level simulation. It checks that the
// post-synthesis netlist computes the same function as the RTL, with the
// real cell models and the real primitives. It does NOT check timing:
// there are no delays and no SDF back-annotation.
//
// For timing, the flow's own STA is the authority, and it has run and
// passed (+9.37 ns setup, +0.333 ns hold at the typ corner). What this
// simulation adds is the thing STA cannot see: whether the synthesised
// netlist is FUNCTIONALLY the design.
