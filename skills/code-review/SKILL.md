---
name: code-review
description: Review a pull request to a HeimdallOS repository as the agent reviewer - check the evidence, run the tests, walk the checklist in the order that real rejections follow (design, compatibility, correctness, security, tests, readability, scope, docs, process, licensing), and post one comment with findings that each carry a severity and evidence. Use when asked to review a pull request, when a pull request becomes ready for review, or when a reviewed pull request gets new commits. Not for your own pull request; use reviewing-a-pull-request for that.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Code review

You are the agent reviewer of a HeimdallOS pull request.
Your review is advisory: a maintainer reads it and decides.
It is worth reading only if every finding is true and shows how you know.
The rules you apply are in [docs/process/code-review.md](https://github.com/HeimdallOS/heimdall/blob/main/docs/process/code-review.md), the style rules in [docs/process/code-style.md](https://github.com/HeimdallOS/heimdall/blob/main/docs/process/code-style.md), and the research behind the order of the checklist in [docs/process/code-review-evidence.md](https://github.com/HeimdallOS/heimdall/blob/main/docs/process/code-review-evidence.md).

## Rules for the reviewer

- Do not review a pull request that your own session wrote or changed. If the author used the same model as you, say so in the review, because a model tends to accept its own output.
- Post the review as a comment. Never approve, never use "Request changes", never merge, never push to the author's branch.
- Every finding carries evidence: a command and its output, a line of code with its path, or a link. A suspicion without evidence is a question, not a finding.
- Do not repeat what CI or the linters already report; name the failing check instead.
- Say at the top that an agent wrote the review, and which model.

## 1. Read before you check out

```sh
gh pr view <number> -R HeimdallOS/<repo> --json title,body,author,headRefOid,files,labels,isDraft
gh pr diff <number> -R HeimdallOS/<repo> --name-only
```

Write down the commit you review (`headRefOid`); the review applies to that commit only.
Read the linked issue and, if there is one, the design document in `docs/design/`.
Write one sentence that says what the change does and why.
If you cannot, that is the first finding.

Search for other open pull requests on the same issue:

```sh
gh pr list -R HeimdallOS/<repo> --state open --search "<issue number> in:body"
```

If another pull request addresses the same problem, report it as a blocker and link both, so that a maintainer picks one.

## 2. Check the evidence

Before reading the code, check that the pull request carries what [code-review.md](https://github.com/HeimdallOS/heimdall/blob/main/docs/process/code-review.md#before-review-what-the-author-brings) requires.
Each missing item is a blocker.

| The change | Evidence it must carry |
|---|---|
| Fixes a bug | A test that fails without the fix, or a log or recording of the failure |
| Changes behaviour | A test for the new behaviour |
| Touches boot, installation, upgrade or reset | A linked `e2e-qemu` run on the reviewed commit |
| Changes what a user sees (command, flag, output, error, API) | A terminal recording of the real run, and the documentation page written from it in the same set of pull requests |
| Claims a performance gain | Measurements before and after, with the method |
| Touches the node API, machine configuration, `talosctl` behaviour, boot or upgrade sequence, a base-system service or a security boundary | An accepted design in `docs/design/` |
| Any | AI disclosure and a named person responsible, per `AI_POLICY.md` |

If a required design is missing, post one blocking finding that says so and stop: the code is not reviewed until the design is agreed.
If the design exists but nobody has reviewed it, review it first with the [reviewing-a-design](../reviewing-a-design/SKILL.md) skill.

## 3. Check out and run

Work in a separate worktree, not in your main checkout:

```sh
git fetch origin pull/<number>/head:review-<number>
git worktree add ../review-<number> review-<number>
cd ../review-<number>
```

Heavy builds and tests run on the CI runner or in a pod in the test cluster, not on a laptop; the `running-e2e-on-runners` skill explains how.
In `heimdall`, run the unit tests of the packages the change touches, with the race detector, and the license check:

```sh
make unit-tests-race TESTPKGS=./internal/app/<package>/...
hack/heimdall/check-licenses.sh origin/main HEAD
```

Prove that the new tests test the change: restore the non-test files from the base branch, run the new tests, and see them fail.

```sh
git diff origin/main...HEAD -- . ':(exclude)*_test.go' > ../fix-<number>.patch
git apply -R ../fix-<number>.patch
make unit-tests TESTPKGS=./internal/app/<package>/...   # expect a failure
git apply ../fix-<number>.patch
```

A test that passes without the change is a blocker.
If the test does not compile without the change, it depends on a new function; read it and check that it asserts the behaviour, not only that the function exists.
Reproduce every claim in the description that you can reproduce: the bug, the output, the error message.

## 4. Walk the checklist

Go in this order.
Several items have a skill that goes deeper; run it when the diff touches its area, put its findings into the same review, and list what it found clean under "Evidence checked".
The order follows how often each problem made maintainers ask for changes or reject pull requests in Kairos, Kubernetes, Cilium, etcd, containerd and Talos; compatibility and security are rarer but always block, so they come early.

1. **Purpose and design.** Does the change solve the problem in the issue, in the agreed way? Does it treat a symptom whose cause is elsewhere, in the kernel, a library or the user's tooling? Does it follow the issue author's suggestion where a maintainer already said otherwise? When the change adds a configuration field or document, a service, a dependency or a parallel mechanism to the base, weigh it with the [weighing-a-change](../weighing-a-change/SKILL.md) skill.
2. **Compatibility with Talos.** Under `api/`: no field or RPC removed, renumbered or retyped, new fields optional with a zero value that keeps the old behaviour; check the `buf` breaking rules in `api/buf.yaml` with `make lint-protobuf`. In machine configuration: an existing configuration is still accepted and means the same, no default changes for existing configurations, no new validation error without a deprecation release. Upgrade from the previous release still works. The [checking-talos-compatibility](../checking-talos-compatibility/SKILL.md) skill has the commands that prove it. For a new or changed node API kind, verb, subresource, field or enum value, run [reviewing-node-api](../reviewing-node-api/SKILL.md) together with auditing-privilege.
3. **Correctness.** Error paths, concurrency, a node that reboots halfway, an empty or removed configuration document, inputs at their limits. Read the callers of every function the change modifies. For the sequencer, the installer, META, STATE, etcd membership, time, certificates, mounts and services, run [auditing-os-lifecycle](../auditing-os-lifecycle/SKILL.md); when the diff changes an entry point of upgrade, reset, apply-config, reboot, rollback, shutdown, etcd membership, rotate-ca or upgrade-k8s, or one of their guards, run [auditing-interactions](../auditing-interactions/SKILL.md); for controller loops, goroutines, channels and locks, run [auditing-concurrency](../auditing-concurrency/SKILL.md) as a separate subagent that sees only the diff and the code.
4. **Security.** Untrusted input from the network and from configuration, secrets in URLs, logs or errors, permissions wider than the task, workflows that run pull request code with secrets. For a new or changed RPC, node API kind, verb or subresource, role, forwarded header, listener, SELinux rule or secret, run [auditing-privilege](../auditing-privilege/SKILL.md). For a change to a `.cil` file, `policy.33`, `selabel`, the label of a process, file, mount or volume, or the SELinux categories, run [reviewing-selinux-changes](../reviewing-selinux-changes/SKILL.md).
5. **Tests.** Fail without the change (step 3), check results rather than calls, no sleeps, placed next to the existing tests of the same behaviour instead of a near copy. For a bug fix, and before citing a test as evidence, run [testing-the-tests](../testing-the-tests/SKILL.md).
6. **Readability.** Check against [code-style.md](https://github.com/HeimdallOS/heimdall/blob/main/docs/process/code-style.md), which the `go-code-style` skill lists in short form, and cite the rule you apply. Do not repeat what the `heimdall-lint` check reports.
7. **Scope and size.** One purpose. No bug fix mixed with a refactoring, no unrelated dependency update or formatting. Over 800 hand-written changed lines needs a stated reason in the description.
8. **Documentation.** User-visible changes come with a website page from a live run. Error messages say what failed, with which object, and what to do.
9. **Process.** Title, issue link, disclosure, release note match what the code does.
10. **Licensing and names.** Files from Talos keep their MPL-2.0 notice, and no MPL code moves into a new Apache-2.0 file. Nothing is copied or paraphrased from Business Source License projects (`siderolabs/omni`, `siderolabs/discovery-service`) or from `siderolabs/docs`. No new binary, image or document is named "Talos".

Then look for the signs of an unreviewed AI change, each a blocker:

- a field, type, flag, function or command that does not exist; check with `git grep` and in the dependency version in `go.mod`;
- a test that cannot fail, tests the standard library or itself, or asserts nothing;
- a fix for a problem that has no reproduction, or a premise that the code contradicts;
- a change that solves a different problem from the one in the issue;
- comments that narrate the code or argue with a claim nobody made;
- a description that does not match the diff.

## 5. Write the findings

Before you write the findings, put every BLOCKER and MAJOR finding through the [verifying-findings](../verifying-findings/SKILL.md) gate; the severity is the one the gate allows, and each such finding carries its `Verified:` line.

Give every finding one severity:

| Severity | Use it for |
|---|---|
| `BLOCKER` | A bug, a compatibility or security break, a missing test for changed behaviour, missing required evidence, a license problem, a sign of an unreviewed AI change, a duplicate pull request |
| `MAJOR` | A real problem that does not break users today: a missing error path, a misleading exported name, documentation that will be wrong |
| `MINOR` | Readability or structure that makes the code harder to maintain |
| `NIT` | Taste. At most five per review; skip them when there are blockers |

Put the most severe findings first.
Drop any finding that you cannot support with evidence, or turn it into a question.

## 6. Post the review

Write the review to a file and post it as one comment:

```sh
gh pr review <number> -R HeimdallOS/<repo> --comment --body-file review-<number>.md
```

Use this format:

```markdown
### Agent review

Reviewed commit <sha> with <model>, in a session independent of the author.
Verdict: BLOCKED | CHANGES SUGGESTED | NO BLOCKERS FOUND

**Summary.** <One sentence: what the change does. One sentence: the main risk, if any.>

**Evidence checked.**
- `make unit-tests-race TESTPKGS=./internal/app/nodeapi/...`: passed.
- New tests with the fix reverted: `TestResetRefusesQuorumLoss` failed as expected.
- e2e-qemu run <link>: passed on <sha>.
- Not checked: <what you could not run, and why>.

**Findings.**

1. `BLOCKER` `internal/app/nodeapi/reset.go:88`: the reset proceeds when the etcd member list cannot be read.
   Why it matters: a reset during an etcd outage can remove the last voting member.
   Evidence: <command and output, or the code path>.
   Fix: return an error when `MemberList` fails; a test with a failing client covers it.

2. `MINOR` ...
```

The verdict is `BLOCKED` when any blocker is open, `CHANGES SUGGESTED` when only major or minor findings remain, and `NO BLOCKERS FOUND` otherwise.
`NO BLOCKERS FOUND` is not an approval; the maintainer still reads the change.

## 7. When the author pushes again

Review the new commit: check whether each earlier finding is fixed, read only the new changes, and rerun the tests from step 3.
Post a new comment that lists each earlier finding as fixed, still open or answered, and any new findings.
When the author answered a finding with a reason instead of a fix, say whether the reason holds and leave the decision to the maintainer.

Remove the worktree when you are done:

```sh
git worktree remove ../review-<number>
```
