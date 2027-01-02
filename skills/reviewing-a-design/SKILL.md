---
name: reviewing-a-design
description: Review a HeimdallOS design before anyone implements it - a document in docs/design of HeimdallOS/heimdall, or the design part of an issue or pull request. Checks the layer (node, cluster or outside) and the existing primitives that could already do the job, verifies every claim about current behaviour against the code on origin/main and Talos v1.15.0, gives each piece of state one authoritative writer, asks every user story for its API, failure behaviour and visible signal, and asks for upgrade, downgrade, version skew, the way back to Talos, a test plan that would fail without the feature, rollout and monitoring. Leads with a readiness verdict; findings carry severity and evidence. Use when a docs(design) pull request opens or changes, when an issue proposes how to build something, and before reviewing code whose design was never reviewed. Not for writing a design (writing-a-design-doc), not for whether the change belongs in HeimdallOS at all (weighing-a-change), not for the code (code-review).
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Reviewing a design

Maintainers object to the design of a change more often than to anything else, so HeimdallOS agrees on the design first, in `docs/design/` ([code-review.md, "Design first"](https://github.com/HeimdallOS/heimdall/blob/main/docs/process/code-review.md#design-first)).
A design review is worth as much as the questions it settles before code exists: which layer owns the feature, which state it adds and who writes it, what the user sees when it fails, and how a cluster upgrades into it and back out of it.
This skill is the reviewer's side of [writing-a-design-doc](../writing-a-design-doc/SKILL.md).
Whether the change belongs in HeimdallOS at all, and when, is the question of [weighing-a-change](../weighing-a-change/SKILL.md); run it first when nobody has, and do not repeat its scoring here.
The commands that prove compatibility with Talos are in [checking-talos-compatibility](../checking-talos-compatibility/SKILL.md); this skill asks whether the design answers those questions, and that skill checks the answers in code.

A review is advisory.
Maintainers accept a design by lazy consensus or, when someone objects, by a simple majority ([GOVERNANCE.md](https://github.com/HeimdallOS/heimdall/blob/main/GOVERNANCE.md)); a review by agents does not accept anything.

## Rules for the reviewer

- **Current code wins over prose.** A design's sentence about what the code does today is a claim; check it on `origin/main` and, for inherited behaviour, on `v1.15.0`. Neither a design, an issue comment nor a maintainer's memory counts as evidence.
- **Label what you write.** Keep facts (with the path and line), proposals, assumptions and open questions apart, and never present an assumption as a fact.
- **Report only what changes the design or makes it unsafe to ship.** A finding passes when the author would change the text if told, when you can quote the design and name the rule or show the code, and when a maintainer would not call it pedantic. A required answer that is missing passes too: name the section where it belongs.
- **Silence on an area the design does not touch is correct.** A design that stores nothing needs no migration; a design with no long-running process needs no health signal. Flag an area only when the design touches it and leaves the implementer to invent the answer.
- **Do not rewrite the document.** Give replacement text for the sections that need it, as a suggestion.
- **Do not reverse a finding without stronger evidence than the one that raised it.** "The author disagrees" is not evidence; a line of code or a test run is.
- Do not review a design that your own session wrote, and say at the top which model wrote the review.

## 1. Read before you judge

```sh
git -C <heimdall> fetch -q origin
gh pr view <number> -R HeimdallOS/heimdall --json title,body,files,headRefOid   # a docs(design) pull request
gh issue view <number> -R HeimdallOS/heimdall --comments                        # a design in an issue
git -C <heimdall> ls-tree --name-only origin/main docs/design/
```

Read the design in full, the issue it tracks, every design it cites or depends on (most node API work depends on [0001-kubectl-node-api.md](https://github.com/HeimdallOS/heimdall/blob/main/docs/design/0001-kubectl-node-api.md)), [ROADMAP.md](https://github.com/HeimdallOS/heimdall/blob/main/ROADMAP.md) and [docs/process/patch-series.md](https://github.com/HeimdallOS/heimdall/blob/main/docs/process/patch-series.md).
Then open the code that the design names, and the code it will change even if it does not name it.
Write one sentence that says what the design changes for a user.
If you cannot write it from the Summary, that is the first finding.

Search for competing work before you review the details; two designs for one problem go to the maintainers as one decision:

```sh
gh pr list -R HeimdallOS/heimdall --state open --search "<keywords> in:title,body"
gh issue list -R HeimdallOS/heimdall --state open --search "<keywords> in:title,body"
```

For a design in an issue, the "design" is the issue body plus the comments that answer its questions.
Review the decisions as they stand after the last comment, and attribute each to its author.

## 2. The right layer and the existing primitives

Ask early where the feature belongs, because a wrong answer here makes every later finding moot.
For HeimdallOS the layers are:

| Layer | Belongs here when | Where it lives |
|---|---|---|
| Upstream | the fix is generic to Talos, the kernel, a package or Kubernetes | a patch offered to `siderolabs/*` or the upstream project, classed and tracked as in patch-series.md |
| Node mechanism | only the node can do it: disks, boot, etcd membership, services, certificates on the node | a controller and resource in machined, a configuration document, the node API in `internal/app/nodeapi` |
| Cluster | it coordinates several nodes or needs cluster-wide state | Kubernetes objects, a cluster add-on, a controller that runs in the cluster and calls node mechanisms |
| Outside | it is policy, convenience or tooling | a client, a system extension, `hack/`, CI, another repository |

Weighing-a-change already asks whether a feature belongs in the base; here the question is narrower: given that it will be built, does each part of the design sit in a layer that can do it?
Typical mistakes: a cluster-wide decision (single use, quorum, ordering across nodes) made by one node's process; policy such as schedules or retention placed in machined; a node mechanism pushed into a client, so that other clients skip it (design 0001 puts the reset safety rules in the server for this reason).

Then ask whether something that exists already solves the problem, and check each candidate in code before you cite it:

- COSI resources and controllers in machined; META keys; configuration documents and their validation.
- Maintenance mode: machined accepts `ApplyConfiguration` and a few destructive calls from the reader role before the node is configured, "for maintenance only, verified in the handler" (`internal/app/machined/pkg/system/services/machined.go`), with its own certificates (`internal/app/machined/pkg/controllers/secrets/maintenance_root.go`).
- Joining: `trustd` issues certificates to nodes that present the machine token from `OSRoot` (`internal/app/trustd/main.go`, `tokenGetter`), and machined writes a Kubernetes bootstrap token Secret for kubelet bootstrap (`internal/app/machined/pkg/controllers/k8s/internal/k8stemplates/kubelet.go`).
- The node API pattern: generated read-only kinds and hand-written create-only actions (`internal/app/nodeapi/kinds.go`), roles in `register.go`, safety checks in the server.
- Kubernetes primitives: Secrets, Leases, CertificateSigningRequests, bootstrap tokens, the APIService of the aggregation layer.
- System extensions, for anything that does not have to be in the base image.

When the design builds a parallel mechanism next to one of these, it must say why the existing one does not do, in the Alternatives section.

## 3. Claims about existing behaviour

List every sentence that says what the code, the API or Talos does today: "X already exists", "X has no way to do Y", "X returns Z", "nodeapi never holds W".
Check each one and record the command and the line:

```sh
git grep -n '<symbol or string>' origin/main -- <paths>
git grep -n '<symbol or string>' v1.15.0 -- <paths>         # inherited behaviour
git show origin/main:<path> | sed -n '<from>,<to>p'
```

Mark each claim confirmed, wrong (with the line that contradicts it) or not checkable by reading, and then say which run would settle it.
A wrong claim that a decision rests on is a `BLOCKER`, because the decision has to be taken again.
Put the code evidence in the review comment, not in the design.

Examples from real reviews:

- Issue #308 asks whether nodeapi can read the running configuration through `machine.MachineService.MachineConfiguration`. There is no such RPC (`git grep -n 'rpc MachineConfiguration' origin/main -- api/` finds nothing). The running configuration is the COSI resource `MachineConfigs.config.talos.dev` with ID `v1alpha1`, marked `meta.Sensitive` in `pkg/machinery/resources/config/machine_config.go`, and `generatedKind` in `internal/app/nodeapi/kinds.go` drops every sensitive type.
- Design 0005 calls `taloscontainers` a containerd namespace. In the code it is a cgroup root, `constants.CgroupTalosContainersRoot`, inherited from `v1.15.0`; the containerd namespaces are `system` and `k8s.io`. A migration plan built on the wrong category would rename the wrong thing.

## 4. One authoritative writer for every piece of state

Make a table of every piece of state the design adds or changes, and fill it from the design, not from your guess:

| State | Stored in | Written by | Read by | After reboot, reset, upgrade, rollback |
|---|---|---|---|---|

"Stored in" is one of: memory of one process, an in-memory COSI resource, META, the STATE or EPHEMERAL partition, etcd through kube-apiserver, a client's file.
Then ask:

- Does each piece have exactly one writer, with every other component reading it? Two writers need a stated rule for who wins and a compare-and-swap on the version they read.
- Which other clients already write the same thing? Machine configuration is written by `talosctl`, Omni, the Cluster API providers, talm, the Terraform provider and machined's own try-mode rollback (`ApplyConfigurationRequest.Mode` `TRY`, `try_mode_timeout` in `api/machine/machine.proto`). A design that adds one more writer says how it detects an edit it did not make.
- Where does the state of an aggregated API object live? nodeapi has no store of its own: on `origin/main` the action kinds are create-only (`kinds.go`, `Verbs: []string{verbCreate}`) and return their status in the create response. A design that needs `get`, `update`, `watch` or an `observedGeneration` must name the store and say which control plane node's nodeapi writes it, because every control plane node serves the group.
- Is a decision that must be taken once for the cluster (a ticket redeemed once, a migration committed once) taken in one place? A value kept on one node cannot enforce "once" when a client may reach any control plane node.
- Is the artefact the next step depends on persisted before the irreversible step? PKI rotation wrote the new talosconfig only after nodes had switched CA, so any failure left no working client credentials (#243, fixed in `544059c03`).
- Does the design treat "not available" as "absent"? The machine CA controller saw no ClusterTrustBundles because the API was not served, concluded there were none, and left a bundle that came back after an upgrade (`6cc6acfbf`).
- Is a request kept only in memory while its effect outlives a reboot? An etcd leave request was an in-memory resource, so after a reboot the pending removal still committed (#250).

## 5. Every user story has an API, a failure behaviour and a visible signal

For each user story or goal, write three things from the design: the API, configuration or command that serves it; what happens when it cannot be served; and what the user sees then (the status phase and message, a condition, an event, an error with the node's name, a log line, a metric).
Flag a story with no design, and design with no story.
Check that each example works with the default configuration, and name every non-default setting it needs.

Issue #308 shows a gap of this kind: `ApplyConfigurationRequest` has the modes `AUTO`, `NO_REBOOT`, `STAGED` and `TRY`, and the issue's own discussion notes that a `kubectl edit` of a machine configuration object has no place to put the mode.
A user story "edit the configuration in try mode" therefore has no API yet; that is a decision for the author, not a detail for the implementation.

Signals matter because failures here happen out of sight.
An upgrade to a misspelled image was accepted and then failed in the background while machined retried the pull (`18cfaec5e`); a health check that only opened a TCP connection reported a stopped apid as healthy for hours (#315).
A design that adds a long-running process or a background action names the signal an operator watches to tell working from stuck.

## 6. Failure behaviour

For each dependency the design uses (machined over its socket, etcd, kube-apiserver, the discovery service, another node through apid, the network, the clock), ask what the design does when it fails, hangs or answers late:

- Does it fail closed, with an error that names the object, or does it proceed? When facts cannot be read, a safety check must not default to the permissive answer.
- What is left behind when it stops halfway, and does the next attempt finish or undo it?
- What happens when the node reboots or machined restarts in the middle?
- Does the same rule hold on the direct path to a node and on the aggregated path through kube-apiserver?
- When two clients act at once, or two control plane nodes serve the same request, what prevents both from succeeding?

The [auditing-os-lifecycle](../auditing-os-lifecycle/SKILL.md) skill lists the lifecycle classes (shutdown order and quorum, crash consistency, state that survives reboot, clock skew, PID 1); use its questions on the design when it touches boot, upgrade, reset, etcd, certificates or services.
For roles, secrets and new listeners, use [auditing-privilege](../auditing-privilege/SKILL.md).
One trap is specific to designs of node API kinds: the reader cluster role in `internal/app/nodeapi/register.go` grants `get` and `list` on `resources: ["*"]` in the group, so a new kind that carries secrets is readable by every reader unless the design says how it is excluded.

## 7. Upgrade, downgrade, version skew and the way back

The design's Compatibility section must answer these questions in words; checking-talos-compatibility then proves the answers in code.

- **Enablement.** Is the feature on by default, opt-in by a configuration document, or tied to a fresh install? Does enabling it change any existing default? Can it be disabled on a live cluster, and what state stays behind when it is? What happens when it is enabled again?
- **Upgrade.** What does a node see on its first boot after an upgrade from the previous HeimdallOS release and from Talos `v1.15.0`: no stored state, state in an older format, a configuration written for Talos?
- **Rollback.** After an A/B rollback to the previous HeimdallOS release, what does the old code do with the state the new code wrote to STATE, META or etcd? Was the path upgrade, rollback, upgrade considered?
- **Skew.** During a rolling upgrade some nodes run the old release and some the new; nodes that still run Talos do not serve `node.heimdallos.dev` at all (design 0001). Every control plane node serves the aggregated group, so requests during the upgrade land on old and new servers alike. What does each combination do?
- **The way back to Talos.** What must a user remove before moving a node back to Talos `v1.15.0`: documents Talos does not register, values it does not know, objects left in the cluster such as the APIService? A Talos node refuses a configuration with an unknown key or document kind, so the design says how the user gets a configuration Talos accepts.
- **The Talos contract.** New behaviour goes under new names (a new document, the `node.heimdallos.dev` API, a new resource type), never as a new field of an inherited document or message. A design that changes inherited behaviour needs an escape hatch that restores the Talos behaviour and a test that pins both.

A design that leaves any of these open while it touches the area is not ready; report the missing answer as a `BLOCKER`.

## 8. A test plan that would fail without the feature

For every goal and every failure path in sections 5 and 6, the Testing section names a test at a level that can see it:

| Level | Where |
|---|---|
| Unit or controller test | next to the package, run with `make unit-tests-race TESTPKGS=./<package>/...` |
| Integration on a booted cluster | `internal/integration/api` ([writing-an-integration-test](../writing-an-integration-test/SKILL.md)) |
| User scenario | `tests/scenarios` ([writing-a-scenario](../writing-a-scenario/SKILL.md)) |
| QEMU end to end | `hack/heimdall/e2e-*.sh` and the `heimdall-e2e-qemu.yaml` workflow ([running-e2e-on-runners](../running-e2e-on-runners/SKILL.md)) |

A change to boot, install, upgrade or reset needs a QEMU run in the plan; a cross-version claim needs an upgrade pair; a claim about a failure needs an injected failure.
Then ask of each planned test: would it still pass if the feature were removed, or if the failure path returned success?
A plan that only exercises the happy path, or tests that only check that a function is called, is a `MAJOR` finding; the [testing-the-tests](../testing-the-tests/SKILL.md) skill applies the same question to the implementation later.
A story without any test is a `BLOCKER` when the story is destructive or crosses versions.

## 9. Rollout and monitoring

Adapted from the Production Readiness Review of Kubernetes enhancement proposals; ask only what the design touches:

- How does an operator know the feature is in use on a node, and that it works for them? Name the resource, status field, condition, event or metric.
- Which signal tells the operator to roll back, and what is the rollback step?
- What does the feature do while kube-apiserver or etcd is unavailable, and when the node API of one node is unreachable?
- Does it add API calls, objects or object size? A request without a node selector fans out to every node through the aggregated API (design 0001), so per-node cost multiplies by the size of the cluster.
- Can it exhaust something on the node: memory in machined (PID 1), connections, disk on STATE or EPHEMERAL?
- In what order does it ship: which part can merge alone and be useful, and what stays behind a gate until the upgrade tests pass?

## 10. Write the review

Lead with a readiness verdict:

- **Ready for maintainers**: no blocking finding; questions may remain.
- **Needs revision**: blocking findings the author can fix in the text.
- **Blocked on decisions**: the design cannot move until the maintainers choose between named options. List each decision with the options and what follows from each.

Then the findings, most severe first, each with the section quoted, the rule or question it fails, the evidence (command and output, or path and line), and replacement text.

| Severity | Use it for |
|---|---|
| `BLOCKER` | a wrong claim about code that a decision rests on; a feature in a layer that cannot do it; state with no single writer; a missing answer on upgrade, rollback, skew or the way back; a break of the Talos contract without an escape hatch; a destructive or cross-version story without a test; a duplicate of another open design |
| `MAJOR` | a story without a failure behaviour or a visible signal; a test plan that would pass without the feature; no rollout or monitoring answer for a long-running part |
| `MINOR` | an undefined term, an internal name a maintainer cannot resolve, a section that contradicts another |
| `NIT` | wording; at most five, none when there are blockers |

When the verdict is "blocked on decisions", post only the design findings and say that wording comments wait until the design settles.
Post the review as one comment, on the pull request or on the issue:

```sh
gh pr review <number> -R HeimdallOS/heimdall --comment --body-file design-review-<number>.md
gh issue comment <number> -R HeimdallOS/heimdall --body-file design-review-<number>.md
```

Use this format:

```markdown
### Agent design review

Reviewed <design path at commit sha | issue #N as of comment date> with <model>, in a session independent of the author.
Readiness: READY FOR MAINTAINERS | NEEDS REVISION | BLOCKED ON DECISIONS

**Summary.** <One sentence: what the design changes for a user. One sentence: the main risk.>

**Decisions the maintainers must take.**
1. <question>: <option A, consequence>; <option B, consequence>. Reviewer's recommendation: <one line>.

**Findings.**
1. `BLOCKER` §<section>, "<quote>": <what is wrong>.
   Evidence: <command and output, or path:line>.
   Suggested text: <replacement>.

**Checked and found clean.**
- Claims about current behaviour: <n> checked, <n> confirmed (<list>).
- Layer: <one line>.
- Not checked: <what needs a run, and which run>.
```

A negative result has to be visible: list every question from sections 2 to 9 that you asked and that the design answers, in one line each.

## Credits

The layer test, the rule of one authoritative writer per state, the readiness verdict and the questions on upgrade, downgrade, skew and rollback are adapted from kubernetes-sigs/dra-driver-nvidia-gpu, `.agents/skills/dra-proposal-and-design-review/SKILL.md` (commit `a624b6ac73a97dfb4a2fc9fab2b5aa19967f3b7e`), Copyright The Kubernetes Authors, Apache License 2.0.
The check that every user story has an API, a failure behaviour and a visible signal, the default-configuration check, the rule to verify claims about existing behaviour against the code, the filter for which findings to report and the rule to hold wording comments during a redesign are adapted from kubernetes-sigs/kueue, `cmd/experimental/skills/kep-review/SKILL.md` (commit `c3f077107074f4c41b28916997d192f858a60388`), Copyright The Kubernetes Authors, Apache License 2.0.
The calibration rule (silence on an untouched area is correct), the failure-mode question per dependency and the test that a plan must fail without the feature are adapted from spf13/go-skills, `go-spec-reviewer/SKILL.md` (commit `9b389abc82dc6ce36c8eae1e8488e96bb64df025`), Apache License 2.0.
The rollout and monitoring questions follow the Production Readiness Review questions of the Kubernetes enhancement proposal template, kubernetes/enhancements `keps/NNNN-kep-template/README.md` (commit `f14d7a29aef265cbe175e3fc7108366015163004`), Apache License 2.0.
This file changes them: the layers, primitives, state stores, examples and tests are those of HeimdallOS.
We dropped the parts that do not apply to an operating system built on Talos: DRA feature-gate versioning and graduation stages, GPU and ComputeDomain specifics, Go idiom and Cobra checks, Kueue's KEP file rules and the cloud-provider scalability questions.
