---
name: auditing-os-lifecycle
description: Audit a HeimdallOS change for operating-system lifecycle bugs that general code review misses - shutdown and reboot order with etcd quorum, upgrade and rollback with A/B boot state, crash consistency of durable writes, state that survives or vanishes across reboot and reset (META, STATE, EPHEMERAL, in-memory resources), clock skew and certificate validity, mounts and their teardown, and process supervision in PID 1. Maps the changed paths to categories, reads the sequencer phases and controllers involved, asks each question with the evidence that settles it, and says when a unit test is not enough and an e2e-qemu run, a scenario or a fault injection is required. Use from code-review step 4 (Correctness) when the diff touches machined, the sequencer, the installer, the bootloader, META, STATE persistence, etcd membership, time sync, certificates, mounts, services or sandboxd. Not for API, RBAC or configuration-schema compatibility; code-review covers those.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Auditing a change for operating-system lifecycle bugs

A general code review reads a diff as a program that runs once, from start to finish, on a machine that stays up.
A node does not behave like that: power goes away between two writes, a reboot starts while an upgrade is halfway through, the clock steps back by an hour after certificates were issued, and PID 1 cannot crash without taking the node down.
Most of the bugs that HeimdallOS and Talos fixed in machined belong to these classes, and most of them passed review because the reviewer never asked what happens at the boundary between two lifecycle states.

This skill is the part of [code-review](../code-review/SKILL.md) that asks those questions.
When code-review reaches step 4, item 3 (**Correctness**), and the diff touches a path in the table in step 1 below, the reviewer runs this audit and puts its findings into the same review comment, with the same severities and the same rules for evidence.
When the diff touches none of those paths, write one line in the review ("lifecycle audit: not applicable, no paths in scope") and go on.

Read the code on `origin/main` of `HeimdallOS/heimdall`, and the pinned upstream tag `v1.15.0` when you need to know what Talos does:

```sh
git -C ~/projects/heimdallos/heimdall fetch -q origin
git show origin/main:internal/app/machined/pkg/runtime/v1alpha1/v1alpha1_sequencer.go
git show v1.15.0:internal/pkg/meta/meta.go
```

## Rules for findings

- A finding names a concrete path through the code: which phase, task or controller runs, in which order, and what state it leaves at the moment of the failure. "Structurally possible" is enough only for a hang or a deadlock, and the finding must then say that it was found by reading, not by a run.
- A finding either carries evidence (a failing test, a log, a line of code that shows the path) or is written as a question. Lifecycle bugs are often reproducible only on a booted node; when you cannot reproduce one, ask the author for the run that would settle it (step 4) instead of guessing.
- Do not withdraw a finding because the author disagrees; withdraw it only for evidence stronger than the evidence that raised it, such as a test that covers the exact interleaving.
- Severity follows the consequence. A node that does not boot, loses etcd quorum, loses or resurrects persistent data, or hangs a reboot without a limit is a `BLOCKER`. A failure that the node recovers from by itself, with a delay or a wrong status, is a `MAJOR`.

## 1. Decide which categories the diff touches

List the changed files with `gh pr diff <number> -R HeimdallOS/heimdall --name-only` and map each one.
A file can touch several categories; audit each of them.

