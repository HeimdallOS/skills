---
name: auditing-interactions
description: Audit HeimdallOS for defects that appear only when two or three node operations act on the same node or cluster at once (upgrade staged and immediate through every path, reset, apply-config in each mode including try, reboot, rollback, shutdown, etcd membership changes, rotate-ca, upgrade-k8s, extensions), and for sibling paths that should behave the same but do not (talosctl against the node API, LifecycleService against MachineService upgrade, staged against immediate, single node against batch, the quorum checks of machined, talosctl and nodeapi). Builds the most hostile interleaving for each pair, names the guard that should stop it, and compares sibling paths in a table of observable steps with a witness for every difference. Use from code-review step 4 (Correctness) when a diff changes an entry point of one of these operations or one of their guards, and before a release. Not for one operation on its own; auditing-os-lifecycle and auditing-concurrency cover that.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Auditing interactions between node operations

Most reviews and tests look at one operation at a time: an upgrade, a reset, an apply-config.
A node in production gets several of them at once, from two operators, from a script that retries, from the ACPI button, or from a client-side orchestration such as `talosctl upgrade-k8s` that applies configuration to every node while someone else reboots one of them.
Each operation takes its own guard, and the guards do not cover each other: the sequencer lock does not see `LifecycleService.Upgrade`, `applyConfigMu` does not see the sequencer, and the etcd upgrade mutex is held only by one of three upgrade paths.
The same action can also reach a node by several paths, and users expect them to agree; when the node API, `talosctl` and the legacy RPC check different things in a different order, the weakest path decides what the cluster can survive.

This skill asks both questions.
Part 1 takes pairs and triples of operations that can act on the same node or cluster, builds the most hostile interleaving, and names the guard that should stop it.
Part 2 takes sibling paths that should produce the same observable result and compares them step by step.
It plugs into [code-review](../code-review/SKILL.md) at step 4, item 3 (**Correctness**), after [auditing-os-lifecycle](../auditing-os-lifecycle/SKILL.md), which audits one sequence against power loss, the shutdown deadline and quorum, and next to [auditing-concurrency](../auditing-concurrency/SKILL.md), which audits goroutines, locks and controller loops inside one process.
Do not repeat their questions here; when a pair leads into one of them (a lock held across I/O, a missing `RunWithLimit`), hand it over and link the finding.

Read the code on `origin/main` of `HeimdallOS/heimdall`, and the pinned upstream tag when you need to know whether Talos behaves the same:

```sh
git -C ~/projects/heimdallos/heimdall fetch -q origin
git show origin/main:internal/app/machined/pkg/runtime/sequencer.go
git show v1.15.0:internal/app/lifecycle/lifecycle.go
```

## Rules for findings

- Assume that at least one interaction defect exists. If you find none, go through the priority pairs in section 3 again and write, for each, which guard excludes it and on which line.
- A finding names both actors, the interleaving with the line of every step, the final state, and what either operation alone, or the two in sequence, would have left. "Structurally possible" is enough only for a hang or a deadlock, and the finding then says that it was found by reading.
- For part 2: no witness, no finding. A witness is the configuration, the calls on both paths, and the observable result on each side that differs.
- Record every difference between two sibling paths before you read code comments, design documents or pull request descriptions that explain it; an explanation read first makes the difference look intended.
- Do not withdraw a finding because the author disagrees; withdraw it only for evidence stronger than the evidence that raised it.
- Mark whether the defect exists in Talos `v1.15.0` too. An inherited defect is still a finding, but the review says so, because the fix may belong upstream and the change under review did not cause it.
- Severity follows the rules of auditing-os-lifecycle: a node that stops with its services down and no limit, loses etcd quorum or corrupts its system disk is a `BLOCKER`; a wrong status or a delay that the node recovers from is a `MAJOR`.

## 1. The operations

Each row lists every path by which the operation reaches a node.
Short paths that start with `server/` are under `internal/app/machined/internal/server/v1alpha1/`, and `sequencer.go` is `internal/app/machined/pkg/runtime/v1alpha1/v1alpha1_sequencer.go`.

