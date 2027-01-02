---
name: verifying-findings
description: Gate every finding before it goes into a HeimdallOS code review - the reviewer self-checks it, then a separate verifier agent assumes the reviewer is wrong and tries to build a witness (a failing Go test in a scratch worktree, a -race run, a ctest suite, a scenario fault, the attacker position of design 0003), caps the severity when no witness exists, refuses to reverse a finding on weaker evidence than raised it, keeps the OS exceptions (a hang of PID 1 or an unbounded wait is a finding on structural evidence, state-dependent races count), and checks the ruled-out register. Use after code-review step 4 and after any audit skill, for every BLOCKER and MAJOR finding, including findings a person wrote that you relay. Not a way to find bugs; the review and audit skills do that.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Verifying findings

A review is worth reading only if every finding in it is true, and a reviewer is the worst judge of its own findings.
This skill is the gate between finding a problem and writing it into the review.
The reviewer first checks each finding against five questions, and then a separate verifier agent takes each serious finding, assumes that the reviewer is wrong, and tries to build a witness: a test, a run or an attack that fails on the reviewed commit.
A finding with a witness keeps its severity; a finding without one is capped, turned into a question or dropped, and the review says which.

The gate runs between step 4 and step 5 of [code-review](../code-review/SKILL.md), and after [auditing-concurrency](../auditing-concurrency/SKILL.md), [auditing-os-lifecycle](../auditing-os-lifecycle/SKILL.md), [auditing-privilege](../auditing-privilege/SKILL.md) and [checking-talos-compatibility](../checking-talos-compatibility/SKILL.md).
When a negative result is part of the evidence ("the race did not reproduce"), the four conditions of [testing-the-tests](../testing-the-tests/SKILL.md) section 10 decide whether it counts; this skill does not repeat them.

## 1. The reviewer's self-check

Before a finding leaves the reviewer, the reviewer answers five questions about it, each with a line of code or a command:

1. **The cited lines say what the finding claims.** Quote them from the reviewed commit with `git show <sha>:<path>`, not from memory or from the diff context. A function, field or flag that does not exist is the end of the finding.
2. **The trigger is reachable with legal input** from someone who can send it: a node API caller with a given role, the machine configuration, a `kubectl` user, a pod, a network peer, the boot or upgrade sequence.
3. **No guard on the path prevents it.** Read the callers two or three levels up, and the function bodies behind any comment that claims safety.
4. **It is not ruled out**: no entry of the register (section 7) matches it, and no accepted design in `docs/design/` documents it as intended.
5. **The consequence is observable**: a wrong result, a lost event, a crash, a hang, a leak, a secret in the wrong place, a break of Talos compatibility. "Fragile" and "could be cleaner" are not consequences.

A finding that fails one of them is dropped or rewritten as a question; it is not kept at a lower severity.
A finding that makes several claims is split, and each claim passes the gate on its own.

## 2. Hand each finding to a verifier

Every `BLOCKER` and `MAJOR` finding goes to its own verifier: a fresh subagent with no memory of the review.
Start all verifiers at once, one finding each; where you can, use a different model from the reviewer, because a model tends to agree with its own reasoning.
`MINOR` and `NIT` findings need only the self-check.

The verifier gets the finding (claim, location, trigger, consequence, severity), the reviewed commit, a worktree of that commit and this skill.
It does not get the reviewer's working notes or the pull request thread, so that it judges the code and not the argument.
It may read the description and the design documents after it has written its own first verdict, as the blind audit in auditing-concurrency does.
Give each verifier its own worktree, so that scratch tests of one do not leak into another:

```sh
git fetch origin pull/<number>/head:review-<number>
git worktree add --detach ../verify-<number>-<finding> review-<number>
```