| Changed path | Categories |
|---|---|
| `internal/app/machined/pkg/runtime/v1alpha1/v1alpha1_sequencer.go`, `v1alpha1_sequencer_tasks.go`, `v1alpha1_sequencer_tasks_shutdown.go`, `shutdown/` | 1, 6, 7; also 2 when the Upgrade, StageUpgrade or Install phases change |
| `internal/app/machined/main.go`, `internal/app/machined/revert.go`, `internal/app/poweroff/` | 1, 2, 7 |
| `internal/app/machined/pkg/runtime/v1alpha1/bootloader/`, `cmd/installer/`, `internal/pkg/install/`, `controllers/runtime/drop_upgrade_fallback.go` | 2, 3, 4 |
| `internal/app/machined/internal/server/v1alpha1/v1alpha1_server.go` (`ApplyConfiguration`, upgrade, reset, etcd snapshot), `v1alpha1_runtime.go` (`RollbackToConfigAfter`, `CancelConfigRollbackTimeout`, `SetPersistedConfig`) | 1, 2, 3 |
| `internal/pkg/meta/`, `pkg/machinery/meta/`, `controllers/config/persistence.go`, `pkg/xfs/` | 3, 4 |
| `controllers/etcd/`, `internal/pkg/etcd/`, `system/services/etcd.go`, `internal/app/nodeapi/actions.go`, `internal/app/nodeapi/upgrade.go`, `cmd/talosctl/pkg/talos/destructive/`, `pkg/grpc/proxy/backend/metadata.go`, `internal/app/apid/pkg/director/` | 1 |
| `controllers/time/`, `internal/pkg/ntp/`, `controllers/secrets/`, `pkg/kubeconfig/`, `pkg/machinery/config/generate/secrets/`, `internal/app/nodeapi/credentials.go` | 5 |
| `internal/pkg/mount/`, `controllers/block/` (mount, volume, finalizers), `internal/app/machined/pkg/system/volumes.go`, `system/runner/containerd/opts.go`, `system/services/kubelet.go`, `system/services/extension.go` | 6 |
| `internal/app/machined/pkg/system/` (`service_runner.go`, `runner/`, `services/`, `health/`), `internal/app/machined/pkg/sandboxd/`, `internal/app/debug/hostns.go` | 7 |
| Any new goroutine, signal handler, `exec.Cmd` or third-party library in a package linked into machined | 7 |

Short paths that start with `controllers/` or `system/` are under `internal/app/machined/pkg/`, and short file names in the first row are next to `v1alpha1_sequencer.go`.
Write down the categories you chose; the review lists them under "Evidence checked".

## 2. Read the sequence and the controllers involved

Lifecycle bugs live between steps, so read the steps in the order the node runs them, not in the order of the diff.

1. **Find the sequences that reach the change.** `v1alpha1_sequencer.go` lists the phases of `Initialize`, `Install`, `Boot`, `Reboot`, `Reset`, `Shutdown`, `StageUpgrade`, `MaintenanceUpgrade` and `Upgrade`, and the shared lists `preShutdownPhaselist` and `stopAllPhaselist`. A task changed in `v1alpha1_sequencer_tasks.go` usually runs in several sequences: `git grep -n '<TaskName>' origin/main -- internal/app/machined/pkg/runtime/v1alpha1/` finds them all.
2. **Write the timeline.** For each sequence, write the phases around the change as a list, and next to each phase what is true at that moment: which services run, what is mounted, whether the shutdown deadline is armed, what is on disk and what is only in memory. The Upgrade sequence, for example, arms the deadline, stops services, unmounts, finalizes volumes, disarms the deadline with `DisarmShutdownDeadline`, runs `Upgrade`, arms the deadline again, reloads META, prepares kexec and reboots.
3. **Cut the timeline at every step.** For each gap between two phases, ask what the next boot sees if power goes away there, if the deadline fires there, and if a second API request arrives there. This is where most findings come from.
4. **Read the controllers the change feeds or reads.** For each controller, write its inputs, its outputs, its finalizers, and which of its state lives only in memory (a field of the controller struct, an in-memory resource) and which lives on disk. A controller restarts with empty fields after a panic or after machined restarts; a resource in the runtime state is gone after a reboot.
5. **Read the callers of every changed function** and every place that reads the data it writes, including older releases that will read it after a rollback (`git show v1.15.0:<path>`).

## 3. The categories

Each category says why it matters, where the code lives, which questions to ask of the diff, what evidence settles each question, and which earlier bugs show the class.

### Category 1. Shutdown, reboot and etcd quorum

**Why.** Every reboot, upgrade and reset goes through the same sequencer, and a wrong order or a missing limit either hangs the node with its services already stopped or takes away an etcd member that the quorum needed.

**Where.** Phase lists in `v1alpha1_sequencer.go`; task bodies in `v1alpha1_sequencer_tasks.go` (`StopAllServices`, `StopServicesEphemeral`, `UnmountPodMounts`, `LeaveEtcd`, `TeardownVolumeLifecycle`, `Reboot`); the bounded shutdown in `shutdown/deadline.go` (`Arm`, `Disarm`, `SequenceFinished`, `fire`, `syncWithTimeout`) and `shutdown/limits.go` (`Timeout`, `StepLimit`, `RunWithLimit`); etcd leave and quorum in `internal/pkg/etcd/etcd.go` (`ValidateQuorum`, `ValidateForUpgrade`) and `controllers/etcd/membership.go`; the client-side reset check in `cmd/talosctl/pkg/talos/destructive/facts.go`; the node API actions in `internal/app/nodeapi/actions.go` and `upgrade.go`.