| | Operation | Paths into the node | What it changes |
|---|---|---|---|
| A | Upgrade, immediate | `talosctl upgrade` by default: `LifecycleService.Upgrade` in `internal/app/lifecycle/lifecycle.go`, then a separate `Reboot`; `talosctl upgrade --legacy` and the node API kind `Upgrade` (`internal/app/nodeapi/upgrade.go`, `machined_upgrade.go`): `MachineService.Upgrade` in `server/v1alpha1_server.go`, which runs `SequenceUpgrade`; in maintenance mode `SequenceMaintenanceUpgrade` | system disk, bootloader, META, reboot |
| B | Upgrade, staged | `MachineService.Upgrade` with `Stage`: writes the META tags `StagedUpgradeImageRef` and `StagedUpgradeInstallOptions`, then runs `SequenceStageUpgrade`; the next boot reads the tags in `v1alpha1_state.go` | META, reboot, install at boot |
| C | Reset | `talosctl reset` (client check in `cmd/talosctl/cmd/talos/reset_confirm.go`), the node API kind `Reset` (`createReset` in `internal/app/nodeapi/actions.go`), a raw `MachineService.Reset`; all end in `SequenceReset` | etcd membership (`LeaveEtcd` when graceful), STATE, EPHEMERAL, the whole disk |
| D | apply-config | `ApplyConfiguration` in `server/v1alpha1_server.go` with the modes auto, no-reboot, staged and try; client-side read-modify-write callers `patchNodeConfig` in `pkg/cluster/kubernetes/patch.go` (upgrade-k8s) and `patchNodeConfigInternal` in `pkg/rotate/pki/internal/helpers/helpers.go` (rotate-ca); the node API kind `MachineConfig` in open PR #293 | active and persisted configuration, the try rollback timer in `v1alpha1_runtime.go` |
| E | Reboot and rollback | `Reboot` and `Rollback` in `server/v1alpha1_server.go`, the node API kind `Reboot`; `Rollback` reverts the bootloader first and then runs `SequenceReboot` with takeover | bootloader (rollback), reboot |
| F | Shutdown | `Shutdown` in `server/v1alpha1_server.go` and the ACPI listener in `v1alpha1_controller.go`, both with takeover | power off |
| G | etcd membership | `EtcdLeaveCluster`, `EtcdRemoveMemberByID`, `EtcdForfeitLeadership` in `server/v1alpha1_server.go`; the `LeaveEtcd` task of a graceful reset; `controllers/etcd/membership.go` | the member list and the quorum of other nodes |
| H | Cluster orchestrations | `talosctl upgrade-k8s` (`pkg/cluster/kubernetes/upgrade.go`), `talosctl rotate-ca` (`cmd/talosctl/cmd/talos/rotate-ca.go`, `pkg/rotate/pki/`); the node API kind `KubernetesUpgrade` in open PR #270 | configuration of every node, one after another |
| I | Extensions | `ExtensionServiceConfig` documents through apply-config, extension services in `internal/app/machined/pkg/system/services/extension.go`, system extensions written by the installer | services restarted, the image on disk |

Sequences started by an API call run in a goroutine after the reply; the reply says nothing about whether the sequence started.

## 2. The guards

A pair is excluded only if both operations take the same guard on the path you are looking at.
Write down, for each operation in the pair, which of these it takes and on which line.

