# Stopping a run on this host: the container is not enough

## What happens

`docker stop <container>` stops the container's main process. When that
process has children of its own -- OpenROAD under a python driver, for
instance -- the children survive as orphans, still running at full CPU,
still holding their memory.

On 2026-12-11 an OpenROAD detailed router was left running at **1,684%
CPU** for 39 minutes after its container was stopped. It was writing
nothing (its run directory was untouched), but it was consuming 17 cores
and slowing down whatever ran next.

## The fix

The orphan's cgroup names the container it came from:

```bash
cat /proc/<pid>/cgroup
# 0::/system.slice/docker-<64 hex container id>.scope
```

And that container can be removed even when `docker ps -a` does not list
it -- docker's list is a view of *running and stopped* containers, and a
container removed while a process of its own was still alive is in
neither. `docker rm -f` on the ID from the cgroup reaps the process:

```bash
docker rm -f 3b352e424803abfe85502a1413755fb51b80bcca58a458b7ea9a5633e488fd73
```

The process was gone within three seconds, and 17 cores came back.

## Why `kill` did not work

The process runs as root, inside the container's user namespace, and the
ssh user is not root:

```
$ kill -9 382967
bash: line 1: kill: (382967) - Operation not permitted

$ sudo -n kill -9 382967
sudo: a password is required
```

There is no passwordless sudo on this host. The docker socket is in the
`docker` group, which is enough to reap the container -- and that is the
way out.

## The check that says a run is dead rather than merely stopped

A stopped run's artefacts stop changing. Compare the mtime of the
step's log against the clock:

```bash
date
ls -la --time-style=full-iso runs/wokwi/44-openroad-detailedrouting/*.log
```

A log whose mtime is 30 minutes old while the process still burns CPU is
an orphan, not a run. It is safe to launch a new run in a new directory
while it idles, but it is not safe to leave it: it steals the cores the
next run needs.