Questions:

- Is every blocking call on the shutdown path (sync, unmount, drain, etcd leave, a wait for a service to stop) inside `RunWithLimit` or another limit, and is the step before it inside the limit too?
- When the deadline fires during this phase, or has already fired when a later phase changes deadline state, what does the node do? Read `shutdown/deadline.go` together with every phase that arms or disarms the deadline.
- Does the shutdown wait for something that was never started? A service that is registered or loaded at startup but started only in a later phase, a volume in a terminal failed state, or a finalizer held by a controller that is not running all make "wait until everything stopped" wait forever.
- Is anything stopped before a later step still needs it? Teardown runs in the reverse order of startup; check each service or mount against every later phase.
- Who owns the thing this task tears down? If a controller owns a mount or a resource and retries on its own, a one-shot sequencer task that also tears it down and fails hard is a bug.
- For quorum: what does the check do when this node is the second one to stop, when the member list cannot be read, when a member is registered but its node does not answer, and when two nodes check at the same moment? An unknown input must make the check refuse, not pass.
- Does the quorum decision reach the node that acts? A flag that lets an operator accept quorum loss travels as gRPC metadata, and `pkg/grpc/proxy/backend/metadata.go` forwards only the keys in `forwardedMetadataKeys`; a new key that is not in that allowlist disappears at the first apid hop. Open PR #280 (issue #264) adds a quorum guard to machined with a note in etcd; a change in this area is checked against that design.
- What does the node do when it is cut off from the others halfway through leave, with etcd still running or already stopped?

Evidence: a unit test of the sequence or the deadline with a fake step that blocks (`shutdown/deadline_test.go`, `limits_test.go` show the pattern); a test with a fake etcd member that does not answer; the TLA+ models in `verification/tla/` (`python3 -I verification/tla/run.py`, run by the `heimdall-verify` workflow); `hack/heimdall/e2e-nodeapi-quorum.sh` on three control plane nodes; `RebootSuite` and `ResetSuite` in `internal/integration/api/`, which need a run without `-test.short` (step 4); the `reboot-hung-nfs` label for anything on the unmount path.

Examples:

- `220bcc280`: the reset quorum check counted every registered etcd member as alive, so after one `reset --graceful=false` the wiped member still counted and a second reset left one member of three. The TLA+ configuration `MC_hunt_registered_dead_member.cfg` found it.
- `7851c3d38` (upstream): `syncfs` ran before the unmount timeout started, so a sync blocked on an unreachable NFS server hung shutdown and the forced unmount never ran.
- `7acadc0c8` (upstream): udevd was stopped together with the CRI, but `cryptsetup close` later in the sequence needs udevd, so closing encrypted volumes timed out on every upgrade and reboot.

### Category 2. Upgrade, rollback and A/B boot state

**Why.** Upgrade and rollback are the only way back from a bad release, so a bug here turns a bad release into a node that has to be reinstalled by hand; HeimdallOS also promises upgrade from Talos v1.15.0 and rollback to it.

**Where.** The `Upgrade`, `StageUpgrade` and `MaintenanceUpgrade` sequences and the `Upgrade`, `ReloadMeta` and `KexecPrepare` tasks; `cmd/installer/pkg/install/install.go`; the bootloaders in `bootloader/grub/` (`probe.go`, `upgrade.go`, `revert.go`) and `bootloader/sdboot/`, and kexec in `bootloader/kexec/`; the automatic revert in `internal/app/machined/revert.go` and `controllers/runtime/drop_upgrade_fallback.go`, with the META tag `UpgradeBootID`; the try-mode timer in `v1alpha1_runtime.go` (`RollbackToConfigAfter`, `CancelConfigRollbackTimeout`) and its use in `ApplyConfiguration` in `v1alpha1_server.go`.

Questions:

- Which boot entry does the change protect: the default one, or the one actually booted? A user may have booted the other entry by hand.
- Which path does the next boot take: kexec, firmware with UEFI, BIOS, with SELinux enforcing? Does the change hold on each path? A kexec reboot hides firmware boot-order problems.
- Does the automatic revert distinguish "the new version failed to boot" from "the old version failed after it installed the new one"?
- For try mode (`apply-config --mode try`): is the rollback timer started only after the configuration is written, and which other requests can cancel or restart it? What does the rollback restore when there was no earlier configuration? Issue #246 describes the open problems.
- Does the change write data that another version reads? Name the writer and every reader: the new release, the previous HeimdallOS release after a rollback, and Talos v1.15.0 after a rollback to it. Check in `git show v1.15.0:<path>` that the old reader accepts the new format or ignores it safely, and that the new reader accepts every format still on disk.
- Is the installer image checked before the node stops anything, so that an upgrade to a missing image fails before the drain and not in the middle?

Evidence: unit tests of the bootloader with a fake disk (`grub_test.go`, `booted_test.go`); `TestApplyTry` and `TestApplyTryStacked` in `internal/integration/api/apply-config.go` for try mode; the scenario `tests/scenarios/upgrade/rollback.yaml`, which upgrades from the previous release under load and rolls back; `hack/heimdall/e2e-nodeapi-upgrade.sh`.
The provision suite in `internal/integration/provision/upgrade.go` upgrades between upstream releases only.
No automated test on `origin/main` upgrades from Talos v1.15.0 or rolls back to it (the catalog lists `upgrade.from-talos` as planned), so a change to a stored format needs a manual run of both directions, recorded with `asciinema rec` and linked in the pull request.

Examples:

- `e4d866799` (upstream): any failure after the installer ran, still in the old boot, reverted the bootloader and undid a good upgrade that had not booted yet; the fix records the installing boot in the META tag `UpgradeBootID`.
- `6b333c145` (upstream): when the user had booted the other GRUB entry by hand, upgrade treated the default entry as current and overwrote the entry that was running, the only one known to work.
- `ada51ff69` (upstream): META written by releases before Talos 1.11 stored the STATE encryption configuration in the old shape, and the new code could not read it after an upgrade.

### Category 3. Crash consistency

**Why.** The node has no operator at the console to repair a half-written file, so a write that a power cut can tear becomes a node that does not boot or boots with wrong configuration.

**Where.** Machine configuration in `controllers/config/persistence.go` (`persistMachineConfig` writes `config.yaml-tmp` with `xfs.WriteFile`, then `xfs.Rename`); `pkg/xfs/root.go` (`WriteFile`, `Rename`); META in `internal/pkg/meta/meta.go` (`Flush` writes two regions and ends with `f.Sync()`); the STATE and EPHEMERAL contents written by controllers; etcd snapshots in `v1alpha1_server.go`; `/etc` files in `controllers/files/etcfile.go`; files the installer writes.

Questions:

- If power goes away between any two writes of this change, what does the next boot read? Write the answer for each gap.
- Does a file that other processes or the next boot read get replaced with write-temp-then-rename in the same directory, instead of being truncated and rewritten in place?
  A truncate-and-write in place of such a file, or a failure path that removes the final file, is a `MAJOR` finding by itself; a reader that sees it half written or gone is the failure, and no power cut is needed to reach it (two concurrent writers or a reader during the write are enough). Only the missing syncs below are a question.
- Is the temporary file synced before the rename, and the directory after it? The rename is atomic only for the name; without the syncs, a power cut can leave the new name pointing at an empty or short file on some filesystems.
- When an existing file is opened for writing, is it truncated (`O_TRUNC`) or created exclusively (`O_EXCL`)? A shorter new content otherwise leaves old bytes at the end.
- When a write has two copies (the two META regions, a cache and its source), in which order are they written and synced, and which one does a reader prefer after a crash between them?
- Is the artefact the next step depends on persisted before the irreversible step?
- Open question for the reviewer: `persistMachineConfig` renames `config.yaml-tmp` to `config.yaml`, but `xfs.WriteFile` closes the file without `Sync`, and nothing syncs the directory. Nobody has tested whether a power cut right after the rename can leave an empty `config.yaml`. When a diff touches this path or copies the pattern, ask for the power-cut test below; do not report it as a known bug.