| Guard | Where | What it excludes, and what it does not |
|---|---|---|
| Sequencer priority lock | `PriorityLock.Lock` in `v1alpha1_priority_lock.go`, called by `Controller.Run` in `v1alpha1_controller.go` with a takeover timeout of one minute | One sequence at a time. A request that cannot take over gets `runtime.ErrLocked`, which only reaches the event stream and the log. `LifecycleService` and `Rollback`'s bootloader revert run outside it. |
| Takeover table | `sequenceTakeOver` and `CanTakeOver` in `internal/app/machined/pkg/runtime/sequencer.go` | Reboot may replace boot, reboot and reset; reset and upgrade may replace boot only. `WithTakeover()` ignores the table: `Shutdown`, `Rollback` and ACPI cancel any running sequence, including an upgrade halfway through the installer. |
| `applyConfigMu` | `Server.ApplyConfiguration`, `TryLock` | Two apply-config calls on one node. Not a running sequence, not a read-modify-write that read the configuration before the lock. |
| `rollbackTimerMu` | `RollbackToConfigAfter`, `CancelConfigRollbackTimeout` in `v1alpha1_runtime.go` | The timer fields. Not the configuration write that the timer is meant to undo (issue #246). |
| etcd upgrade mutex | `tryLockUpgradeMutex` in `server/v1alpha1_server.go` | Two legacy upgrades checking etcd at the same moment, only when the request has neither `Preserve` nor `Force`; released when the RPC returns, before the node goes down. The node API always sends `Preserve: true`, and `LifecycleService` never takes it. |
| `LifecycleService` lock | `Service.lock` in `internal/app/lifecycle/lifecycle.go` | `LifecycleService.Install` against `LifecycleService.Upgrade`. Nothing else. |
| `DenyNewServices` | the first phase of `Sequencer.Upgrade` and a phase of `stopAllPhaselist` in `sequencer.go`; the flag in `internal/app/machined/pkg/system/system.go` | Services loaded or started by controllers and API calls while a sequence stops the node. Nothing clears the flag, so after a sequence that fails or is canceled past this phase no service can start until the next boot. `LifecycleService.Upgrade` does not set it. |
| Kubernetes Lease | `heimdallos-kubernetes-upgrade` in open PR #270 | Two `KubernetesUpgrade` runs. Not `talosctl upgrade-k8s`, which does not take it. |
| Quorum notes in etcd | open PR #280, `internal/app/machined/pkg/quorum/` | Two control plane nodes stopping at once, checked on the node. Until it merges, quorum checks run in the clients and in nodeapi, one node at a time. |

## 3. Priority pairs

From the history of HeimdallOS and Talos, in this order:

1. **Two writers of the system disk.** An installer from `LifecycleService.Upgrade` and one from `SequenceUpgrade`, an installer and a reset that wipes the disk, an installer and `Rollback`'s `Revert`. Their guards are disjoint, and the result is a bootloader or partition table written by two processes.
2. **Check and act on two nodes.** Two resets, two upgrades or two reboots of control plane nodes, each checked alone: both see every member healthy. The reset case is H1.4 (#77) and the reboot and upgrade case is issue #264; `220bcc280` and `39491075a` fixed the count of dead members, not the race.
3. **A takeover during a phase that ignores its context.** `Shutdown`, `Rollback` or ACPI while the upgrade runs the installer: the installer does not watch the sequence context, the takeover waits a minute, and the upgrade stops after the phase. Check what state the node is left in.
4. **try with any other writer of configuration.** A second apply in another mode, a slow write (both in #246), and every client that reads the active configuration, patches it and applies it with no-reboot. `951922dfb` added `applyConfigMu` after concurrent apply calls raced; `be6b96386` fixed a try rollback with no earlier configuration.
5. **Accepted, never run.** Any operation requested while another sequence holds the lock: the reply carries an actor ID, the node API answers `Accepted`, and nothing happens. For a staged upgrade the META tags are already written, so the upgrade happens at some later reboot.
6. **A cluster orchestration with a node operation.** `rotate-ca` or `upgrade-k8s` halfway through when a node reboots, resets or gets an apply-config. `544059c03` is the reference: rotate-ca switched the CA before the new talosconfig was saved, so a failure in the middle left no working credentials (H3.1, #243).

## 4. For each pair

There are 36 pairs of the nine operations and many are excluded quickly; do not skip the quick ones, write the guard and the line.

1. **Can both act on the same node or cluster at the same time?** If one excludes the other, name the guard from section 2 and the line where each operation takes it, and move on. A guard counts only if both operations take it on the path you are auditing: check every path in the table in section 1.
2. **Build the most hostile interleaving.** Write a table with a time column and one column per actor; every step carries a `path:line`. Put the second request where it hurts most: while the installer writes, between the quorum check and the action, between `RollbackToConfigAfter` and the write, after the reply but before the sequence takes the lock.
3. **Trace to the end.** Write the final state of the system disk and bootloader, META, the persisted and the active configuration, the try timer, etcd membership, the sequencer lock, the shutdown deadline, the running services, and what each API reply and node API status said. Compare with the two operations run one after the other in either order.
4. **Check both cluster sizes that matter.** A single control plane node, where any stop loses etcd, and three nodes, where the second concurrent stop does.

Then pick three to five triples that you judge riskiest and give the reason for each, for example: try mode, upgrade-k8s and a reboot; an upgrade, an ACPI shutdown and the shutdown deadline; a reset on one node, an upgrade on another and `EtcdRemoveMemberByID`; a staged upgrade, a reset of STATE and the next boot.

## 5. Sibling paths

Other audits ask whether one path is correct; this part takes two paths that users expect to agree and asks whether they do.

### The inventory

Confirm that each group still exists on `origin/main` and add new paths (a new node API kind, a new `talosctl` mode, an open pull request that adds one).

- **S1. Upgrade.** `talosctl upgrade` by default (`LifecycleService.Upgrade` plus `Reboot`), `talosctl upgrade --legacy` (`MachineService.Upgrade`), the node API kind `Upgrade` (`MachineService.Upgrade` after its own checks), the maintenance-mode upgrade.
- **S2. Staged against immediate upgrade.** When the node reboots, when the installer runs, what the reply and the documentation promise.
- **S3. apply-config modes.** auto, no-reboot, staged and try, through `talosctl`, through the node API kind `MachineConfig` (PR #293), and through the read-modify-write of upgrade-k8s and rotate-ca.
- **S4. Single node against batch.** `talosctl reset -n a,b` builds one `ResetPlan` from the facts of all targets (`reset_confirm.go`); the node API takes one node per object and checks it alone; a raw `MachineService.Reset` checks nothing on the node. The same for upgrade and reboot.
- **S5. Quorum checks.** `ValidateForUpgrade` in `internal/pkg/etcd/etcd.go` (every member started and healthy, refuse at exactly two members), `AssessEtcd` and `ResetPlan.Refusal` in `cmd/talosctl/pkg/talos/destructive/reset.go` (remaining members against quorum), `upgradeRefusal` in `internal/app/nodeapi/upgrade.go`, and the guard of PR #280.
- **S6. Reboot and rollback.** `talosctl reboot`, the node API kind `Reboot`, `Rollback`, and the reboot at the end of each sequence.

### The procedure

1. For each pair, write the joint contract: what a user sees either way, and which differences the documentation allows. Predict the two or three most likely differences (order of check and action, a guard on one side only, a reply that promises more than the node does).
2. Read both paths end to end and fill a table of observable steps, one row per step and one column per path: image pull, quorum check and its inputs, cross-node serialisation, lock on the node, when the reply is sent and what it says, services during the install, what is written to META and configuration, what happens when the sequencer is locked. Record every difference before reading explanations.
3. For each observable difference that nothing in the code or the documentation explains, build a witness: cluster size and state, the calls on each path, and the result on each side. A unit test with a fake machine (`internal/app/nodeapi/upgrade_test.go`, `server_internal_test.go`) or with the real `PriorityLock` and `runtime.Sequence` values (`v1alpha1_priority_lock_test.go`) is the cheapest witness.
4. Try to refute each finding by reading the code again: a second route that closes the gap, a precondition that the other path establishes elsewhere. A guard that one path does not need does not make the other path's guard redundant.
5. Classify what survives: a **confirmed divergence** (the witness breaks the joint contract), an **intentional divergence** (a documented decision; list it under "checked and clean" with the reference), or a **documentation gap** (the behaviour is right, the text that promises it is not).

## 6. Evidence that settles a finding

- **The lock and takeover rules** need no node: a test in the style of `v1alpha1_priority_lock_test.go` with `runtime.SequenceUpgrade`, `runtime.SequenceShutdown` and `runtime.WithTakeover()` shows `ErrLocked`, the canceled context of the running sequence and the takeover timeout. The test binary of `internal/app/machined/pkg/runtime/v1alpha1` links most of machined and needs several gigabytes of disk for the build; run it in a pod of the test cluster or on the project's runners ([running-e2e-on-runners](../running-e2e-on-runners/SKILL.md)).
- **Node API paths:** the fake machine in `internal/app/nodeapi/upgrade_test.go` records the request that reaches machined (for example `Preserve`, `Stage`, `Force`). A test that asserts only the reply text cannot notice that machined does something else; read what the fake hides.
- **try mode:** `TestApplyTry` and `TestApplyTryStacked` in `internal/integration/api/apply-config.go`; extend them with the second writer.
- **Quorum and concurrent stops:** `hack/heimdall/e2e-nodeapi-quorum.sh`, the TLA+ models in `verification/tla/` (`python3 -I verification/tla/run.py`), and for the reset check the configurations under `verification/tla/reset-quorum-guard/`.
- **Upgrades:** `hack/heimdall/e2e-nodeapi-upgrade.sh`, `RebootSuite` and `ResetSuite` in `internal/integration/api/` without `-test.short`.
- **Two operations on a booted node:** when the pair needs real timing (an installer that runs longer than the takeover timeout), start both commands from two terminals on a QEMU cluster, record the run with `asciinema rec`, and attach `talosctl dmesg` and the sequence events (`talosctl events`) that show which sequence held the lock.

A negative result counts only if the check could have found the defect: the test reaches the interleaving, and it fails when you remove the guard by hand ([testing-the-tests](../testing-the-tests/SKILL.md)).

## 7. Report

Report each finding in the code-review format, with the pair or the sibling group in front and the interleaving or the table in the evidence:

```markdown
1. `MAJOR` `internal/app/nodeapi/upgrade.go:85` (S2, staged against immediate): the node API says a staged upgrade waits for the next reboot, but machined reboots the node now.
   Why it matters: an operator who stages upgrades on three control plane nodes to reboot them later loses etcd at once.
   Evidence: `Stage` is documented in `internal/app/nodeapi/api.go:200` as "instead of rebooting now"; `Sequencer.StageUpgrade` in `v1alpha1_sequencer.go:387-407` ends with the phase `reboot`; `upgrade_test.go:127` asserts the reply text with a fake machine.
   Inherited from Talos: the sequence is the same in v1.15.0; the promise is ours.
```

End with what you checked and found clean, so that a negative result is visible: each pair with the guard and the line that excludes it, and each sibling difference you dismissed with its reason.

## Example: the upgrade paths on origin/main

Run on `origin/main` at `6d9d04d50` (2 January 2027), comparing the three upgrade paths (S1) and the reboot and reset pairs.
The table of observable steps, abridged:

| Step | `talosctl upgrade` (LifecycleService) | `MachineService.Upgrade` (`--legacy`) | node API `Upgrade` |
|---|---|---|---|
| Image pull | by the client on every node first (`cmd/talosctl/cmd/talos/upgrade.go:208`) | by machined before any check (`v1alpha1_server.go:546`) | by nodeapi after its quorum check (`upgrade.go:58`, `upgrade.go:72`, `machined_upgrade.go:27`), then by machined again |
| Quorum check | none on the node | `ValidateForUpgrade` under the etcd mutex unless `Preserve` or `Force` (`v1alpha1_server.go:555-575`) | `checkUpgradeQuorum`, then `Preserve: true` (`upgrade.go:162`) skips machined's check and mutex |
| Lock on the node | `Service.lock` (`lifecycle.go:188`) | sequencer lock, taken in a goroutine after the reply (`v1alpha1_server.go:621-627`) | as `--legacy` |
| Services during the install | running; the reboot is a separate call (`upgrade.go:244`) | stopped, drained and unmounted (`v1alpha1_sequencer.go:452-495`) | as `--legacy` |
| Reply when another sequence runs | not applicable | actor ID; `ErrLocked` only in the events | `Accepted` |

The differences led to these findings, each inherited from Talos `v1.15.0` unless it says otherwise:

- Pair A with A and C: `LifecycleService.Upgrade` takes only its own lock, so it can write the system disk while a `SequenceUpgrade` or a `SequenceReset` on the same node does; found by reading.
- Pair A with F and E: a shutdown or rollback during the installer cancels the upgrade context, which `RunInstallerContainer` ignores (`internal/pkg/install/install.go:91`); the takeover gives up after a minute (`v1alpha1_controller.go:130`), the upgrade stops after the phase (`v1alpha1_controller.go:363-366`) with the shutdown deadline disarmed, and the node stays up with its services stopped. A test of `PriorityLock` with the real sequence values shows the canceled context and the takeover timeout.
- Pair D with H: upgrade-k8s and rotate-ca read the active configuration, which during a try window is the tried one, and apply it with no-reboot, which cancels the rollback and persists it (`v1alpha1_server.go:286-288`, `312`); this is a fourth case for issue #246.
- S2: the staged upgrade of the node API, as in the report example above; this promise is HeimdallOS's own.
- S1 and S5: the node API checks quorum up to 30 minutes (`upgradeRun`) before the sequence starts and takes no cross-node lock; the legacy path checks right before it and holds the etcd mutex during the check. PR #280 moves the check into machined.
- Intentional: with five members and one down, `ValidateForUpgrade` refuses and `upgradeRefusal` allows, because three of five keep quorum; the rule is stated in the comment of `checkUpgradeQuorum`.

## Credits

The structure of part 1 (assume a defect exists, a priority list of pairs from the project's history, the three questions for each pair, a short list of chosen triples with reasons) is adapted from maypok86/otter, `.claude/skills/audit-feature-interaction/SKILL.md`, and the procedure of part 2 (the inventory of sibling groups, the joint contract, a side-by-side table of observable steps recorded before reading design rationale, "no witness, no finding", self-refutation, the classification into confirmed divergence, intentional divergence and documentation gap) from maypok86/otter, `.claude/skills/audit-sibling-divergence/SKILL.md` (commit `a02bef6083b536bd38aec4a7fc9e20d669ac0a9a`, Copyright 2023-present Alexey Mayshev and contributors, Apache License 2.0), and from ben-manes/caffeine, `.claude/skills/audit-sibling-divergence/SKILL.md` (commit `061f82c4baaf07f0469139e81fccb61800d626b2`, Copyright Ben Manes, Apache License 2.0), including caffeine's rule that differing guards need a comparison of reachable callers and its group of adapters checked against an external reference, which here is Talos `v1.15.0`.
This file changes them: the operations, guards, sibling groups and examples are HeimdallOS's.
Dropped because they do not apply to an operating system: the cache features, the executors and memory-model arguments, the generated node variants, the parallel group auditors with evaluator agents, and the report files under `.local/audits/`.
