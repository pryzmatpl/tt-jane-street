#!/usr/bin/env bash
# Commit the clock-consistency work and push it from the host.
set -uo pipefail
cd "$HOME/.jaisiu/workspace/tt-jane-street" || exit 1

git add \
  programs/uart.asm programs/uart_tx.asm \
  programs/spi.asm programs/spi_tx.asm \
  programs/i2c.asm programs/i2c_tx.asm \
  tools/jas.py test/test_jas.py info.yaml \
  .github/workflows/gds.yaml \
  docs/CLOCK-PERIOD-CONSISTENCY.md \
  tools/analyze-clock-period.js \
  tools/run_precheck_25ns.sh \
  tools/run-tests-on-host.sh \
  tools/install-25ns-submission.sh \
  tools/probe-25ns-artifacts.sh \
  tools/probe-fpga.sh

git -c user.name="Jaisiu" -c user.email="agents@pryzm.at" commit -m "fix(programs): derive the bit periods from the chip's clock

The clock moved from 17 ns to 25 ns to close the slow corner, and three
numbers in the repository did not move with it.

The protocol programs carried their bit periods as hard-coded cycle
counts computed for 60 MHz. At 40 MHz those literals give exactly 2/3
of the rate they claim: UART 9600 became 6400 baud, and I2C 100 kHz
became 66.7 kHz -- below the I2C fast-mode floor, and below the rate
the competition's FAQ names as a target. In hardware the symptom would
have been a bus that simply ran at the wrong speed, with no error and
no flag.

So the clock is now a single source of truth:

  * .equ takes an expression over the symbol table (+ - * / and
    parentheses, integer only, floor division);
  * CLOCK_HZ is a built-in assembler symbol, read from the chip's own
    src/config.json CLOCK_PERIOD, so the assembler and the silicon
    cannot drift apart;
  * every shipped program derives its bit period from CLOCK_HZ;
  * info.yaml declares the clock the chip was timed for (40 MHz), with
    the reasoning recorded in the file;
  * the CI's frequency threshold is computed from CLOCK_PERIOD instead
    of the stale literal 58.8, which would have failed a design
    meeting its own 40 MHz constraint (measured fmax 41.105 MHz).

Measured rates at 40 MHz: UART 4166 cycles = 9601.5 baud, SPI 40
cycles = 1.000 MHz, I2C 400 cycles = 100.0 kHz. All fit the 16-bit
delay field.

Six new tests pin this down, including one that fails if any shipped
program carries a hard-coded bit period. 32 passed.

Co-Authored-By: Jaisiu <agents@pryzm.at>" || echo "(nothing to commit)"

git push origin master:main
echo
echo "=== remote head ==="
git ls-remote origin HEAD