Evidence: a unit test on a regular file that stands in for the partition, which stops after write k and checks what a fresh reader sees (`internal/pkg/meta/meta_test.go` works on such a file through `WithFixedPath`); a helper process killed with `kill -9` in the middle of the write; a QEMU node switched off during the write with the scenario fault `power.kill-node`; a TLA+ crash model when the order of several writes matters.

Examples:

- `544059c03`: `talosctl rotate-ca` wrote the new talosconfig only after the whole rotation, so any failure after the nodes had switched CA left the operator without working credentials.
- `dbf274ddf` (upstream): the `/etc` file controller rewrote files such as `resolv.conf` on every reconcile with a truncate and a write, and concurrent readers saw them empty; the fix skips unchanged writes, and the write itself is still not atomic.

### Category 4. State that comes back

**Why.** An immutable node keeps state only in a few places (META, STATE, EPHEMERAL, memory), and users rely on reset, wipe and reboot to return those places to a known state, so a value that survives when it should not, or vanishes when it should survive, breaks the model users chose the OS for.

**Where.** META tags in `pkg/machinery/meta/constants.go` and the two regions in `internal/pkg/meta/meta.go` (`ReadTag` falls back to the legacy region); STATE and EPHEMERAL handling in `ResetSystemDisk` and the reset phases; `ReloadMeta` and `FlushMeta`; the installer's META in `internal/pkg/install/meta.go`; in-memory resources of the runtime state and fields of controller structs; `/var/run` and other paths on EPHEMERAL; `controllers/etcd/membership.go`.

Questions:

- For each value the change writes or deletes, where does it live: memory, a resource, META, STATE, EPHEMERAL, etcd? What does a reboot, a machined restart, a controller restart, a reset of STATE, a reset of EPHEMERAL and a full wipe each leave of it?
- When one copy is deleted or reset, is every other copy deleted too: the second META region, a derived value in another partition, a cache?
- When a request is remembered only in memory, what happens if the node reboots before it is carried out? Does it run again, run twice, or get lost while the status still claims it?
- Does "the API is not served" or "the resource is not there yet" get treated as "absent", so that the code deletes, prunes or concludes something it should only postpone?
- Does an install or upgrade path recreate a store from scratch and lose values set in maintenance mode?
- Is the on-disk identity check unique, so that the node cannot pick up a foreign partition with the same label?

Evidence: a ctest suite (`internal/app/machined/pkg/controllers/ctest/`) that restarts the controller with empty fields in the middle of the operation; a test that resets one store and reads the others; a reboot in the middle of the operation on a QEMU node; after a reset, `talosctl meta` output or `talosctl get` of the resources that must be gone.

Examples:

- `f711907e0` (upstream): `/var/run` lived on persistent EPHEMERAL, so stale PID and socket files survived reboots; it now points to tmpfs.
- Issue #250 (open PR #256): a leave request is an in-memory resource, so after a reboot the pending removal still commits, etcd crash-loops on old data, and the status still says the node is a member.
- `6cc6acfbf`: the machine CA controller saw no ClusterTrustBundles because the API was not served without feature gates, concluded nothing was left, and the bundle with a rotated-out CA reappeared after an upgrade to Kubernetes 1.37.

### Category 5. Clock skew and validity windows

**Why.** A node often boots with a wrong clock and fixes it only after time sync, and its peers may be minutes off, so anything judged by the clock (certificates, leases, timeouts) can be valid on one side and invalid on the other.

**Where.** `controllers/time/sync.go` (boot timeout, `epoch`, the wall-clock jump detector from `controllers/time/internal/clock/jump.go`); `internal/pkg/ntp/` (`EpochLimit` is 15 minutes); the `Epoch` field of the time status resource in `pkg/machinery/resources/time/status.go`; certificate controllers in `controllers/secrets/`, which take the time status as an input; `pkg/kubeconfig/generate.go` (`allowedTimeSkew`); `pkg/machinery/config/generate/secrets/ca.go`; cached certificates in `internal/app/nodeapi/credentials.go`.

Questions:

