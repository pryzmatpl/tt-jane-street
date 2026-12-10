# Running the flow locally the way CI does

CI runs `.github/workflows/gds.yaml` on a plain `ubuntu-26.04` runner.
Reproducing that locally needs three things that are not obvious, and all
three cost real time to find.

## 1. The runner has no native yosys, and that matters

The flow image `ghcr.io/librelane/librelane:3.1.0rc1` contains a native
`yosys` 0.71. The CI runner does not -- it installs `yowasp-yosys`
(WASM) from `tt/requirements.txt`:

```
Collecting yowasp-yosys==0.55.0.0.post944 (from -r tt/requirements.txt (line 129))
```

That difference decides whether the flow runs at all.

LibreLane's `common/toolbox.py:441` (`create_blackbox_model`) strips
`specify`/`primitive` blocks out of the PDK cell models and then runs:

```python
subprocess.check_call(
    [yosys, "-p", script],
    stdout=subprocess.PIPE,
    stderr=subprocess.STDOUT,
)
```

`check_call` never drains the pipe. With the native yosys the process
blocks in `anon_pipe_write` and the flow hangs forever at the
`Verilator.Lint` step. With `yowasp-yosys` the same call completes in
about five seconds.

Measured in the flow image, same command, same container:

| yosys binary | result |
|---|---|
| native `yosys` 0.71 | **deadlock** (`anon_pipe_write`) |
| `yowasp-yosys` 0.55 | completes in 5.3 s |

So a local run of the flow *inside the flow image* will hang, and it
looks like a PDK problem -- it is not. The PDK is fine: the same
`read_verilog` succeeds once the `specify` blocks are stripped, which
is what LibreLane does itself.

If you must run inside the flow image, the fix is to give yosys a real
file instead of an undrained pipe.

## 2. Run the flow the way CI does

CI does not run the flow in the flow image. It runs LibreLane on the
runner and lets LibreLane start the flow container:

```
python -m librelane --docker-no-tty --dockerized \
    --pdk-root "$PDK_ROOT" --pdk ihp-sg13cmos5l \
    --run-tag wokwi --force-run-dir runs/wokwi src/config_merged.json
```

`tt-support-tools/tt_tool.py` builds that command (`project.py:541`).

`tools/run_ci_like_runner.sh` does the whole thing in one container:

* the runner image `tt-ci-repro:full` -- `tt-ci-repro:cairo` plus the
  docker CLI, so it can start the flow container;
* no native yosys, only `yowasp-yosys`, exactly like the CI runner;
* `librelane` 3.1.0rc1 from the flow image.

```bash
docker run --rm \
  -v /home/piotro/.jaisiu/workspace/tt-jane-street:/home/piotro/.jaisiu/workspace/tt-jane-street \
  -v /home/piotro/.jaisiu/workspace/tt-pdk-ci:/home/piotro/.jaisiu/workspace/tt-pdk-ci \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -w /home/piotro/.jaisiu/workspace/tt-jane-street \
  --entrypoint bash tt-ci-repro:full \
  /home/piotro/.jaisiu/workspace/tt-jane-street/tools/run_ci_like_runner.sh fixed
```

Two path rules that are easy to get wrong:

* **The `docker -v` source path is resolved on the host**, not in the
  gateway container. The gateway sees `/home/node/.jaisiu/workspace`;
  the daemon sees `/home/piotro/.jaisiu/workspace`. Mounting the
  gateway path gives the container an empty directory.
* **The repo path must be the same inside and outside.** LibreLane
  mounts the caller's working directory into the flow container. If the
  runner works in `/work` but the daemon resolves that to the host's
  `/work`, the flow container gets the wrong tree and fails with
  `Directory 'runs/wokwi' does not exist`. Mount the repo at its host
  path and set `-w` to that same path.

The PDK root comes from the `PDK_ROOT` environment variable
(`tt-support-tools/project.py:535`).

## 3. git refuses the bind mount

The bind mount carries the host's uid, the container runs as root, and
git then refuses to touch the repo:

```
fatal: detected dubious ownership in repository at '...'
```

Register the repo -- and its `tt-support-tools` checkout, and both
their `.git` directories -- before anything else:

```bash
git config --global --add safe.directory "$REPO"
```

`tt-support-tools` reads `project.py:311` (`get_git_remote`), so this
fails the run immediately if it is not set.

## What the run shows

`run_ci_like_runner.sh` prints the merged config before the flow starts,
then a summary of the routing result. The merged config must carry the
five settings that the flow depends on:

```
SYNTH_STRATEGY            = AREA 0
SYNTH_HIERARCHY_MODE      = flatten
PL_TARGET_DENSITY_PCT     = 60
MAX_FANOUT_CONSTRAINT     = 6
MAX_TRANSITION_CONSTRAINT = 3.0
```

`tools/check_config_merge.py --tools ./tt-support-tools` fails the
build if any of them is lost in the merge, so this is checked rather
than assumed.
