# LVS readiness: the tool is present, and the earlier blocker was a misread

**Status: unblocked.** The layout-versus-schematic comparison can run on this
host, in the same image the flow already uses. This note records what was
actually wrong, because the earlier diagnosis named the wrong cause and would
have sent the next person down the wrong path.

## What the earlier note claimed

The previous blocker was reported as: the Tcl extension `tclmagic.so` could
not be loaded because it needed `libGLU` and `libXmu`.

## What is actually true

Two separate facts were conflated.

**Fact one — the host has no layout tool at all.** The host filesystem has no
`magic` binary. What does exist is `magick`, which is ImageMagick's
command-line driver and has nothing to do with layout extraction. Searching
for a Tcl extension on the host therefore finds nothing, and the conclusion
drawn from that — "the extension is missing its libraries" — does not follow.
The tool was never installed on the host; it was never going to load there.

**Fact two — the tool is present and healthy in the flow image.** The image
the flow actually runs in, `ghcr.io/librelane/librelane:3.1.0rc1`, carries
both halves of the comparison:

```
magic  = /nix/store/aps5qd6hjjylcbvqf7a1cxckxhazzml9-magic-vlsi-8.3.706/bin/magic
netgen = /nix/store/d08ywqqivs8474sbdjf158f9qghglx5w-netgen-1.5.333/bin/netgen
```

The dynamic loader resolves every dependency of the Tcl extension:

```
libc.so.6       => glibc-2.44-57
libX11.so.6     => libx11-1.8.14
libcairo.so.2   => cairo-1.18.6
libfontconfig.so.1 => fontconfig-2.18.3-lib
libfreetype.so.6 => freetype-2.14.3
```

There is no `libGLU` in the closure and none is needed. The tool starts
cleanly under a null graphics device and reports `Magic 8.3 revision 706`.

**A third report was also a probe artifact.** A later probe printed
`MISSING DEPS` — but that verdict came from `ldd`, which is not installed in
the image. The shell fell through to the failure branch, and the probe
printed its own fallback message as if it were the tool's verdict. The
dependency closure was never actually broken.

## Where the PDK side lives

The IHP PDK in this workspace carries everything the comparison needs:

| path | what it is |
|---|---|
| `libs.tech/magic/ihp-sg13cmos5l-GDS.tech` | the technology file |
| `libs.tech/netgen/` | the comparison setup |
| `libs.tech/klayout/tech/lvs/sg13cmos5l.lvs` | a KLayout LVS deck |
| `libs.tech/klayout/tech/macros/sg13cmos5l_lvs.lym` | LVS options |

## What this means for the submission

Nothing needs to be installed, and no image needs to be rebuilt. The LVS step
runs inside the flow container that is already being used, with the PDK
already mounted at the path the flow expects.

The comparison itself — extracting the layout from the GDS, extracting the
schematic from the netlist, and comparing them — is the next step and has not
been run yet. **Nothing here claims an LVS result.** What is established is
that the tool runs and that its inputs are present.

## How this was measured

Three probes, all reproducible:

- `tools/probe_lvs_tool_images.sh` — which images carry the tools
- `tools/probe_lvs_runnable.sh` — the versions, the PDK-side files
- `tools/probe_lvs_tcl.sh` — the loader's view of the dependency closure

The third is the one that settles it, because it asks the dynamic loader
directly instead of inferring from a missing utility.

## One image does not carry it

The CI runner image `tt-ci-repro:full` has neither tool. That image exists to
reproduce the CI toolchain exactly — no native yosys, only `yowasp-yosys` —
and it was never asked to carry the LVS tools. If the LVS step is ever moved
into that image rather than run in the flow container, the tools have to be
added first. Running it in the flow container avoids that work.