- Is `NotBefore` of a certificate that another machine verifies backdated, and by how much? A certificate that starts at "now" fails on any peer whose clock is behind.
- When a cached certificate or token is reused, is it checked against both ends of its validity window at the current time, not only for time left before expiry?
- What happens if the clock moves back after issuance? Does the controller re-issue on an epoch change, and does the epoch change for every jump that matters, including jumps without NTP and jumps smaller than `EpochLimit` right after the boot timeout?
- Is "time is synced" set by a real sync or by the boot timeout, and is the state that unblocks boot sticky, so that a later step in the same reconcile cannot clear it with no further event coming?
- Whose clock judges a lease or a TTL: the writer's, the reader's, or etcd's? Is the clock read before or after taking the lock that protects the data?
- Is a timeout or a duration measured with a monotonic clock? In Go, `time.Since` on a value from `time.Now` is monotonic; a time read back from disk, from a peer, or after `Round(0)` or `UnixNano` is wall-clock only and jumps with the clock.
- Does a TLS check depend on the clock this code is supposed to fix?

Evidence: a unit test with the clock moved in both directions, using `testing/synctest` where the code uses timers (see `controllers/time/internal/clock/jump_test.go` and `controllers/cri/image_gc_test.go`); a test that issues, steps the clock back, and asserts re-issue; the scenario fault `time.skew`, which moves the clock of each target by `offset`; `date -s` on a QEMU node through a privileged pod.

Examples:

- Issue #248 (open PR #254): with the time sync boot timeout, the status becomes synced without a sync, certificates are issued with the local clock, and the first real sync bumps the epoch only for steps over 15 minutes, so the certificates stay not yet valid.
- `18f6cb4d0` (upstream): with time sync disabled, a host clock jump (a virtual machine resumed) never changed the epoch, so certificate controllers never regenerated expired certificates.
- `455328d05` (upstream): the generated kubeconfig client certificate started at "now", and a kube-apiserver on a node slightly behind rejected it; `9597feb9b` later fixed the same class for the admin certificate.

### Category 6. Mount namespaces and mounts

**Why.** Every service, pod and extension sees the host's disks through mounts, and a mount that is held by the wrong owner, torn down in the wrong order, or visible in the wrong namespace either hangs teardown or pulls storage away from a running workload.

**Where.** `internal/pkg/mount/v3/` (`point.go`, `unmount.go`, `manager.go`); the block controllers `controllers/block/mount.go`, `mount_status.go`, `volume_config.go` and `volume_manager.go`; `internal/app/machined/pkg/system/volumes.go`; propagation and bind mounts in `system/runner/containerd/opts.go`, `system/services/kubelet.go`, `system/services/extension.go` and `controllers/containers/`; the unmount tasks in `v1alpha1_sequencer_tasks.go` (`UnmountPodMounts`, `managedMountpoints`, `UnmountSystemDiskBindMounts`, `UnmountEphemeralPartition`).

Questions:

- Who holds this mount, in which namespace, and who releases it? If the holder restarts (kubelet, a service), does the mount stay, or does its release cascade into child mounts?
- Are nested mounts and their status resources locked and released in a fixed parent-to-child order, and is a finalizer never taken on a parent that is already tearing down?
- When mount request IDs are stable across a restart, can a watcher of the new generation match the still-running status of the old one?
- With which propagation is a host path bind-mounted into a service, and does a mount made later on the host reach it, or a mount made inside it leak back?
- Does the unmount handle busy mounts: a retry inside the owning controller, `MNT_DETACH` or `MNT_FORCE` as a last resort, children unmounted first?
- Does teardown undo every side effect of setup: the mountpoint directory, labels, device-mapper holders? Does an early-return branch (a detached mount, a remount) skip the security attributes (`nosuid`, `nodev`, `noexec`, the SELinux label) that the normal path applies?
- Resources with finalizers: does the code use teardown and then destroy, not a bare destroy that fails once a controller holds a finalizer?

Evidence: unit tests of `internal/pkg/mount/v3` with overridable timeouts (`unmount_internal_test.go`, `unmount_busy_internal_test.go`); ctest suites of the block controllers with a finalizer held by a fake consumer; `internal/integration/api/mounts.go`, `volumes.go` and `reboot_hung_mount.go`; the `reboot-hung-nfs` label; a reset and an upgrade on a QEMU node with a user volume mounted and in use.