```text
You verify one finding from a review of HeimdallOS at commit <sha>.
Assume that the reviewer is wrong. Your job is to find the guard, the caller
or the invariant that the reviewer missed, and, if you cannot, to build a
witness that fails on <sha>. Follow the verifying-findings skill, sections 3
to 7. Work only in the worktree <path>; do not push or comment anywhere.
Return: confirmed, rejected or unresolved; your severity; whether the change
introduced the defect; the evidence (the witness file, the commands and their
output); for unresolved, the one question or run that would settle it.
FINDING: <finding>
```

## 3. What the verifier does

**Re-read the code.** Quote every cited line verbatim from `git show <sha>:<path>`, with its line number.
Check the function names against `git grep` at the reviewed commit and the dependency versions in `go.mod`.
A comment that says a thing is safe ("only called from Run", "the caller holds the lock") is a claim to check in the function it names, not evidence.

**Trace the path.** Write the call chain from the entry point to the failing line, one `file:line` per hop, and list every condition on the way with the line that makes it true.
When the trigger needs several conditions, show that they can hold at the same time.
For a race, name the point where the object becomes reachable by a second actor: the controller is registered, the listener accepts, the goroutine starts, the resource is created.
Before that point nothing can race with the code, and after teardown has stopped every other actor, nothing can either; in between, it can.

**Argue as the author.** Write the strongest argument against the finding: the caller that never passes that value, the lock held further up, the finalizer that delays the teardown.
Then settle the argument with code.
An argument that the verifier cannot back with a line of code does not count, and neither does one the verifier can only back with a comment.

**Build the witness.** Use the cheapest evidence that can show the consequence:

| The finding says | The witness |
|---|---|
| A wrong result or an error on some input | A Go test in a scratch worktree that fails on the reviewed commit |
| A data race | `GOFLAGS=-p=2 nice go test -race -count=<N> -cpu=1,4 -run <Test> ./<pkg>/`, with N sized to the rate, as auditing-concurrency section 8 explains |
| A controller loses an event, stalls or retries too often | A ctest suite under `internal/app/machined/pkg/controllers/ctest/`, inside `testing/synctest` when time matters |
| Boot, shutdown, upgrade or recovery fails | A scenario in `tests/scenarios/` with a fault of the runner (`power.kill-node`, `proc.crash`, `disk.full`, `time.skew`, `net.partition`), or an `e2e-qemu` run, on the runners as running-e2e-on-runners describes |
| An attacker gets something | The attack from the position in the threat model table of `docs/design/0003-security-stand.md`, with only what that position starts with |
| A Talos configuration or client breaks | A configuration that `v1.15.0` accepts and the head refuses, or `make lint-protobuf` output, as checking-talos-compatibility describes |
| A hang or a deadlock | The wait without a deadline and without another wake-up, with lines; a goroutine dump from `go test -timeout 60s` if a test reaches it |

Name witness files `*witness*_test.go` so that nobody commits them by accident, and run them with `-count=1`.
When the finding says the change introduced the defect, run the same witness on the merge base too: a witness that also fails there makes the finding pre-existing, which code-review still reports but with that label.
Put the witness code into the verdict, so that the author can turn it into the regression test.
Remove the worktree when the verdict is written: `git worktree remove --force <path>`.
An `unresolved` verdict takes the cap of section 4 for the evidence that exists, and its question goes into the review.

**Price the severity on a real configuration.** A witness shows a mechanism; the severity is about what a user can reach.
HeimdallOS tests steer the schedule with instruments that can invent a consequence: `fakeMachine` in `internal/app/nodeapi/server_internal_test.go`, a fake clientset from `k8s.io/client-go/kubernetes/fake`, an in-memory COSI state, a `synctest` bubble with its fake clock, `-cpu=1`.
Use them to reach the path, then show that the real path behaves the same, or say what differs.
The instruments hide bugs as well: in the first round of PR #309, `fakeMachine.ImageList` ignored its argument, so the tests passed with a request that machined refuses.

## 4. Severity without a witness

The evidence decides the highest severity a finding may carry:

