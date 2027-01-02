---
name: weighing-a-change
description: Decide where a proposed change pulls HeimdallOS in the long run and how urgent it is - check the hard stops (Talos compatibility, duplicates, no reproduced problem, missing design), ask whether it belongs in the base or outside it and whether it is mechanism or policy, measure its lifetime cost in review hours and upstream rebase exposure, score value against cost, and answer do now, reshape, schedule, park or decline with the reason. Use when triaging a new issue or proposal, before writing a design, when two pull requests solve the same problem, when a pull request adds a configuration field, a document, a service or a dependency to the base, and in the monthly roadmap review. Not a code review; use code-review for the code itself.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Weighing a change

HeimdallOS is kept by a few maintainers, while agents produce code much faster than people can review it and carry it through Talos releases.
Writing code costs almost nothing here; review hours and every future rebase onto a new Talos release are what we run out of.
This skill decides, before anyone reviews a line, whether a change belongs in HeimdallOS at all, in which layer, and in what order.
Its answer is advice to the maintainers, who decide under [GOVERNANCE.md](https://github.com/HeimdallOS/heimdall/blob/main/GOVERNANCE.md).

Read these first, on `origin/main` of `heimdall`:

- [ROADMAP.md](https://github.com/HeimdallOS/heimdall/blob/main/ROADMAP.md): what the maintainers agreed to do, in order.
- [docs/process/patch-series.md](https://github.com/HeimdallOS/heimdall/blob/main/docs/process/patch-series.md): the "outside by default" rule and how rebase exposure is measured.
- [docs/process/code-review.md](https://github.com/HeimdallOS/heimdall/blob/main/docs/process/code-review.md), the "Design first" section.
- The design documents in `docs/design/`, above all [0001-kubectl-node-api.md](https://github.com/HeimdallOS/heimdall/blob/main/docs/design/0001-kubectl-node-api.md).

## What can end the project

Every decision below answers one of three ways in which a fork like this one dies.
None of them is a missing feature.

1. **The fork can no longer take in a Talos release cheaply**, so security fixes arrive late or not at all. Android carried so much out-of-tree kernel code that security fixes took up to 18 months to reach phones, until Google moved vendor code behind a stable interface (GKI). Only about 16% of hard forks with an active upstream ever merge from it again.
2. **The base grows until nobody can reason about it.** Complexity grows unless work is spent to reduce it (Lehman's second law), and it grows from many small changes that each looked harmless (Ousterhout). Agents make such changes faster than people do.
3. **Users stop trusting upgrades, resets and compatibility.** In a study of upgrade failures in distributed systems, 67% were catastrophic and 63% were not caught before release; most came from data that one version wrote and the next one read differently (Zhang et al., SOSP 2021).

A change that answers none of the three needs a strong reason to be done now.

## Principles

Each principle is followed by the test that applies it.

1. **The base holds only what cannot work outside it.** Would leaving it out of `machined` and `pkg/machinery` make the function impossible, or only less convenient? Convenience loses. The outside options are an extension, a separate service, a cluster add-on, a client, a new API group in new files, a build input. (Liedtke's minimality principle; the end-to-end argument; patch-series.md.)
2. **Mechanism in the node, policy outside it.** The node offers mechanisms: take an etcd snapshot, restore one, report health, upgrade with rollback. Schedules, retention, destinations, export formats and hardening profiles are policy, which changes faster than the node and belongs where it can change without a release of the OS.
3. **The Talos contract is the stable interface.** The machine configuration schema and its meaning, the gRPC API, `talosctl` behaviour and the upgrade path from Talos are frozen. Everything behind them may change, including a clean-room rewrite under Apache-2.0.
4. **Compatibility is observable behaviour, and only a test protects it.** Users depend on every observable behaviour (Hyrum's law). A compatibility claim without a test that runs the same configuration on Talos and on HeimdallOS is an opinion.
5. **Diverge only under a new name, with Talos behaviour as the default.** New behaviour goes into a new configuration document or the `node.heimdallos.dev` API, never into a new field of an inherited Talos document such as `v1alpha1` `machine.*`: Talos can add a field with the same name and another meaning, and a Talos node refuses a configuration with an unknown field. A change to an inherited behaviour needs an accepted design, a documented way back, and a test.
6. **Every patch to inherited code is debt with a measured interest rate.** The rate is how often upstream edits the files the patch touches. Each patch has a class (temporary until upstream takes it, HeimdallOS-only, or incompatible) and an exit condition. Offer generic fixes upstream.
7. **Upgrade, rollback and reset come before features.** A change that touches data on disk, stored resources or a serialized format brings a test that upgrades across versions and rolls back.
8. **Every setting and every piece of stored state is a permanent cost.** Most configuration parameters are rarely set by anyone, and many configuration errors come from defaults that were kept (Xu et al., FSE 2015). The default answer to a new setting is "detect it" or "put it in an extension".
9. **Deleting is real work.** Shrinking the diff from the pinned Talos tag counts as progress and is planned like a feature. The removal of the hypervisor, with its return as an extension, is the model.
10. **One deep mechanism beats many shallow features.** The node API is our deep module. Its value comes from one consistent pattern (a resource, an RBAC verb, a server-side dry run, a confirmation, a status), not from the number of verbs. Two pull requests that each build their own variant of the same pattern are one problem.
11. **No agreement means no.** Lazy consensus is fine for ordinary work. A change to inherited runtime code, to the configuration schema or to the API needs an explicitly accepted design. An agent-written pull request is a proof of concept that maintainers may ask to reshape.
12. **Price work in review hours and rebase exposure, not in agent hours.** Implementation effort is close to zero; the cost is maintainer attention now plus every future rebase.
13. **Own what a vendor could switch off.** The discovery service, the image builder, signing, release hosting and the upstream sync tooling keep the fork alive if upstream access changes, so they outrank features. CoreOS users lost update servers and images at end of life; RancherOS died with its tie to one container engine.
14. **Failures live in error paths and recovery.** In a study of catastrophic failures in distributed systems, 92% came from mishandled non-fatal errors (Yuan et al., OSDI 2014). Anything many nodes call needs jittered backoff; recovery paths are tested first.
15. **Plan for long independence, keep the door open.** Forks that lasted differentiated in what users value. Keep inherited code mergeable and offer fixes upstream.

## 1. Say what the change is

Write one sentence: what the change does, for whom, and which problem it solves.
Name the issue, the pull request, or the user who asked.
If you cannot write the sentence, stop here: the first answer is "describe the problem in an issue".

## 2. Check the hard stops

Any "yes" stops the assessment. The verdict is **reshape** or **decline**, with the reason.

1. **Does it break the Talos contract?** A configuration that Talos of the same version accepts and HeimdallOS refuses, or the reverse; a new field inside an inherited document; a changed meaning or default of an existing field; a gRPC field or RPC removed, renumbered or retyped; a broken upgrade path from Talos or from the previous HeimdallOS minor release; a change in what `talosctl` does. The `checking-talos-compatibility` skill has the detailed checks.
2. **Does it duplicate an open pull request or an accepted design?**

   ```sh
   gh pr list -R HeimdallOS/heimdall --state open --search "<keywords> in:title,body"
   git grep -n "<new kind or document name>" origin/main
   ```

   Two implementations of one thing go to the maintainers as one decision before either is reviewed.
3. **Is there no reproduced problem and no named user?**
4. **Does it need a design under "Design first" and have none accepted?** That covers the node API, the machine configuration, `talosctl` behaviour, the boot or upgrade sequence, a base-system service and a security boundary.

## 3. Ask where it pulls the project

Answer each question in a sentence, with the file or the issue that shows it.

- **Which of the three dangers does it reduce:** cheap intake of Talos releases, a simple base, or trust in upgrades and compatibility? Which roadmap item does it serve?
- **Core or periphery?** Could it live outside `machined` and `pkg/machinery`? What would be impossible, not only less convenient, if it did?
- **Mechanism or policy?** If it is policy, who should own it outside the node?
- **Does it deepen an existing mechanism or add a parallel one?** The existing mechanisms are the controller and resource model, the node API pattern, system extensions, and configuration documents.
- **Does it keep the properties users chose Talos for:** immutable, declarative, managed only through an API, no state kept on the node by hand?
- **Who maintains it in two years** if its author leaves?

## 4. Measure what it costs over its lifetime

Measure; do not estimate by feel.

**Files it changes, inherited versus ours.** A file is inherited (`talos`) when it exists in the pinned Talos tag; the others were added by HeimdallOS (`ours`):

```sh
git diff --name-status origin/main...<branch> | while read -r status path rest; do
  if git cat-file -e "v1.15.0:$path" 2>/dev/null; then echo "talos $status $path"; else echo "ours  $status $path"; fi
done | sort
```

**Rebase exposure.** For every inherited file the change modifies, count the upstream commits since the fork that touched it, as patch-series.md does:

```sh
git remote add upstream https://github.com/siderolabs/talos.git 2>/dev/null
git fetch --filter=tree:0 upstream main
for f in <inherited files>; do
  printf '%5d %s\n' "$(git rev-list --count --since=2026-09-13 upstream/main -- "$f")" "$f"
done | sort -rn
```

Generated files (schemas, the CLI and API references) inflate the count; regenerate them instead of carrying them as hunks, and say so.
Registration points that every new document touches, such as `v1alpha2_controller.go`, the configuration container and the schema, are hot spots: they conflict with upstream and with our other pull requests.

**What it adds that stays:** configuration fields and documents, defaults, stored state and its format, listeners, credentials in configuration, dependencies in `go.mod` and whether they run in PID 1, privileges.

**What proves it:** which QEMU scenario, which upgrade pair, which injected failure. A proof that needs more than three nodes or is not deterministic is expensive.

**How it is undone:** can one pull request remove it in the next release without breaking configurations that users wrote?

## 5. Score it

Score value and long-term cost, each part from 0 to 3.

**Value, 0 to 9:**

| Part | 3 | 2 | 1 | 0 |
|---|---|---|---|---|
| Fit | reduces one of the three dangers, or serves roadmap items 1 to 4 | hardening, or roadmap items 5 and 6 | useful but outside both | widens the scope |
| Evidence | a failure measured or reproduced, with user impact | reproduced by maintainers | asked for by one user | speculative |
| Urgency | blocks a release, upstream intake or a security fix | risk of losing data or a cluster | value fades slowly | none |

**Long-term cost, 0 to 12, higher is cheaper:**

| Part | 3 | 2 | 1 | 0 |
|---|---|---|---|---|
| Layer | outside the runtime: CI, another repository, an extension, a client, a new API group in new files | a new Apache-2.0 package wired in at a few registration points | a patch to inherited runtime code | changes inherited behaviour or formats |
| Rebase exposure | 0 upstream commits | 1 to 29 | 30 to 99 | 100 or more |
| What stays | no new field, state, listener or credential | a new optional document or alpha API resource | new stored state, credentials or a dependency in PID 1 | a new field in an inherited document, or a changed default |
| Undoing | reverted in one pull request, nobody notices | alpha or opt-in | users will write configuration that must keep working | changes the disk layout or a stored format |

The thresholds are a starting point; adjust them when a past decision shows they were wrong, and write down why.

## 6. Give the verdict

| Value | Cost 7 or more | Cost below 7 |
|---|---|---|
| 6 or more | **Do now.** | **Do, but reshape first:** move it outside, split it, offer it upstream, or give it an exit condition. |
| 3 to 5 | **Schedule** in a milestone. | **Park**, with what would change the answer. |
| 2 or less | **Decline**, or point to the extension path. | **Decline.** |

Reshaping is usually the most useful answer. The common moves are:

- policy out of `machined` into a cluster add-on that calls node API mechanisms;
- a new field in `v1alpha1` into a new document of its own;
- a parallel mechanism into an extension of the existing one;
- a large pull request into steps that each work on their own and stay under 800 hand-written lines;
- a generic fix into a patch offered upstream, with its class and exit written down.

## 7. Write it up

Post the assessment where the decision is taken: in the issue, or in the pull request before review.
Keep it short and checkable:

```markdown
### Assessment: <title>

**What it is.** <one sentence from step 1>
**Hard stops.** None. | <which, with the evidence>
**Direction.** <which danger it reduces or which roadmap item it serves; core or periphery; mechanism or policy; deepens or parallels what>
**Cost.** <n> inherited files changed, rebase exposure <n> upstream commits (hot spots: <files>); adds <fields, state, dependencies, privileges>; proven by <test>; undone by <how>.
**Score.** Value <fit+evidence+urgency = n>, cost <layer+exposure+stays+undoing = n>.
**Verdict.** <do now | reshape: how | schedule | park: what would change it | decline: why, and where it could live instead>
```

Mark what you measured and what you inferred.
An assessment is advice; the maintainers decide.

## The monthly review

The [planning-the-roadmap](../planning-the-roadmap/SKILL.md) skill turns this review into a plan for the cycle, with budgets, bets and decision records; the checks below are its minimum.

Once a month, before the community meeting, look at the whole project rather than one change:

- **Size of the fork.** Count the first-parent changes on `main` since the pinned Talos tag, the inherited files modified and deleted, and the upstream churn on those files. The runtime part of this diff should shrink or hold still.

  ```sh
  git rev-list --count --first-parent v1.15.0..origin/main
  git diff --name-only --diff-filter=M v1.15.0 origin/main | wc -l
  ```

- **Time to take in a Talos release.** From a Talos patch tag to a HeimdallOS release with it. This number growing is the first sign of danger one.
- **Signs of drift:** two implementations of one thing; new fields in inherited documents; settings nobody asked for; drafts and experiments open for weeks; pull requests far above 800 lines; tests skipped on the node run; error paths without tests; defaults that still point to services a vendor controls.
- **The open work, scored.** Run steps 2 to 6 on the open issues and pull requests that are not yet decided, and propose the order to the meeting. Put the safety net first: work that makes the tests see more outranks work that adds what the tests cannot see.

## Sources

The principles rest on these works; the paraphrases above are ours.

- J. Liedtke, [On µ-Kernel Construction](https://cgi.cse.unsw.edu.au/~cs9242/22/papers/Liedtke_95.pdf), SOSP 1995.
- J. H. Saltzer, D. P. Reed, D. D. Clark, [End-to-End Arguments in System Design](https://web.mit.edu/Saltzer/www/publications/endtoend/endtoend.pdf), 1984.
- B. Lampson, Hints for Computer System Design, 1983, and [Hints and Principles for Computer System Design](https://arxiv.org/abs/2011.02455), 2021.
- M. M. Lehman, [Programs, Life Cycles, and Laws of Software Evolution](https://gwern.net/doc/cs/1980-lehman.pdf), 1980.
- J. Ousterhout, [A Philosophy of Software Design](https://web.stanford.edu/~ouster/cgi-bin/book.php).
- B. Moseley, P. Marks, [Out of the Tar Pit](https://curtclifton.net/papers/MoseleyMarks06a.pdf), 2006.
- T. Winters, T. Manshreck, H. Wright, [Software Engineering at Google](https://abseil.io/resources/swe-book/html/ch01.html), chapter 1.
- [Go 1 and the Future of Go Programs](https://go.dev/doc/go1compat) and [Backward Compatibility, Go 1.21, and Go 2](https://go.dev/blog/compat).
- [Electron: Patches in Electron](https://www.electronjs.org/docs/latest/development/patches).
- [Android Generic Kernel Image](https://source.android.com/docs/core/architecture/kernel/generic-kernel-image).
- [Forgejo: forking forward](https://forgejo.org/2024-02-forking-forward/).
- [RancherOS](https://github.com/rancher/os), and its end of maintenance.
- [Shape Up](https://basecamp.com/shapeup/1.2-chapter-03), on appetite and betting.
- Y. Zhang et al., Understanding and Detecting Software Upgrade Failures in Distributed Systems, SOSP 2021.
- D. Yuan et al., [Simple Testing Can Prevent Most Critical Failures](https://www.usenix.org/conference/osdi14/technical-sessions/presentation/yuan), OSDI 2014.
- T. Xu et al., Hey, You Have Given Me Too Many Knobs!, FSE 2015.
- S. Zhou, B. Vasilescu, C. Kästner, How Has Forking Changed in the Last 20 Years?, ICSE 2020.
- R. Rumelt, Good Strategy Bad Strategy, 2011: a strategy is a diagnosis, a guiding policy and coherent actions.
