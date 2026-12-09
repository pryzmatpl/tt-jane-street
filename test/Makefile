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

.PHONY: all test test-jas test-rtl programs clean

all: test

test: test-jas test-rtl

# ── the assembler tests ─────────────────────────────────────────────
#
# No simulator needed, so these always run.

test-jas:
	$(PYTHON) -m pytest test/test_jas.py -v

# ── the RTL testbench ───────────────────────────────────────────────
#
# Needs iverilog. If it is not installed the test SKIPS rather than
# fails, because the CI that matters for the tapeout runs the cocotb
# test in the TT flow's own container, where the simulator is present.

test-rtl:
	@if command -v $(IVERILOG) >/dev/null 2>&1; then \
	    $(IVERILOG) -g2012 -o /tmp/tb_jane_street.vvp \
	        src/project.v src/pio.v test/tb_jane_street.v && \
	    $(VVP) /tmp/tb_jane_street.vvp; \
	else \
	    echo "SKIP  the RTL testbench (no $(IVERILOG) on this machine)"; \
	fi

# ── the example programs ───────────────────────────────────────────
#
# Assemble every example program, so a broken example is a failed
# build rather than a surprise.

programs:
	@for p in programs/*.asm; do \
	    echo "jas $$p"; \
	    $(PYTHON) tools/jas.py $$p -o /tmp/$$(basename $$p .asm).hex; \
	done

clean:
	rm -f /tmp/tb_jane_street.vvp