| What the verifier has | Highest severity |
|---|---|
| A witness that fails on the reviewed commit through the real path, or through an instrument shown not to create the consequence | `BLOCKER` |
| Structural evidence of a hang, a deadlock or an unbounded wait in the places section 6 lists, or a missing `recover` boundary in PID 1 (auditing-concurrency section 7) | `BLOCKER` |
| The output of a command that code-review step 2 or 3 requires: a new test that passes with the fix reverted, a missing design or `e2e-qemu` run, a license check failure | `BLOCKER` |
| A traced path with every condition quoted, but no witness | `MAJOR` |
| A reading without a traced path | a question, not a finding |

A witness that runs only with an instrument, and whose consequence the verifier could not confirm on the real path, caps the finding at `MAJOR`.
The cap applies to the consequence as well as to the mechanism: a per-connection API request is real, but how much load it adds depends on how often connections open, and that needs a measurement before it can block a merge.
State the configuration that reaches the finding separately from the harm within it; a non-default configuration does not lower the severity by itself.

## 5. Reversing a finding

Nobody drops or downgrades a finding on weaker evidence than the evidence that raised it.
This holds for the verifier, for the reviewer who reads the verdict, for the author's answer and for a later review round.
From the strongest to the weakest, evidence is: a witness through the real path; a witness through an instrument; a traced path with quoted lines; structural evidence; a reading or a claim.

- A finding raised by a reading falls to a quoted guard line that the reviewer missed.
- A finding raised by a traced path falls to a missed line on that path, or to a test that drives the traced path and passes, with a positive control that fails when the defect is planted.
- A structural finding about a hang falls only to the line that bounds the wait: a deadline, a cancelled context that reaches the call, or another wake-up that is guaranteed to come.
- A finding raised by a witness falls only when the witness is shown to be wrong: it does not reach the claimed path, it asserts something else, or it fails for another reason on the base as well.

These do not reverse a finding: "the caller normally prevents it", "the window is tiny", "it needs an unusual load", "upstream Talos has the same code", "the earlier review was clean", "the author says it is intended" without a design that says so, a code comment, and a failed attempt to build a witness.
A failed witness caps the severity (section 4); it does not refute the finding.
When a verifier first confirms a finding and later reverses itself, it writes the retraction out, with the new evidence, and the orchestrating reviewer rechecks that evidence against this section before accepting it.

## 6. What an operating system changes

Rubrics written for web services tell reviewers not to report denial of service, missing timeouts or problems that depend on state.
On a node these are often the worst bugs, so the gate keeps them:

- **A hang of PID 1, or any unbounded wait in machined, the sequencer, apid, trustd, nodeapi or a controller `Run` loop, is a finding on structural evidence.** A wait with no deadline and no other wake-up is enough; the verifier does not have to show that the wait starts on every run. A hung machined does not reboot, upgrade or reset, and the operator has to cut the power. HeimdallOS #21 (fixed in #31, `5ff785433`) is the model: reboot, shutdown and upgrade waited without limit on a hung NFS or RBD unmount, and `hack/heimdall/reboot-hung-nfs.sh` now checks it on every release candidate and on pull requests with the `reboot-hung-nfs` label.
- **A race that needs a particular state counts.** A node spends months in states that look rare in a test: mid-upgrade, with an etcd member being removed, with a volume between read-only and read-write. Talos `02473244c` is an example: a read-write mount request accepted a mount status that was still read-only in the middle of a promotion, and the consumer got a read-only mount.
- **One input that crashes or hangs a component is in scope.** Design 0003 leaves floods and resource exhaustion out of the security stand, but keeps "minimal inputs that crash a component"; one request, packet or object that stops a service is a finding.
- **A hung process that still looks healthy is a finding about the health check.** HeimdallOS #315: the apid health check only opened a TCP connection, and the kernel accepts connections for a process stopped with SIGSTOP until the backlog is full, so a hung apid stayed "healthy" for hours.

