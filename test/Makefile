# The test harness
#
# The tests run in three layers, and each one answers a different
# question:
#
#   1. The ASSEMBLER tests (test/test_jas.py) check that a program
#      assembles to the words the instruction format says it should.
#      These need no simulator, so they run everywhere.
#
#   2. The RTL testbench (test/tb_jane_street.v) checks that the chip
#      runs a program and produces the wire waveform that program
#      describes.
#
#   3. The TT template's own test (test/test.py) is the cocotb test
#      that the Tiny Tapeout flow runs in CI.

PYTHON ?= python3
IVERILOG ?= iverilog
VVP ?= vvp

# Paths are relative to the REPO ROOT, not to this directory, so that
# `make -C test` works as well as `make -f test/Makefile`.
ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/..)

.PHONY: all test test-jas test-rtl test-cocotb test-asm-rtl programs images clean

# The cocotb testbench, and the GATE-LEVEL variant of it.
#
# The Tiny Tapeout CI's gl_test job does this:
#
#   cp tt_submission/*.v test/gate_level_netlist.v
#   cd test
#   make clean
#   GATES=yes make
#
# So `GATES=yes` has to mean: link the GATE-LEVEL NETLIST instead of
# the RTL, and run the same testbench against it.
#
# It is the same testbench deliberately. A gate-level run that checks
# a different property than the RTL run says nothing about the RTL.
# The cocotb testbench instantiates `tt_um_jane_street`, and the
# netlist provides a module by that name -- so the ONLY thing that
# changes is which implementation gets linked.
#
# The cell models have to be patched first, the same way the
# gate-level script patches them: the models declare `delayed_`
# signals and a `notifier` that the specify block's timing checks are
# supposed to drive, and an unsimulated model leaves every register X.
#
# The netlist is the one the CI downloads; test/gate_level_netlist.v is
# where it puts it. A local run can point GL_NETLIST at any netlist.

GATE_NETLIST ?= $(ROOT)/test/gate_level_netlist.v
PDK_ROOT ?= /home/runner/pdk

# The cell models for the gate-level run.
GL_CELLMODELS := $(PDK_ROOT)/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_stdcell.v
GL_PRIMITIVES := $(PDK_ROOT)/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_udp.v
GL_PATCHED ?= /tmp/gl-cellmodels

.PHONY: all test test-jas test-rtl test-cocotb test-cocotb-gates test-asm-rtl \
        programs images clean gate-cellmodels gate-verilog-sources

all: test

# The cocotb test is part of `all`, because it is the test the CI runs
# and the one that produces results.xml. Leaving it out of the default
# target meant `make` succeeded, the workflow then failed looking for
# results.xml, and the real cocotb test never ran anywhere.
#
# `GATES=yes make` is what the CI's gl_test job runs. It has to select
# the GATE-LEVEL netlist instead of the RTL, and it has to run the
# SAME testbench against it -- a gate-level run that checks a different
# property than the RTL run says nothing about the RTL.
#
# The gate-level job does not want the assembler tests or the
# configuration guards: they do not depend on the netlist, and the
# guards read the PDK, which the gl_test job installs at its own path.
# So the target is just the gate-level cocotb test.
ifeq ($(GATES),yes)
test: test-cocotb-gates
else
test: test-jas test-rtl test-cocotb test-flow-config test-asm-rtl test-protocols
endif

# ── the assembler tests ─────────────────────────────────────────────
#
# No simulator needed, so these always run.

test-jas:
	cd $(ROOT) && $(PYTHON) -m pytest test/test_jas.py -v

# ── the RTL testbench ───────────────────────────────────────────────
#
# Needs iverilog. If it is not installed the test SKIPS rather than
# fails, because the CI that matters for the tapeout runs the cocotb
# test in the TT flow's own container, where the simulator is present.

test-rtl:
	@if command -v $(IVERILOG) >/dev/null 2>&1; then \
	    $(IVERILOG) -g2012 -o /tmp/tb_jane_street.vvp \
	        $(ROOT)/src/project.sv $(ROOT)/src/pio.sv \
	        $(ROOT)/test/tb_jane_street.v && \
	    $(VVP) /tmp/tb_jane_street.vvp; \
	else \
	    echo "SKIP  the RTL testbench (no $(IVERILOG) on this machine)"; \
	fi

# ── the protocol tests ──────────────────────────────────────────────
#
# These are the tests that ask whether a PROGRAM speaks its protocol.
#
# The assembler tests check that a program assembles to the words the
# instruction format says it should.  The cocotb test checks that the
# chip RUNS a program.  Neither of them checks that the program means
# anything: a UART program that shifts the wrong way still assembles,
# still runs, and still produces a waveform -- a waveform that no
# receiver can decode.
#
# So these tests decode the wire with a receiver written from the
# protocol specification, and check the bytes that come out.  They are
# what caught the UART program that transmitted one bit eight times.
#
# They need no simulator, so they run everywhere.

