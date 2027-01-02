---
name: planning-the-roadmap
description: Plan HeimdallOS as a whole rather than one change at a time - refresh the diagnosis of what can end the project, measure the health of the fork and of the review queue, set budgets for patch debt and review time, group the open work into themes, choose a few bets for the next cycle with an appetite, a kill criterion and a definition of done, write an explicit list of what the project does not do, record each strategic decision with the trigger that reopens it, and check last cycle's predictions. Use before the monthly community meeting, when a Talos minor release lands, when the roadmap is reviewed, and when a strategic question comes up (a new base component, an own package base, a new platform, a layer for a feature that several pull requests implement). Not for judging one pull request or issue; use weighing-a-change for that, and this skill feeds it the budgets and the current bets.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Planning the roadmap

The [weighing-a-change](../weighing-a-change/SKILL.md) skill answers whether one change belongs in HeimdallOS.
A project can pass every such test and still drift, because sixty reasonable changes merged in one month can add up to a fork that nobody can rebase, review or explain.
This skill works one level higher: it decides where the scarce resource goes in the next cycle, what the project deliberately leaves undone, and which decisions it writes down so that it does not argue them again every week.

The scarce resource is the time of the people who review, rebase and answer for the code.
Agents write code much faster than two or three maintainers can read it: in the 30 days before 2 January 2027, 199 pull requests were opened in `HeimdallOS/heimdall` and 122 were merged.
A plan that counts agent hours plans nothing; this skill counts review hours and the lifetime cost of carrying a change over Talos.

