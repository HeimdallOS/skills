---
name: auditing-concurrency
description: Audit the concurrency of a Go change in HeimdallOS blind - from the diff and the code only, without the pull request description, design or author comments - covering COSI controller loops (events, backoff, stale and misordered reads, output ownership, blocking), goroutines and channels, locks, shared state, panics in PID 1 and services, with a written goroutine timeline and evidence from -race runs, stress, deterministic interleavings and ctest suites. Use when a diff adds or changes a controller Run loop, a goroutine, a channel, a mutex, an atomic, a timer or retry, a Close or Stop method, or code that runs in machined; run it as a separate subagent from code-review step 4 item 3. Not for single-goroutine logic or for style.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Auditing concurrency

A concurrency bug in HeimdallOS rarely shows up in review as wrong code; it shows up as a node that stops reconciling, a reboot that hangs, or a race report that kills `machined`, which is PID 1, and with it the kernel.
The author of a change knows why each line is safe, and a reviewer who reads that reasoning first tends to accept it.
This audit therefore runs blind: the auditor forms findings from the diff and the code before reading what the author says about them.
It plugs into the `code-review` skill as the concurrency part of step 4, item 3 ("Correctness"), and its findings use the same severities and format.

## How to run it blind

Run the audit as a separate subagent that receives only two things: the diff and a worktree of the code at the reviewed commit.

```sh
gh pr diff <number> -R HeimdallOS/heimdall > ../blind-<number>.diff
git fetch origin pull/<number>/head:review-<number>
git worktree add --detach ../blind-<number> review-<number>
```

Give the subagent this skill, the path of the diff and the path of the worktree, and nothing else: no pull request number, title or description, no linked issue, no design document, no review thread, no summary of your own opinion.
The subagent may read any Go file in the worktree, including callers and callees of the changed code and the COSI runtime in the module cache (`go list -m -f '{{.Dir}}' github.com/cosi-project/runtime`).
It must not read `docs/`, `AGENTS.md`, `CLAUDE.md` or `*.md` files of the change, and must not run `git log` or `git show` on the pull request commits, because commit messages carry the author's reasoning.
A code comment that claims something is safe ("no mutex needed", "only called from Run") is a claim to check, not evidence: in Talos `dedb7a96c` goroutines wrote distinct keys to one map next to a comment saying no mutex was needed, and Go maps are not safe for concurrent writes even with distinct keys.

After the subagent returns its findings, the orchestrating reviewer reads the description and the design and checks each finding against them.
A design document can turn a finding into a documented limitation; it cannot refute a timeline.
Nobody drops a blind finding without evidence stronger than the evidence that raised it: a test that runs the claimed interleaving and passes, or a line of code the auditor missed.

## What counts as a finding

A finding is a concrete interleaving that ends in a wrong state, a leak, a lost event, a panic or a hang, written as a timeline (below) with file and line for every step.
For deadlocks and hangs, a structurally possible path is enough: a wait without a deadline, a blocking send nobody is guaranteed to receive, two locks taken in opposite orders.
Do not dismiss a race or a deadlock because the window is small or the load that triggers it is unusual; a node runs for months and a burst of uevents or netlink messages is normal.
For every other class, the finding needs either a failing test or a path through the code that a reader can follow without assumptions.
A suspicion that meets neither bar goes into the review as a question.

## 1. List the concurrent actors and the shared state

Before judging any line, write down what runs at the same time as the changed code:

- the controller's own `Run` goroutine, and every goroutine it starts (watchers, probes, workers);
- other controllers that read or write the same resource types;
- gRPC handlers in `machined` and `apid`, HTTP handlers in `nodeapi`, and the sequencer tasks in `internal/app/machined/pkg/runtime/v1alpha1/`;
- the COSI state server, which marshals resources for `talosctl get` and the API while controllers run;
- timers, tickers and callbacks from libraries (netlink, inotify, `miekg/dns`, client-go informers).

Then list every variable, struct field, map, slice, channel and resource that more than one of them touches, and for each one the lock, atomic or channel that orders the accesses.
A variable whose accesses share no common lock is a candidate; so is a variable guarded by a lock on one path and by an atomic on another.