test-protocols:
	@$(PYTHON) $(ROOT)/test/test_protocols.py
	@$(PYTHON) $(ROOT)/test/test_protocol_examples.py
	@$(PYTHON) $(ROOT)/tools/check_engine_capabilities.py

# ── the assembler against the RTL ────────────────────────────────────
#
# The instruction word is a CONTRACT between the assembler and the
# silicon. If the assembler packs the delay in the wrong bits, the chip
# runs a program that means something else -- and the symptom is a
# protocol that works at one baud rate and not another, which is the
# kind of bug that reaches silicon.
#
# This reads the RTL's own field extraction and the assembler's own
# encoder and compares them. It needs no simulator.

test-asm-rtl:
	@$(PYTHON) $(ROOT)/tools/check_asm_rtl.py

# ── the flow configuration ──────────────────────────────────────────
#
# The RT_MAX_LAYER setting in src/config.json is silently overwritten by
# tt-support-tools when it builds src/user_config.json, because
# override_config() applies the user config last. The CI pins a
# tt-support-tools commit that sets TopMetal1 for ihp-sg13cmos5l; these
# two checks make sure that pin still means what it is supposed to mean.
#
# The merge check needs a tt-support-tools checkout. If there is none
# it says so and passes -- it is a guard, not a dependency.

TOOLS_REF ?= /tmp/tt-support-tools

# The PDK root, for the check that computes the precheck's power-pin
# geometry rule from the PDK's own site dimensions. On the CI runner the
# PDK is at /home/runner/pdk; locally it is wherever the cache is.
PDK_ROOT ?= /home/runner/pdk

test-flow-config:
	@$(PYTHON) $(ROOT)/tools/check_tools_ref.py
	@$(PYTHON) $(ROOT)/tools/check_pinned_actions.py
	@$(PYTHON) $(ROOT)/tools/fix_makefile_dollars.py --check
	@if [ -f "$(TOOLS_REF)/tech.py" ]; then \
	    $(PYTHON) $(ROOT)/tools/check_config_merge.py --tools "$(TOOLS_REF)"; \
	else \
	    echo "SKIP  the merge check (no tt-support-tools at $(TOOLS_REF))"; \
	fi
	@$(PYTHON) $(ROOT)/tools/check_power_pins.py --pdk-root "$(PDK_ROOT)" || \
	    (echo "FAIL  the power pins do not clear the precheck's 10 um die-edge rule"; exit 1)

# ── the cocotb test ────────────────────────────────────────────────
#
# This is the test the Tiny Tapeout CI runs: the chip is driven
# through the HOST BUS exactly the way a program loader would drive
# it, so it exercises the whole path -- the host bus, the register
# window, the engine, and the pins.

# THE COCOTB TESTBENCH IS tb_cocotb.v, AND ITS MODULE IS
# tt_um_jane_street_cocotb.
#
# This target used to point at tb_jane_street -- the VERILOG testbench,
# which is a plain simulation with $display calls, not a cocotb one.
# Running it under cocotb produced a results.xml in which four of the
# five tests FAILED, and the failure looked like a chip fault rather
# than a wiring mistake, because the Verilog testbench's own output
# appeared underneath saying PASS.
#
# The two are genuinely different testbenches and they test different
# things: tb_jane_street.v drives the chip and checks the waveform it
# produces; tb_cocotb.v drives the chip THROUGH THE HOST BUS the way a
# program loader would, and checks the pins. Only the second one
# exercises the host bus, the register window and the nibble capture.
#
# The Makefile.sim path comes from cocotb itself. It is not guessed:
#
#   $(PYTHON) -c "import cocotb, os; \
#       print(os.path.join(os.path.dirname(cocotb.__file__), \
#                          'share', 'makefiles'))"
#
test-cocotb:
	@if python3 -c "import cocotb" 2>/dev/null; then \
	    cd $(ROOT)/test && \
	    CM=$$($(PYTHON) $(ROOT)/test/cocotb_makefiles.py) && \
	    export PYTHONPATH=$(ROOT)/test:$$PYTHONPATH && \
	    rm -rf sim_build results.xml && \
	    $(MAKE) -f $$CM/Makefile.sim \
	        SIM=icarus TOPLEVEL_LANG=verilog \
	        VERILOG_SOURCES="$(ROOT)/src/project.sv $(ROOT)/src/pio.sv $(ROOT)/test/tb_cocotb.v" \
	        TOPLEVEL=tt_um_jane_street_cocotb MODULE=test \
	        COMPILE_ARGS="-g2012" && \
	    $(PYTHON) $(ROOT)/test/check_results.py results.xml; \
	else \
	    echo "SKIP  the cocotb test (no cocotb on this machine)"; \
	fi