The output is a proposal for the maintainers.
[GOVERNANCE.md](https://github.com/HeimdallOS/heimdall/blob/main/GOVERNANCE.md) decides: a proposal posted in writing is accepted by lazy consensus after one week without an objection, and a vote settles an objection.

## When to run it

- **Every month, before the community meeting that reviews the roadmap.** The meeting itself is weekly (GOVERNANCE.md); `ROADMAP.md` says it reviews the roadmap every month, and that meeting gets the full cycle below. The weekly meetings get only the tripwire check.
- **When a Talos minor or patch release lands.** Step 2 (time to take it in) and the budget check, because absorbing the release outranks everything the release does not block.
- **When a strategic question comes up.** Step 7 alone: a decision record for one question, such as "own package base or not", "where scheduled backups live", "our own KVM extension".
- **When a tripwire fires** (the list at the end).

## 1. Restate the diagnosis

A plan starts from what can end the project, not from the list of wishes.
The `weighing-a-change` skill names three endings; restate them for this cycle and say whether any has moved:

1. **HeimdallOS can no longer take in a Talos release cheaply**, so security fixes reach users late.
2. **The base grows features and settings until nobody can reason about it.**
3. **A regression in upgrade, reset or compatibility makes users stop trusting the fork.**

For each, write one sentence of evidence from the measurements in step 2, for example "the weekly upstream replay applied cleanly" or "three new configuration documents this month".
If something new can end the project (a maintainer leaves, a licence change upstream, a dependency that a vendor can switch off), add it here; a new ending changes the plan more than any feature.

A bet that answers none of the endings is "not now", however good it is.

## 2. Measure the health of the fork and of the queue

Use numbers from the repository, with the command next to each, so the next cycle can compare.
Run them in the `heimdall` clone after `git fetch origin`.

**Size of the fork in the runtime.** The inherited files in `machined` and the machinery that HeimdallOS modifies or deletes; this is the part that conflicts when Talos changes. Count deletions too: when the replay of the series onto Talos `v1.15.0` stopped, the deleted hypervisor files (#29) were 50 of the 62 files resolved by hand.

```sh
git diff --name-only --diff-filter=M v1.15.0 origin/main -- internal/app/machined pkg/machinery | wc -l
git diff --name-only --diff-filter=D v1.15.0 origin/main -- internal/app/machined pkg/machinery | wc -l
git rev-list --count --first-parent v1.15.0..origin/main
```

On 2 January 2027 the first command printed 143, up from 112 at `v1.15.0-heimdall.4` four days earlier. The monthly review in `weighing-a-change` counts the whole repository; this skill counts the runtime, because that is where the rebase hurts. Say which one a number is.

**Upstream churn on those files.** How often Talos changes the files we modified since the fork (13 September 2026); the `weighing-a-change` skill, step 4, has the loop. A file with high churn that we modify is where the next rebase hurts. Fetch upstream without adding a remote to the clone:

```sh
git fetch --filter=tree:0 https://github.com/siderolabs/talos.git main:refs/remotes/upstream/main
```

**Time to take in a Talos release, and how.** From the Talos tag to the first HeimdallOS release built on it: Talos `v1.15.0` was tagged on 23 December 2026, and `v1.15.0-heimdall.4` moved the series onto it on 29 December, six days later. Record also whether the weekly replay produced it or a maintainer merged by hand: the move to `v1.15.0` was a manual merge (#204), because the replay stopped at the hypervisor removal with most of the series behind it. A release taken in by hand is the first ending getting closer, even when the number of days looks good.

```sh
git log -1 --format=%cs v1.15.0
git log -1 --format=%cs v1.15.0-heimdall.4
gh run list -R HeimdallOS/heimdall --workflow heimdall-upstream.yaml --event schedule --limit 4 --json createdAt,conclusion
```

**The review queue.** Inflow, outflow and what waits.

```sh
gh pr list -R HeimdallOS/heimdall --state all --limit 500 --search "created:>=$(date -d '30 days ago' +%F)" --json number --jq length
gh pr list -R HeimdallOS/heimdall --state merged --limit 500 --search "merged:>=$(date -d '30 days ago' +%F)" --json number --jq length
gh pr list -R HeimdallOS/heimdall --state open --limit 200 --json isDraft,additions \
  --jq '"open \(length), drafts \([.[]|select(.isDraft)]|length), over 800 lines \([.[]|select(.additions>800)]|length)"'
```

On 2 January 2027: 199 opened and 122 merged in 30 days; 62 open, 20 of them drafts, 22 above 800 added lines. The 800-line rule of `docs/process/code-review.md` is about hand-written lines, so open the large ones and subtract generated files before calling a pull request too large.

**Review that really happened.** A merge is not a review. Count the merged pull requests that carry an approval from someone other than the author:

```sh
gh pr list -R HeimdallOS/heimdall --state merged --limit 500 --search "merged:>=$(date -d '30 days ago' +%F)" --json author,reviews \
  --jq '[.[]|.author.login as $a|select([.reviews[]|select(.state=="APPROVED" and .author.login!=$a)]|length>0)]|length'
```

On 2 January 2027 this printed 24 of 122. The review capacity of the project is what this number shows, not the merge count; when most merges carry no second approval, the third ending is closer than the test results suggest, and review capacity belongs in the diagnosis.
Inflow above outflow for two cycles in a row means the project accepts work it cannot review; the plan must cut inflow (fewer parallel themes, larger pieces declined or split), not ask the maintainers to review faster.

**What the tests do not see.** The node run of the integration tests uses `-test.short`, which skips suites such as the reboot and reset suites; issue #282 counted 173 of 448 tests skipped. A number that grows here means merged work that no test exercises. Count it from the log of the latest node run on `main`, at the depth of the tests and not of their subtests:

```sh
gh run view <run id> -R HeimdallOS/heimdall --log | grep -oE -- '--- (PASS|SKIP|FAIL): [A-Za-z0-9_/.-]+' \
  | sort -u | awk '{n=split($3,a,"/"); if(n==3) print $2}' | sort | uniq -c
```

**Designs behind the work.** For each theme with open pull requests, the status line of its design in `docs/design/`. Pull requests that implement a design still marked proposed build on a decision nobody made; design 0001 was still proposed on 2 January 2027 while 17 pull requests implemented it.

**Signs of drift** from the monthly list in `weighing-a-change`: two implementations of one thing, new fields in inherited documents, settings nobody asked for, drafts open for weeks, defaults that point to services a vendor controls.

## 3. Set the budgets for the cycle

A budget turns the diagnosis into a limit that a reviewer can apply to a single pull request without reopening the strategy.

- **Patch debt.** The count of modified and deleted inherited runtime files from step 2 may grow by at most a set number in the cycle, for example 10, unless the same cycle removes or moves out at least as many. Weigh each file by its upstream churn: a file Talos rarely touches costs less than one it changes every week, so a pull request that adds three hot files can break the budget that twelve quiet ones do not. A pull request that would break the budget waits for the next cycle or pays its way by moving something else out.
- **Review time.** Ask each maintainer how many hours a week they can review in the cycle; without an answer, take the independent approvals of the last cycle as the measure of what the project really reviews. The hours do not pool: an author cannot approve their own pull request, so each maintainer's hours go to the others' work. Keep a reserve of about a third for what nobody planned: security fixes, a Talos release, broken CI. Give the rest to the bets in step 5; a theme without a bet gets review time only from the reserve.
- **Work in progress.** No more open themes than the maintainers can hold in their heads; with two or three maintainers, three or four themes at once. A new theme opens when one closes.
- **Share for the safety net and for deletion.** Give a fixed share, for example a quarter of the planned review time, to work that makes tests see more (issue #282, upgrade and rollback scenarios, fault injection) and to deleting or moving code out of the base. Deletion is progress and gets counted as such.

The numbers above are starting values, not laws.
Step 8 compares them with what happened and adjusts them.

## 4. Group the open work into themes

List the open pull requests and issues and group them by the goal they serve, not by author.
The themes on 1 January 2027 were: the kubectl node API (about 18 pull requests), control plane safety (etcd quorum, rolling upgrades, rollback), backups, hardening of inherited code, clock and certificate bugs, CI and tests, release and supply chain, the own base, new features beyond Talos, governance, and small fixes.

For each theme write:

- the roadmap item it serves, or "none";
- the ending from step 1 it answers, or "none";
- duplicates inside it (#237 and #324 both added an `EtcdBackupConfig` document and an S3 upload, built differently), which are decided before either is reviewed further;
- the order its pieces depend on (in the node API theme, #285, which narrows what `nodeapi` may call in `machined`, comes before the pull requests that add calls).

A theme with no roadmap item and no ending is a candidate for the not-doing list.

## 5. Choose the bets

A bet is a piece of work the maintainers commit review time to for one cycle.
Score the candidates with `weighing-a-change` (value and long-term cost), then add what a portfolio needs and a single change does not:

- **Cost of delay.** What gets worse each week it waits: a release it blocks, a rebase that gets harder, users who cannot upgrade. Work whose value decays fast goes first, even at a lower score.
- **Appetite.** How much review time the bet may take, fixed before it starts. When the appetite is spent and the bet is not done, it stops and comes back to the meeting; it does not quietly take the next cycle.
- **Definition of done with evidence.** What a user can do at the end and the test or live run that proves it, for example "an upgrade through `kubectl` on three control plane nodes with one node killed mid-upgrade, recorded".
- **Kill criterion.** What we would have to see to drop it, written before it starts: "the rebase of the next Talos patch release conflicts in these files", "no user asked for it in two cycles".
- **One owner.** One maintainer answers for the bet, also when the code comes from a contributor who is not a maintainer; a bet with two owners and no decision between them is how #237 and #324 happened.

Put the safety net first: work that makes the tests see more outranks work that adds what the tests cannot see yet.
Then order by cost of delay, then by score.
Take bets until the review budget from step 3 is spent; the rest waits.

## 6. Write what the project does not do

Strategy is as much what the project leaves undone as what it does.
Write an explicit list, each entry with one line of reason and, where it exists, the way a user can get it outside the base:

- user requests that widen the base away from Talos: ZFS for system volumes (#202; data pools go through the ZFS extension), another CRI (#141), live kernel patching (#146, "not a priority" at the meeting of 22 December 2026);
- features that put cluster policy into `machined` when a cluster add-on or an extension calling the node API would do;
- a second implementation of something the project already has.

Keep a second, shorter list, **not this cycle**: work the project wants, but that waits because the budget is spent or it depends on another bet. The difference matters to contributors: "not doing" means "outside the base", while "not this cycle" means "later, in this order".
A pull request in a not-doing area gets a short, friendly answer that points to this list instead of a full review.
The list is reviewed every cycle, and an entry leaves it only by a decision recorded as in step 7.

## 7. Record strategic decisions

A decision that shapes more than one pull request gets a record, so that the next discussion starts from it instead of from zero.
Keep records where the project already keeps decisions: a design document in `docs/design/` for technical designs, and an issue labelled for the decision otherwise, with the meeting notes linking to it.

A record holds:

- **The question**, in one sentence.
- **The options**, at least two, always including "do nothing" and "do it outside the base".
- **For each option**: which ending from step 1 it helps or hurts, the layer it lives in, what it costs to carry for a year, and whether it can be undone. A decision that is cheap to undo can be made fast and by one maintainer; one that changes disk layout, a stored format, the machine configuration or a default that users rely on needs the full process and, where it touches Talos behaviour, the rules of [checking-talos-compatibility](../checking-talos-compatibility/SKILL.md).
- **The decision and the reason.**
- **The trigger that reopens it**: an event or a number, not a date alone. Examples from the project's own decisions: the own package base is parked as a fallback and reopens if Talos or its package base changes licence; the Talos hypervisor was removed from the base (#29) and virtualisation returns as an own KVM extension (#162), which reopens only if that extension cannot be built outside the base.

## 8. Check the last cycle

Before proposing the new plan, compare the last one with what happened. When there was no written plan, use the decisions of the last meetings that reviewed the roadmap (their notes in GitHub Discussions), and say so:

- Which bets finished inside their appetite, which ran over, which were killed, and whether the kill criteria fired when they should have.
- Whether the scores predicted the cost: a change scored as cheap to carry that caused a rebase conflict or a regression means the measurement missed something; write what.
- Whether the budgets held, and what broke them.
- Which entries of the not-doing list users asked about again.

Change the budgets and the thresholds from this, and say in the plan what changed and why.
A plan that is never compared with its outcome does not get better.

## 9. Write the plan

Post it as an issue or a discussion a week before the meeting, so that lazy consensus can run:

```markdown
## Plan for <cycle>

**Diagnosis.** <the three endings, one line of evidence each; anything new>

**Health.** Inherited runtime files modified / deleted: <n> / <n> (last cycle <n> / <n>). Time to take in Talos <tag>: <days>, by the replay or by hand; last scheduled replays: <results>. Pull requests opened / merged in 30 days: <n> / <n>; merged with an approval from someone other than the author: <n>; open <n>, drafts <n>, over 800 hand-written lines <n>. Integration tests skipped on the node run: <n>. Designs still proposed with open implementations: <list>.

**Budgets.** Patch debt: +<n> files at most. Review time: <hours>, reserve <hours>. Themes open at once: <n>. Safety net and deletion: <share>.

**Bets.**
| Bet | Theme, roadmap item | Owner | Appetite | Done when | Kill if |
|---|---|---|---|---|---|

**Order inside themes.** <dependencies, such as #285 before the node API calls>

**Not doing.** <entries, one line each, with the outside path>

**Not this cycle.** <entries, one line each, with what they wait for>

**Decisions to record.** <questions that need a record this cycle>

**Last cycle.** <what finished, what ran over, what the measurements missed, what changed in the budgets>
```

Mark what you measured and what you inferred.
The plan is advice; the maintainers decide.

## Tripwires

Re-plan at once, without waiting for the month, when one of these happens:

- a Talos minor or patch release with security fixes;
- the weekly upstream replay stops applying cleanly;
- a licence or ownership change in Talos, its package base, or a dependency the base needs;
- a maintainer leaves or stops reviewing;
- a regression in upgrade, reset or compatibility reaches a user;
- review inflow exceeds outflow for two cycles in a row, or most merges of a cycle carry no approval from someone other than the author.

## Sources

The method rests on these works; the paraphrases are ours.

- R. Rumelt, Good Strategy Bad Strategy, 2011: a strategy is a diagnosis, a guiding policy and coherent actions, and it says what not to do.
- R. Singer, [Shape Up](https://basecamp.com/shapeup/1.2-chapter-03), Basecamp: appetite instead of estimates, and bets for a fixed cycle.
- D. Reinertsen, The Principles of Product Development Flow, 2009: cost of delay and limits on work in progress.
- M. M. Lehman, [Programs, Life Cycles, and Laws of Software Evolution](https://gwern.net/doc/cs/1980-lehman.pdf), 1980: complexity grows unless work is spent to reduce it.
- [Android Generic Kernel Image](https://source.android.com/docs/core/architecture/kernel/generic-kernel-image) and [Forgejo: forking forward](https://forgejo.org/2024-02-forking-forward/): what carried patches cost a fork, and how two forks paid it down.
- T. Winters, T. Manshreck, H. Wright, [Software Engineering at Google](https://abseil.io/resources/swe-book/html/ch01.html), chapter 1: the cost of a decision over the lifetime of the code.