"Requires admin" remains a valid dismissal where the admin already owns the node: the machine configuration is trusted input, as the table in auditing-privilege says.
"Requires `os:reader`" is not: a reader is an attacker position in design 0003.

## 7. The ruled-out register

Decisions that a finding is not a defect are recorded in [ruled-out.md](ruled-out.md), next to this skill.
The register lives here, not in `heimdall`, because agents load it with the skill, and a ruling changes how reviews work rather than how the node works; a maintainer adds an entry through a pull request to this repository, with a link to the discussion or design that decided it.
Two other lists cover narrower cases and are not repeated: dependency advisories that do not affect the images go into `osv-scanner.toml` in `heimdall`, where each entry expires, and accepted breaks of Talos compatibility are listed in checking-talos-compatibility.

The verifier reads the register after it has written its first verdict, so that the register does not steer what it looks for.
An entry covers a finding only if all four of these match:

- **Mechanism**: the same code path or the same kind of step, such as the same privilege granted or the same missing check.
- **Consequence**: the same harm. The same mechanism with a worse consequence is a new finding.
- **Trigger**: an attacker position, input or event that the entry names. The same mechanism reached from a weaker position is a new finding.
- **Configuration**: the configuration and the versions the entry covers. A ruling based on a measurement covers only the conditions measured, and the entry says what they were.

A match goes into the review as one line under "Evidence checked", naming the entry; it is not a finding.
A partial match is not a match: name what differs and put the finding through the gate.
A ruling can be overturned by evidence that changes its consequence, trigger or configuration; such a finding says which entry it challenges and why, and a maintainer decides.

## 8. Report

Each finding that survives keeps the code-review format and gets one more line after "Evidence":

```markdown
   Verified: confirmed by `TestWitnessForgedSnapshotReachesBootstrap`, which fails on <sha> (code below).
```

Other forms are `Verified: structural (unbounded wait), no test reached it` and `Verified: traced path only, capped at MAJOR`.
A finding that became a question moves to a "Questions" list at the end of the review.
Add one line to "Evidence checked": `Gate: <n> findings raised, <n> confirmed, <n> capped, <n> turned into questions, <n> dropped`, followed by one reason for each dropped finding.
When nothing survives, the review says how many findings were raised and why each fell; it does not call the change clean.

## 9. Optional: a Stop hook that holds the reviewer to the gate

[review-gate-guard.sh](review-gate-guard.sh) blocks the end of a session once if a review file that the session wrote (`review-<number>.md`, as code-review step 6 names it) has a `BLOCKER` or `MAJOR` finding without a `Verified:` line, or has no `Gate:` line.
It fails open when `jq` is missing or the transcript cannot be read, and it lets the session stop on the second attempt, so it cannot trap a session.
Install it in the project or user settings:

```json
{
  "hooks": {
    "Stop": [
      { "hooks": [ { "type": "command", "command": "/path/to/skills/verifying-findings/review-gate-guard.sh" } ] }
    ]
  }
}
```

Set `REVIEW_FILE` to check one file by path instead of the files found in the transcript.

## Example: four findings from real reviews

These findings came from reviews of open pull requests in `heimdall`; each went through the gate at the commit it was written for.

1. **PR #237, commit `6a06d35ff`: "snapshots are encrypted but not authenticated, so anyone who can write to the bucket can plant a database that restore accepts."**
   The recipients in `internal/pkg/etcdbackup/encrypt.go` are age X25519 public keys, and `Restore` in `restore.go` passes the downloaded body straight to `decrypt`, whose only check is `age.Decrypt`.
   The witness encrypts a file with nothing but the public recipient and hands it to `decrypt` with the operator's identity; the file reaches the callback through which `talosctl bootstrap --recover-from s3://...` sends the snapshot to the node, so the test fails on `6a06d35ff`:

   ```go
   var forged bytes.Buffer
   require.NoError(t, Encrypt(&forged, strings.NewReader("attacker database"), []string{operator.Recipient().String()}))
   require.NoError(t, decrypt(&forged, []age.Identity{operator}, func(name string) error { b, _ := os.ReadFile(name); got = string(b); return nil }))
   require.NotEqual(t, "attacker database", got) // fails
   ```

   Confirmed, `BLOCKER`, with the trigger (write access to the bucket) stated apart from the harm. The sub-claim that the forged file also passes the etcd hash check had no witness and left the finding; the rest did not need it. The author later added an HMAC (`92740e2d6`).