Examples:

- `e5b0eb017` (upstream): only kubelet held `/var/mnt`, so a kubelet restart unmounted it and all user volumes under it; the same fix had been made in `1e5a008f5` and lost in a refactoring.
- `c68085286` (upstream): stable mount request IDs across a service restart let the new generation's wait for "running" match the old generation's status, which was then torn down under it; this was the third attempt to fix the race.
- `1b3f25828` (upstream): `Mount` returned early for detached mounts and skipped `nosuid`, `nodev` and `noexec`, so a process that could open machined's file descriptors could create device nodes through them.

### Category 7. Process supervision and PID 1

**Why.** machined is PID 1: a panic in any of its goroutines ends init and reboots the node, the OOM killer never picks it, and it reaps every orphan, so code that is harmless in an ordinary process becomes a node failure there.

**Where.** `internal/app/machined/main.go` (`reaper.Run`, signal handling); `internal/app/machined/pkg/system/service_runner.go`, `system/runner/` (`process/process.go` with the reaper wait, `goroutine/` for services that run inside machined, `restart/`), `system/health/`; service definitions in `system/services/` (`machined.go`, `registryd.go`, `syslogd.go` and `auditd.go` use the goroutine runner); `internal/app/machined/pkg/sandboxd/` (`init.go`, `runner.go`); `internal/app/debug/hostns.go`.

Questions:

