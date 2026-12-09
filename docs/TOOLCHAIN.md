# Toolchain notes

Everything here was needed to get the design from "synthesises and places" to
"routed, DRC-clean, GDS streamed out" on the Tiny Tapeout IHP sg13cmos5l
target. Both items are reproducible from the committed sources; neither is a
modification to the RTL or the flow configuration.

## 1. Magic: 8.3.526 → 8.3.711

### Why

The image `ghcr.io/tinytapeout/openlane2:ihp-v3.0.0.dev23` ships Magic
8.3.526. The IHP PDK techfile `ihp-sg13cmos5l.tech` declares:

```
magic version 8.3.657 is required
```

Consequences of running the shipped Magic:

* the techfile fails to load,
* no standard cell GDS is registered,
* every one of the 95,381 placed instances reports
  `Cell <name> couldn't be read`,
* **no GDS is produced at all**.

### Fix

Build a current Magic from source and stream out with it. Magic 8.3.711
satisfies the techfile requirement.

The stream-out step is step 57 of the flow. `PRIMARY_GDSII_STREAMOUT_TOOL` is
already `klayout` in the PDK config, but the flow ran Magic first because of
step ordering — so the Magic version has to be fixed rather than skipped.

> **Note.** Magic's *LVS* path additionally needs `tclmagic.so`, which fails to
> load in this container because of a `libGLU` / `libXmu` dependency chain in
> the nix store. The *GDS stream-out* path does not need it, which is why the
> die can be produced while LVS remains unrun. No LVS result is claimed.

## 2. KLayout: 0.29.10 → 0.29.12

### Why

The IHP DRC runner `libs.tech/klayout/tech/drc/run_drc.py` refuses to run
below a minimum version:

```python
def check_klayout_version():
    klayout_version_output = os.popen("klayout -b -v").read().strip()
    ...
    if (major, minor, patch) < (0, 29, 11):
        logging.error("Minimum required KLayout version is 0.29.11.")
```

The image ships KLayout 0.29.10, so the official precheck DRC could not be
run at all — it exited with `ERROR | Minimum required KLayout version is
0.29.11. Your version: 0.29.10`.

The check shells out to the **`klayout` binary**, not the Python module, so
upgrading the module alone is not enough. Both are needed.

### Fix

Install the official Ubuntu 22.04 build of KLayout 0.29.12
(`klayout_0.29.12-1_amd64.deb`) and satisfy its runtime dependencies:

| dependency | source | note |
|---|---|---|
| `libklayout_*.so` | the deb, `/usr/lib/klayout/` | the app's own libraries |
| `libQt5Core/Gui/Xml/Network/Sql` | nix store `qtbase-5.15.15` | plus `qttools`, `qtmultimedia`, `qtsvg`, `qtxmlpatterns` |
| `libgit2.so.1.1` | nix store `libgit2-1.8.4` | symlinked; nix ships soname `1.8` |
| `libruby-3.0.so.3.0` | Ubuntu jammy `libruby3.0` | **real** Ruby 3.0, see below |
| `libpython3.10.so.1.0` | Ubuntu jammy `libpython3.10` | **real** Python 3.10, see below |
| `libgmp.so.10`, `libcrypt.so.1` | nix store | symlinked into a compat dir |
| `libexpat.so.1`, `libz.so.1` | nix store | |

#### Two traps worth writing down

**Ruby.** The KLayout app hard-links `libruby-3.0.so.3.0`. The nix store only
has Ruby 3.3.5, and symlinking `libruby-3.3.5.so.3.3.5` under the 3.0 soname
produces a **SIGSEGV** inside `libklayout_pya` — the Ruby C API moved between
3.0 and 3.3. The fix is the genuine Ubuntu jammy `libruby3.0` package, plus
the Ruby 3.0 standard library *and* its compiled default-gem extensions
(`pathname.so` and friends, from `libruby3.0`'s
`/usr/lib/x86_64-linux-gnu/ruby/3.0.0/`). Without the `.so` extensions,
`require 'pathname'` fails and the DRC engine cannot load.

**Python.** The same applies to `libpython3.10.so.1.0`: linking the image's
Python 3.12 under the 3.10 soname also segfaults in `libklayout_pya`. Ubuntu's
`libpython3.10` deb is also incomplete for this purpose — it ships **no
`encodings` package**, which the embedded interpreter needs at startup
(`Fatal Python error: init_fs_encoding: ... ModuleNotFoundError: No module
named 'encodings'`). The missing pure-Python modules are supplied from the
official CPython 3.10.12 source tree.

The Python 3.10 standard library must land at **`/usr/lib/python3.10`**, because
the embedded interpreter resolves its prefix as `/usr` and the KLayout wrapper
exports `PYTHONHOME=/usr` for it. `PYTHONHOME` must be scoped to the KLayout
process only — setting it globally breaks the system Python 3.12 that
`run_drc.py` itself runs under.

## 3. Flow configuration

Two settings in `src/config.json` decide whether routing closes. Both are
committed, and `FLOW-STATUS.md` explains the evidence.

```
RT_MAX_LAYER = TopMetal1
PL_TARGET_DENSITY_PCT = 65
```

## 4. Other image-level fixes that were needed

These were required to get the stock flow to run at all and are recorded for
completeness:

* **OpenSTA 2.6 wrapper** — maps `-group_path_count` to `-group_count`.
  OpenSTA 2.6 has `define_corners`, which the flow needs; OpenSTA 3.2 has the
  newer flag name but not `define_corners`.
* **OpenROAD wrapper** on `PATH`.
* **Yosys `-y` shim** — runs pyosys scripts against the image's own matching
  pyosys (yosys 0.46), which is what `openlane 3.0.0.dev23` expects.
* **`VDD_PIN_VOLTAGE 1.2`** added to the PDK config
  (`libs.tech/openlane/config.tcl`).
* **`libs.tech/openlane` → `librelane`** symlink so both flow packages find
  the PDK.
* **Build toolchain** (gcc-wrapper, binutils, make, cmake, bison, flex, swig,
  autotools) and **CUDD 3.0.0 + OpenSTA 3.2.0** built from source.