2. **PR #309, first round: "`ImageList` sets the CRI namespace but no driver, so the driver is `CONTAINERD` and machined refuses the request."**
   `ContainerdInstanceHelper` in `internal/app/internal/ctrhelper/ctrhelper.go`, which `ImageService.List` calls, refuses exactly that pair. A test calling it with `{Namespace: NS_CRI}` got `InvalidArgument: cannot use CRI namespace with containerd driver`, and the control with `Driver_CRI` did not. No instrument was involved, and the PR's own tests had passed only because `fakeMachine` ignored the argument. Confirmed, `BLOCKER`.
3. **PR #279, commit `7716e30f5`: "`aggregatedTLS` runs for every new connection and reads the ConfigMap each time, and the client may wait up to 30 seconds."**
   `TLSConfig` in `server.go` calls `aggregatedTLS` from `GetConfigForClient`; without `AggregatorCA`, `aggregatorCAs` calls `ConfigMaps("kube-system").Get`, and `kube()` sets `config.Timeout = 30 * time.Second`. A witness with a fake clientset counted 50 API requests for 50 calls. The mechanism is confirmed; the harm depends on how often kube-apiserver opens new connections to the aggregated server, which nobody measured, so the finding stays `MAJOR`. The verifier also noticed that the Get uses the listener's context rather than the handshake's, and handed it back to the reviewer as a new lead.
4. **PR #309, second round: "without `apiVersion` and `kind`, `kubectl get images <name> -o yaml` will fail."**
   The reviewer wrote "I expect", and nobody ran it. With a reading and no traced path it went into the review as a question, which is what a reader would want; the author set both fields anyway.

## Credits

The verifier that treats the reviewer as fallible and runs what can be run, the rule that no finding is rated high without a witness and the medium cap, the reviewer's self-check whose failures are dropped rather than softened, pricing severity on a realistic configuration, and the reading order for design decisions are adapted from maypok86/otter, `.claude/agents/auditor.md`, `.claude/docs/finding-taxonomy.md` and `.claude/skills/review-change/SKILL.md` (commit `a02bef6083b536bd38aec4a7fc9e20d669ac0a9a`), Copyright 2023-present Alexey Mayshev and contributors, licensed under the Apache License 2.0.
The ruled-out register and its matching rule (same mechanism, consequence, trigger and configuration; measured rulings cover only their conditions; rulings can be overturned) and the Stop hook are adapted from ben-manes/caffeine, `.claude/docs/ruled-out.md`, `.claude/docs/finding-taxonomy.md` and `.claude/hooks/audit-report-guard.sh` (commit `061f82c4baaf07f0469139e81fccb61800d626b2`), Copyright Ben Manes, licensed under the Apache License 2.0.
This file changes them: the severities are those of code-review, the witnesses are Go tests, ctest, scenario faults and the design 0003 attacker positions, and the examples are HeimdallOS reviews. Dropped from the sources: the JVM and cache-specific rulings, the escalation to the user after three ambiguities, and the report file under `.local/audits/`, which a pull request review does not need.
The retraction rule, the rule that "unlikely in practice" does not dismiss a hang, the author-versus-reviewer debate and the lifecycle phases of a race follow ideas from masoncl/review-prompts, `kernel/false-positive-guide.md` and `kernel/callstack.md` (commit `5865de7c40414e157f688eb1e95914e3784f11bc`, MIT License, Copyright (c) 2025 Chris Mason); the text here is our own.