# ── the gate-level cocotb test ─────────────────────────────────────
#
# THIS IS WHAT THE CI's gl_test JOB RUNS.
#
# The gl_test action copies the gate-level netlist to
# test/gate_level_netlist.v and then runs `GATES=yes make` in test/.
# So the Makefile has to understand GATES=yes, and before this it did
# not: the CI's gl_test job would have run the RTL simulation and
# called it a gate-level test, which is worse than not running it.
#
# The three pieces:
#
#   1. the patched cell models, because the models' delayed_ signals
#      and notifier are driven by the specify block's timing checks,
#      and an unsimulated model leaves every register X;
#   2. the netlist, in place of the RTL;
#   3. the SAME testbench, because a gate-level run that checks a
#      different property says nothing about the RTL.
#
# The netlist provides a module named tt_um_jane_street, which is what
# the testbench instantiates, so nothing else has to change.

gate-cellmodels:
	@if [ ! -f "$(GL_CELLMODELS)" ]; then \
	    echo "SKIP  the gate-level test (no cell models at $(GL_CELLMODELS))"; \
	    exit 0; \
	fi; \
	rm -rf "$(GL_PATCHED)" && mkdir -p "$(GL_PATCHED)" && \
	$(PYTHON) $(ROOT)/test/patch_cell_models_for_sim.py \
	    --in "$(GL_CELLMODELS)" --out "$(GL_PATCHED)/cells.v"

# The Verilog sources for the simulation: the netlist and the cell
# models instead of the RTL, or the RTL when GATES is not set.
#
# The primitive models come FIRST: the standard cells instantiate
# PRIMITIVES -- ihp_dff_r, ihp_mux2, ihp_latch -- and those are
# defined in a separate file. Without it, elaboration fails with
# ~16,000 "Unknown module type" errors, one per primitive instance.
#
# This is a make VARIABLE holding a shell command rather than a
# target, because the value has to be captured and passed to the
# simulation as ONE argument -- and a target's recipe is a separate
# shell from the one that runs the simulation.
GL_SOURCES = sh -c 'if [ "$(GATES)" = "yes" ]; then \
        if [ ! -f "$(GATE_NETLIST)" ]; then \
            echo "FAIL  no gate-level netlist at $(GATE_NETLIST)" >&2; \
            echo "      The CI gl_test job copies it there; locally, set" >&2; \
            echo "      GL_NETLIST to point at one." >&2; \
            exit 1; \
        fi; \
        echo "$(GL_PRIMITIVES) $(GL_PATCHED)/cells.v $(GATE_NETLIST) $(ROOT)/test/tb_cocotb.v"; \
    else \
        echo "$(ROOT)/src/project.sv $(ROOT)/src/pio.sv $(ROOT)/test/tb_cocotb.v"; \
    fi'

test-cocotb-gates: gate-cellmodels
	@if python3 -c "import cocotb" 2>/dev/null; then \
	    cd $(ROOT)/test && \
	    CM=$$($(PYTHON) $(ROOT)/test/cocotb_makefiles.py) && \
	    export PYTHONPATH=$(ROOT)/test:$$PYTHONPATH && \
	    rm -rf sim_build results.xml && \
	    SRC=$$($(GL_SOURCES)) && \
	    $(MAKE) -f $$CM/Makefile.sim \
	        SIM=icarus TOPLEVEL_LANG=verilog \
	        VERILOG_SOURCES="$$SRC" \
	        TOPLEVEL=tt_um_jane_street_cocotb MODULE=test \
	        COMPILE_ARGS="-g2012 -DUSE_POWER_PINS" && \
	    $(PYTHON) $(ROOT)/test/check_results.py results.xml; \
	else \
	    echo "SKIP  the gate-level cocotb test (no cocotb on this machine)"; \
	fi

# ── the chip pictures ──────────────────────────────────────────────
#
# Render the figures in docs/img/ from the streamed-out GDS. The GDS is
# a release asset and is not in the repository, so this points at it.
#
#   make images GDS=/path/to/tt_um_jane_street.gds

images:
	@if [ ! -f "$(GDS)" ]; then \
	    echo "SKIP  the chip pictures (set GDS=/path/to/tt_um_jane_street.gds)"; \
	else \
	    $(PYTHON) $(ROOT)/tools/make_images.py "$(GDS)" $(ROOT)/docs/img; \
	fi

# ── the example programs ───────────────────────────────────────────
#
# Assemble every example program, so a broken example is a failed
# build rather than a surprise.

programs:
	@for p in $(ROOT)/programs/*.asm; do \
	    echo "jas $p"; \
	    $(PYTHON) $(ROOT)/tools/jas.py $p -o /tmp/$(basename $p .asm).hex; \
	done

clean:
	rm -f /tmp/tb_jane_street.vvp