- Can untrusted input reach a goroutine in PID 1 that has no `recover`? That includes goroutines that a library starts for you (a DNS server, an errgroup inside `procfs`), which you cannot wrap from outside.
- Does this network-facing parser or server have to run in PID 1 at all? nodeapi and diagnostics were moved out (`ee83e3c9e`, `a7ca22b40`); registryd still runs in a goroutine runner (issue #281, open PR #283). A new one needs a reason in the design.
- Does the health check prove that the service does its work, or only that the kernel accepts a TCP connection? A stopped or deadlocked process still completes the handshake until its backlog is full.
- Does the restart policy fit the failure: is a service that fails at start retried with backoff, and does a cancellation during the condition or pre phase count as a stop and not as a failure?
- In PID 1 with the global reaper, is every `exec.Cmd.Wait` or `os.Process` wait registered with the reaper first, and is an `*os.Process` never shared between a waiter that releases it and a goroutine that signals it?
- Which signal dispositions does a child inherit? An ignored signal (`SIG_IGN`) survives `exec`; a caught one is reset. Does a parent that forks services reset what it ignored?
- Does PID 1 make a kernel write that the kernel may cut short while a signal is pending, and does it check the result? In `d2c4e7d87` (upstream) a write of `nr_hugepages` from PID 1 reported success while the kernel had allocated fewer pages. Does PID 1 wait synchronously for a service it supervises?
- Does every goroutine the change starts stop when its owner stops, including one blocked in a send or a sleep?

Evidence: a unit test that injects a panic into the handler and asserts that the process survives; `make unit-tests-race TESTPKGS=./internal/app/machined/pkg/system/...`, and `go test -race -count=100` of the changed runner package in the dev pod; `sandboxd/init_test.go` shows how to check inherited dispositions with a real child; `ProcessSuite` in `internal/integration/api/process.go`; on a QEMU node, the scenario fault `proc.crash` (SIGKILL) or `kill -STOP <pid>` from a privileged pod in the host PID namespace, then `talosctl service` to see whether the health check notices.

Examples:

- `9d5554e69` (upstream): machined's reaper collected a host-namespace command before `exec.Cmd.Wait` did, and a successful command was reported as exit code 1.
- `b404d3a76` (upstream): the reaper waiter released the `*os.Process` and set its PID to -1 while the runner still signalled through the same handle, a data race that sent signals to PID -1.
- Issue #315 (open PR #318): apid's health check is a bare TCP connect, so a SIGSTOPped apid stayed "healthy" for more than five hours and was never restarted.

## 4. When a unit test is not enough

Ask for the cheapest evidence that can fail for the reason in the finding, and no cheaper.

| The question depends on | Evidence the audit demands |
|---|---|
| The logic of one function or controller, with inputs you can fake | A unit test or a ctest suite that fails with the fix reverted (code-review step 3) |
| Timers, deadlines and the order of concurrent events | A unit test with `testing/synctest` or a blocking fake, run with `-race -count=100` |
| The order of several durable writes | A crash test on a file standing in for the partition, or a TLA+ model in `verification/tla/` |
| The kernel, real mounts, real services, SELinux or a reboot | An integration test on a booted node (see [writing-an-integration-test](../writing-an-integration-test/SKILL.md)) in an `e2e-qemu` run (see [running-e2e-on-runners](../running-e2e-on-runners/SKILL.md)) |
| Several nodes, etcd quorum, an upgrade between releases, a fault under load | A scenario in `tests/scenarios/` (see [writing-a-scenario](../writing-a-scenario/SKILL.md)) with the matching fault: `power.kill-node`, `proc.crash`, `time.skew`, `net.partition`, `disk.full` |
| Upgrade from Talos v1.15.0 or rollback to it | A recorded manual run of both directions, until `upgrade.from-talos` exists |

Three facts about the runs decide what a green check proves:

- The `e2e-qemu` workflow runs the short integration tests. `RebootSuite`, `ResetSuite`, `EtcdRecoverSuite` and parts of `ApplyConfigSuite` skip themselves under `-test.short`, so a green `e2e-qemu` run says nothing about reboot or reset. For those, ask for a run of `hack/heimdall/e2e-qemu.sh` on a runner with `SHORT_INTEGRATION_TEST` unset and `INTEGRATION_TEST_RUN` naming the suites, for example `INTEGRATION_TEST_RUN='TestIntegration/api.RebootSuite'`, and check the link in the pull request.
- The runner boots one control plane node and one worker. A quorum question needs three control plane nodes: `hack/test/e2e-discovery.sh` (the `e2e-discovery` label) boots them and runs `e2e-nodeapi-quorum.sh`, and the scenarios use the `ha-3cp-3w` topology.
- The `scenarios` workflow boots published HeimdallOS images, so it tests the node code of a pull request only after an edge release or a release candidate contains it. Before the merge, demand the scenario file in the pull request and the `e2e-qemu` run; after the edge release, run the scenario and post the QA verdict.

Demand an `e2e-qemu` run or a scenario, not a unit test, when the diff changes the phase list of a sequence, a task that unmounts, stops services or writes to the system disk, the bootloader or installer, the format of anything in META or STATE, the shutdown deadline, or what runs in PID 1.
Code-review step 2 already requires an `e2e-qemu` run for boot, installation, upgrade and reset; this audit says which suite or scenario in that run must cover the finding.

## 5. Write the findings

Use the format and severities of code-review step 5, and add each finding to the numbered list of the one review comment.
Name the category in the finding, give the timeline cut that shows the bug, and say which evidence from step 4 settles it:

```markdown
1. `MAJOR` (lifecycle: shutdown) `<path>:<line>`: the new step in the `Reboot` sequence waits for the Kubernetes API without a step limit.
   Why it matters: the step runs after `StopAllPods`; with the API down, it blocks until the shutdown deadline (ten minutes by default) fires, so every reboot of a node with a dead API takes the whole deadline and skips the steps after it.
   Evidence: the call at `<path>:<line>` is not wrapped in `shutdown.RunWithLimit` and does not call `probeKubernetesAPI` first; a unit test with a fake client that never answers does not return.
   Fix: call `probeKubernetesAPI` first and run the step under `shutdown.RunWithLimit` with `shutdown.StepLimit(shutdown.Timeout(cfg))`; keep the test with the fake client.
```

Then add a short list under "Evidence checked" in the review, so that a clean result is visible:

```markdown
- Lifecycle audit, categories 1 and 6: read `Reboot` and `Upgrade` phase lists around `UnmountPodMounts`; every new wait is inside `RunWithLimit`; no new service or finalizer is waited for without being started. Clean.
- Category 3: not applicable, the change writes nothing to disk.
- Not checked: the reboot path on a booted node; asked for a run of `RebootSuite` without `-test.short`.
```

A question the audit could not settle goes into the findings as a question with the run that would answer it, not as a `BLOCKER`, unless the missing evidence is itself required by code-review step 2.
