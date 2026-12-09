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

.PHONY: all test test-jas test-rtl test-cocotb programs images clean

all: test

test: test-jas test-rtl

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

# ── the cocotb test ────────────────────────────────────────────────
#
# This is the test the Tiny Tapeout CI runs: the chip is driven
# through the HOST BUS exactly the way a program loader would drive
# it, so it exercises the whole path -- the host bus, the register
# window, the engine, and the pins.

test-cocotb:
	@if python3 -c "import cocotb" 2>/dev/null; then \
	    cd $(ROOT)/test && \
	    $(MAKE) -f $(COCOTB_MAKEFILES)/Makefile.sim \
	        SIM=icarus TOPLEVEL_LANG=verilog \
	        VERILOG_SOURCES="$(ROOT)/src/project.sv $(ROOT)/src/pio.sv $(ROOT)/test/tb_jane_street.v" \
	        TOPLEVEL=tb_jane_street MODULE=test \
	        COMPILE_ARGS="-g2012" \
	        export PYTHONPATH=$(ROOT)/test:$$PYTHONPATH && \
	        $(MAKE) -f $(COCOTB_MAKEFILES)/Makefile.sim \
	            SIM=icarus TOPLEVEL_LANG=verilog \
	            VERILOG_SOURCES="$(ROOT)/src/project.sv $(ROOT)/src/pio.sv $(ROOT)/test/tb_jane_street.v" \
	            TOPLEVEL=tb_jane_street MODULE=test \
	            COMPILE_ARGS="-g2012" && \
	    python3 -m cocotb_tools.check_results results.xml; \
	else \
	    echo "SKIP  the cocotb test (no cocotb on this machine)"; \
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
