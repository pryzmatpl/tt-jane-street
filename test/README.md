# The tests

Three layers, each answering a different question.

| Layer | File | Needs | Answers |
|---|---|---|---|
| the instruction format | `run_tests.py` | nothing but Python | is the encoding what the silicon expects? |
| the RTL | `tb_jane_street.v` | `iverilog` | does the chip run a program? |
| the chip | `test.py` | `cocotb` | does a different program give a different waveform? |

The first layer is the one that matters most, because the errors it
catches are the ones that are most expensive in hardware: a delay
field that cannot hold a UART bit period, or a side-set mask that
cannot reach the upper pins, both produce a chip that works at one baud
rate and not another.

Run them:

```
python3 test/run_tests.py -v     # the assembler tests
make -C test test-rtl             # the RTL testbench
make -C test                      # both
```

`test/test.py` is the cocotb test the Tiny Tapeout CI runs.

The same tests are also available under pytest, because
`test/test_jas.py` holds them as plain `test_` functions:

```
python3 -m pytest test/test_jas.py -v
```

`run_tests.py` exists because the Tiny Tapeout CI does not install
pytest, and the assembler tests are the ones that must run everywhere.
