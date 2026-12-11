---
name: reviewing-a-pull-request
description: Review your own pull request to a HeimdallOS repository before you mark it ready, so that the first review is not left to the maintainers - check the evidence it must carry, prove that its tests fail without the change, and fix what the code-review checklist would block. Use before marking your own pull request ready for review, or before asking for a review again after changes. To review someone else's pull request, use the code-review skill.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Reviewing your own pull request

Maintainers in every project we studied close pull requests whose authors left the first review to them: changes that do not compile, tests that cannot fail, fixes for problems nobody reproduced.
The [Kubernetes AI guidance](https://github.com/kubernetes/community/blob/master/contributors/guide/contributing.md#ai-guidance) says it directly: verify the change yourself before you submit it.
This skill is that verification for HeimdallOS.
It uses the same checklist as the agent reviewer, in the [code-review skill](../code-review/SKILL.md), so that the reviewer finds nothing you could have found.

## 1. Can you explain it?

Write, in the pull request description, what the change does and why, in two or three sentences of your own.
Then read the diff from top to bottom and make sure that you can explain every line to a maintainer who asks.
If you cannot, fix the code or the description before going on; a pull request whose author cannot explain it is closed.

## 2. Is it the only one?

Search for open pull requests on the same issue and comment on the issue that you are working on it:

```sh
gh pr list -R HeimdallOS/<repo> --state open --search "<issue number> in:body"
```

A fifth of the closed pull requests in the projects we studied were duplicates or superseded.

## 3. Does it carry the evidence?

Check the table in step 2 of the [code-review skill](../code-review/SKILL.md#2-check-the-evidence).
A change that needs an accepted design and does not have one goes back to the [writing-a-design-doc skill](../writing-a-design-doc/SKILL.md) before anything else.
A change to boot, installation or upgrade gets the `e2e-qemu` label, and a change that a user sees gets a recording and a documentation page from a live run.

## 4. Do the tests test the change?

Run the tests on the runner or in the test cluster, not on a laptop, and prove that the new tests fail without the change, as step 3 of the code-review skill shows.

## 5. Walk the checklist

Go through step 4 of the code-review skill: purpose and design, compatibility with Talos, correctness, security, tests, readability against [code-style.md](https://github.com/HeimdallOS/heimdall/blob/main/docs/process/code-style.md), scope and size, documentation, process, licensing and names, and the signs of an unreviewed AI change.
Fix every blocker and major finding you find.
Where you decide not to fix something, say why in the description, so that the reviewer does not have to rediscover it.

## 6. Mark it ready

Mark the pull request ready only when the checks are green and steps 1 to 5 are done.
The agent reviewer runs on it within a day, and a maintainer responds within two working days.
Answer every finding yourself, with a fix or a reason, as [docs/process/code-review.md](https://github.com/HeimdallOS/heimdall/blob/main/docs/process/code-review.md#disagreements) describes.