## 2. Write the timeline

For each candidate, take two actors and write their steps side by side, one step per line, with the file and line of each step.
At every step of one column, ask what the other column could be doing at that moment; the answer is anything in its own code, unless a lock, a channel or a happens-before edge in the Go memory model forbids it.
Look for one order that produces a wrong result, and write it down:

```text
goroutine A: backup controller Run loop        goroutine B: COSI runtime
---------------------------------------------  ------------------------------
job ends with an error; ctrl.job = nil
arms the retry timer
                                                machine config changes
                                                event sent on r.EventCh()
wakes on <-r.EventCh()
sees ctrl.job == nil and starts a new job
-> the retry timer is ignored; every event starts a full snapshot and upload
```

This is a real finding from the review of HeimdallOS PR #237 (`internal/app/machined/pkg/controllers/etcd/backup.go` on the pull request branch, before the author fixed it): after a failed run the job field was cleared, and the next controller event started a job at once, so a configuration or volume event skipped the backoff. In your own timelines, put the file and line next to every step.
A timeline that needs two lock releases and reacquisitions is fine; one that needs a step the memory model forbids is not, so say why each step is legal.
If the timeline depends on a lock that is dropped and taken again, every check done before the drop is stale after it.

## 3. COSI controllers

Controllers live in `internal/app/machined/pkg/controllers/<area>/` and are registered in `internal/app/machined/pkg/runtime/v1alpha2/v1alpha2_controller.go`.
The runtime wakes a controller through `r.EventCh()` whenever any input changes, coalesces events, and restarts `Run` with an exponential backoff when it returns an error.
The COSI runtime recovers a panic in `Run` and turns it into a restart; it does not recover panics in goroutines that `Run` starts.

Ask each of these questions of a changed controller, and settle each with a line of code or a ctest suite:

1. **Every event is a full reconcile.** Does one pass read all inputs and compute all outputs, whatever woke it? A loop that handles "the event that arrived" instead of the current state loses information, because events are coalesced. An inner loop that consumes `r.EventCh()` must call `r.QueueReconcile()` or reconcile again before it returns; otherwise the change that woke it is never handled.
2. **A failure of one item does not stall the others.** Does the loop `return err` when one mount, route or peer fails? That parks the whole controller in restart backoff (up to about 90 seconds) and it stops reacting to events: Talos `be1c3f51a` (one busy unmount stalled every mount and the shutdown teardown) and `a9a62344d` (one rejected route blocked every other route). The fix pattern is to log, keep the finalizer, and retry the item from inside the loop with a timer.
3. **The backoff survives unrelated events.** Is the backoff state created once outside the loop (Talos `f74a805bb` created it inside, so it reset every pass), advanced only when the retry timer fires (Talos `74034bd55`: every wakeup called `NextBackOff()`, and eleven wakeups a second pushed the retry out by half a minute), and kept when an event arrives after a failure (the PR #237 finding above)? `internal/app/machined/pkg/controllers/network/bgp.go` shows the pattern that holds: a `retryCh` armed only when it is nil, reset only after a pass that succeeds, and `r.ResetRestartBackoff()` after a good pass.
4. **Reads are current and in the right order.** Does the pass act on a value read earlier in a different pass, or cached in a controller field across passes? When a decision depends on an owner or a validity record (a lease, a lock, a generation, a boot ID) and on records written under it, read the owner first and the records second; read the other way round, the records may belong to an owner that expired between the two reads. The same applies to a resource read before a `Modify` that assumes it has not changed.
5. **Each output has one writer.** Is the output declared `controller.OutputExclusive`, or `controller.OutputShared` with each controller touching only its own resources? Two controllers that create the same IDs race: Talos `1f576d448` (two callers created the same temporary `VolumeConfig` ID and ignored the conflict, so one could attach to the other's half-torn-down config and hang) and `43f4e317f` (two controllers created volume configs independently, so partitions could be created in the wrong order).
6. **Outputs the controller no longer produces are removed.** Does each pass start with `r.StartTrackingOutputs()` and end with `safe.CleanupOutputs`, or remove stale outputs by hand on every path, including early returns and the empty-input case? A `continue` or `return nil` between the two skips the cleanup for that pass.
7. **Nothing blocks the loop.** Is there any call in `Run` without a deadline that can wait for something outside the controller: an informer sync, a network call, a channel another controller fills, a lock held by an API handler? Talos `0b7fc7cdf`: `WaitForCacheSync` ran inside the loop and waited forever for a node name that did not exist, so the controller could not react to the hostname change that would have fixed it.
8. **Resources from the state are immutable.** Does the code change a map, slice or pointer it got from `safe.ReaderGet*` or `safe.ReaderList*` without a deep copy? The state server may marshal the same object at that moment: Talos `99da7f27f` called `SetNamespace` on maps shared with a resource the API was listing.
9. **The controller does not depend on another controller's timing.** Does it assume another controller has already run, or has not yet run? Dependencies go through inputs and finalizers (`controller.InputDestroyReady` to wait for teardown), not through order of registration.

**Evidence with ctest.** `internal/app/machined/pkg/controllers/ctest/` runs the real COSI runtime on an in-memory state. A suite that creates inputs in the order of the timeline, makes the dependency fail, and asserts with `ctest.AssertResource`, `ctest.AssertNoResource` or `rtestutils.AssertResources` is the strongest evidence for questions 1 to 6. To prove a backoff or a retry interval without real waiting, run the suite inside `testing/synctest` as `internal/app/machined/pkg/controllers/cri/image_gc_test.go` does: create the controller inside `synctest.Test`, call `suite.SetT(t)`, and advance the fake clock with `time.Sleep` and `synctest.Wait()`. `DefaultSuite.Timeout` bounds the whole test context (3 minutes by default); a short timeout that a slow runner exceeds is a test bug of its own (HeimdallOS #189).

## 4. Goroutines and channels

For every `go` statement and every channel operation in the diff:

- **Who waits for the goroutine?** `cancel()` is not a stop. Something must wait for the goroutine to return (a `sync.WaitGroup`, `errgroup`, a done channel) before the owner reports that it has stopped: Talos `8ad52d6dd` cancelled router advertisement senders without waiting, and a sender logged after its test had finished.
- **Can a send block forever?** A send on a full or unbuffered channel inside a goroutine that `Close` waits for must also select on a done channel or `ctx.Done()`. A non-blocking send that drops the value must not drop the last event of a burst; a coalescing channel needs one slot of buffer.
- **Does every `select` in a loop include `ctx.Done()`?** So does every sleep: Talos `b4f81860e` slept the full probe interval before it noticed the stop, and `b8163762c` left an in-flight health check blocked in a read after `Close`. Replace `time.Sleep` with a `select` on a timer and the context.
- **Can a channel be closed twice, or sent on after close?** Look for two paths that both call `close`, and for a sender that is not the owner of the channel. `sync.Once` or a single owner settles it.
- **Is `WaitGroup.Add` called before the goroutine starts and before `Wait` can run?** An `Add` inside the goroutine, or after `Wait` has begun, lets `Wait` return early. `wg.Go` (Go 1.25 and later, used in `ctest.go`) avoids the problem.
- **Does the goroutine outlive its context?** Teardown that reuses a context that is already cancelled does nothing: Talos `07f78182c` unlocked an etcd lock with a cancelled context and left it held for the lease TTL. Teardown needs a fresh context with its own deadline.
- **Timers.** `if !t.Stop() { <-t.C }` blocks forever when the channel was already drained (Talos `01d8b897c`). A `time.After` in a loop allocates a timer per pass; that matters only in hot loops.

**Evidence.** `go.uber.org/goleak` is already a dependency; add `t.Cleanup(func() { goleak.VerifyNone(t) })` as `internal/pkg/dns/proxy/proxy_test.go` does, and test `Close` while a call is in flight, not only on an idle object. A goroutine dump from a hung test (`go test -timeout 60s` prints all stacks when it fires) shows what is blocked where.

## 5. Locks

- **Order.** List every pair of locks the change takes while holding another. Two paths that take them in opposite orders are a deadlock; that is structurally possible evidence and enough for a finding.
- **Held across blocking work.** Is a mutex held across I/O, a gRPC or etcd call, a channel send, `wg.Wait()`, or a callback into code the package does not own? The callback can call back into the package and take the same lock (Go mutexes are not reentrant), or block on something that waits for this lock.
- **Lock and channel cycles.** A goroutine that holds a lock and sends on a channel, while the receiver needs the same lock before it receives, deadlocks without a second mutex. Draw the cycle: lock, channel, goroutine, lock.
- **Pointers that escape the lock.** Does a getter return a pointer into shared state under `RLock`, which the caller reads after unlock? Talos `26cebd683` did that in the block device inotify watcher; in the race build `machined` is PID 1, so the race report killed init and panicked the kernel.
- **Unlock on every path.** An early `return` or a panic between `Lock` and a manual `Unlock` leaves the lock held; prefer `defer` right after `Lock`, and check the order of defers when cleanup needs the lock.

## 6. Shared state

- A map written from more than one goroutine needs a lock, even for distinct keys.
- A field read with `atomic` on one path and written under a mutex on another has no common synchronisation; pick one.
- Several fields that must change together (a state and the handler it selects, a flag and the value it guards) need one critical section; two atomics do not make a pair atomic.
- A struct that contains a `sync.Mutex`, `sync.WaitGroup` or `atomic` value must not be copied after first use; `go vet` (the `copylocks` check) catches value receivers and copies in range loops.
- A check followed by an action on shared state, with the lock released between them, is a time-of-check to time-of-use race, whatever the check returns.
- A value sent on a channel or stored in shared state must not be changed afterwards by the sender: Talos `ea2aa0611` edited a metadata pointer after sending it.

## 7. Panics in PID 1 and in services

`machined` is PID 1. An unrecovered panic in any goroutine of it ends init and the kernel panics, so the node reboots.
`internal/app/machined/main.go` recovers panics only in the main goroutine; the COSI runtime recovers panics only in controller `Run`; the goroutine service runner (`internal/app/machined/pkg/system/runner/goroutine/goroutine.go`) recovers only in the goroutine it starts for the service.
Every other goroutine is unprotected: goroutines a controller starts, goroutines a library starts per request (`miekg/dns` serves each query in its own goroutine without a recover), and goroutines of services that still run inside PID 1 as goroutine runners, such as `registryd` (`internal/app/machined/pkg/system/services/registryd.go`).

The finding is the missing boundary, not a panic you can reach today.
When code in PID 1 handles requests, packets or events in goroutines that nothing recovers, report a `MAJOR` finding for the missing `recover` at the entry of that goroutine (the handler, the callback, the worker), even if every input you try is handled without a panic.
Do not clear it by showing that malformed input is rejected early: the handler chain behind the boundary (caches, lookups, other handlers, future changes) can panic on a nil pointer or an index, and one pod's query then reboots the node.
The recover logs the panic with its stack and fails only that request.

For every goroutine the change starts in a package that `machined` imports, ask what happens when it panics on a nil pointer, an index out of range, or a malformed input from the network or a user object.
Talos `8f8a19345` is the reference: a broken user Secret crashed a goroutine of the ServiceAccount controller; the fix recovers per work item and per goroutine and treats the broken object as outdated.
A `recover` must log the panic with its stack, count it, and leave the shared state consistent: release the lock, finish or undo the half-written change, wake the waiters.
Evidence is a test that feeds the malformed input or injects a panic into the handler and asserts that the caller gets an error and the process keeps running.

## 8. Evidence that settles a finding

Use the cheapest evidence that can show the bug, and say which one you used.

- **Race detector, repeated.** Run the packages the change touches:

  ```sh
  GOFLAGS=-p=2 nice go test -race -count=<N> -cpu=1,4 -shuffle=on -run '<TestName>' ./internal/app/machined/pkg/controllers/<area>/
  ```

  Choose N from the rate you need to exclude. Zero failures in N runs only shows, at 95% confidence, that the failure rate is below about 3/N: zero in 20 still allows 15%, zero in 300 allows 1%. To reproduce a flake with a known rate p, N = 3/p runs find it with 95% probability (for the 28 failures in 200 runs of `TestDummyAlias` in HeimdallOS #273, about 20 runs). `-cpu=1,4` runs every test with GOMAXPROCS 1 and 4, which change scheduling more than repetition does. The CI equivalent is `make unit-tests-race TESTPKGS=./internal/app/machined/pkg/controllers/<area>/...`; a package of ctest suites takes minutes, so run it in a pod of the test cluster, not on a laptop.
- **Stress under load.** A test that passes on an idle machine may fail on a loaded runner. Run the test with `-count` while other packages build (`-p` above the number of CPUs), or with `stress` from `golang.org/x/tools/cmd/stress` if it is installed.
- **A deterministic interleaving.** Where the timeline has a point the test can control (a fake client that blocks until the test releases it, a hook channel, a `synctest` bubble with a fake clock), write a test that forces the bad order every time. This is the best evidence, because it fails on every run without the fix.
- **A ctest suite that reproduces the event order** of the timeline, for controller findings (section 3).
- **Structural evidence** only for deadlocks and hangs: the lock cycle or the unbounded wait, with lines. Say that no test reproduced it and what a test would need.

A negative result counts only if the check could have found the defect: the test reaches the interleaving (check with a temporary log line or coverage), it ran enough times for the rate you claim, and the same harness fails when you plant the bug by hand (the `testing-the-tests` skill explains how).

## 9. Report

Report each finding in the `code-review` format, with its timeline in the evidence.
Data races, deadlocks, lost events that leave a resource stale, goroutine leaks in long-lived code, and unrecovered panics in PID 1 are `BLOCKER`.
A controller that recovers only after an unrelated event, a retry storm bounded by the restart backoff, or a leak bounded by process lifetime outside PID 1 is `MAJOR`.
A lock held longer than needed without a blocking call, or a missing `goleak` check on a new goroutine, is `MINOR`.

```markdown
1. `BLOCKER` `internal/app/machined/pkg/controllers/etcd/backup.go:<line>`: an event after a failed run starts a new job at once and skips the retry backoff.
   Why it matters: every machine config or volume event retries a full snapshot and upload.
   Evidence: the timeline below, with a line for each step; a ctest suite in a synctest bubble that fails a job, updates the config and asserts that no second job starts before the retry interval fails on the reviewed commit in <n> of <n> runs.
   <timeline>
   Fix: keep the armed retry timer when an event arrives, and start a job only when no retry is pending.
```

End with a short list of what you checked and found clean, so that the negative result is visible:

```markdown
**Checked and clean.**
- `<file>` Run loop: every select includes `ctx.Done()`; the uploader goroutine is joined before `Run` returns (`<file>:<line>`).
- Shared state: `<field>` is written only by `Run`; no other goroutine reads it.
- `go test -race -count=<N> -cpu=1,4 -run <Test> ./internal/app/machined/pkg/controllers/<area>/`: passed.
```

## Credits

The blind reviewer role, the rule that the auditor defers reading design rationale, the split of liveness defects into those the documentation forbids and those legal behaviour causes, and the questions on lifecycle, state machines, reentrancy and panic safety are adapted from maypok86/otter, `.claude/skills/review-change/roles/blind-concurrency.md` and `.claude/skills/audit-liveness`, `audit-lifecycle`, `audit-state-machine`, `audit-reentrancy`, `audit-panic-safety` (commit `a02bef6083b536bd38aec4a7fc9e20d669ac0a9a`), Copyright 2023-present Alexey Mayshev and contributors, licensed under the Apache License 2.0; otter adapted them from ben-manes/caffeine, Copyright Ben Manes, Apache License 2.0. This file changes them: the questions are rewritten for COSI controllers, machined and HeimdallOS bugs.
The method of writing two execution paths side by side, lockset reasoning and the rule not to dismiss a race for a small window come from the ideas of masoncl/review-prompts, `kernel/subsystem/locking.md` (commit `5865de7c40414e157f688eb1e95914e3784f11bc`, MIT License, Copyright (c) 2025 Chris Mason); the text here is our own.
