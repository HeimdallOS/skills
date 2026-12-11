---
name: reviewing-a-pull-request
description: Review a pull request to a HeimdallOS repository, readability first, then correctness, tests, compatibility with Talos, licensing and the process rules. Use when asked to review a pull request, or before marking your own pull request ready.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Reviewing a pull request

Code in HeimdallOS is written for the next person who reads it, and most of it is now written by agents.
A review therefore starts with readability: if a maintainer cannot follow the change, it is not ready, however well it works.
Reviewers block on readability as they block on bugs.

## Before reading the code

1. Read the title, the body and the linked issue. Can you say in one sentence what the change does and why? If not, that is the first comment.
2. Check the process rules:
   - The title is a Conventional Commit subject; the `pr-title` check warns if not.
   - The body references an issue (`Fixes HeimdallOS/heimdall#N` or `Part of ...`).
   - The body says whether AI was used and whether a person read the code.
   - Every commit is signed off, and new files carry the Apache-2.0 header; the `dco-and-licenses` check verifies both.
3. Check out the branch in a separate worktree, not in your main checkout:

   ```sh
   gh pr checkout <number> -R HeimdallOS/heimdall --branch review-<number>
   ```

## Readability

Read the diff top to bottom as if you had to maintain it for five years.
For Go code, check it against the [code style](https://github.com/HeimdallOS/heimdall/blob/main/docs/process/code-style.md); the `go-code-style` skill lists the rules in short form.

- **Names.** Does every function, type and variable say what it is or does? `applyBondConfig` is a name; `process`, `handle`, `doStuff`, `data2` are not.
- **Size.** Does each function do one thing? A function that needs a comment in the middle to separate its parts is two functions.
- **Comments.** They explain why, not what. A comment that repeats the code is noise; a missing comment where the code makes a non-obvious choice is a defect.
- **Error messages.** Each says what failed, with which object, and what the user can do: `"link dummy1: address 10.0.0.1/33 is not a valid prefix"`, not `"invalid input"`.
- **Shape.** Is the change where a reader would look for it? New code next to related code, no new helper package for one function, no layer that only wraps another.
- **Dead weight.** No commented-out code, unused parameters, speculative options, or TODOs without an issue.

## Correctness and tests

- Does the code do what the body says, including the error paths? Try the edge cases in your head: empty input, a removed document, a node that reboots in the middle.
- Every change in behaviour has a test that fails without the change. A change to boot, install or upgrade has a QEMU run (`e2e-qemu` label) linked in the pull request.
- Tests assert results, not implementation details, and do not sleep to wait.
- Controllers: inputs and outputs are declared, outputs are cleaned up, and errors that a retry cannot fix are reported, not returned in a loop.

## Compatibility, licensing, trademarks

- An existing Talos or HeimdallOS cluster upgrades and keeps working; a machine config written for Talos is still accepted. A change that breaks either needs an accepted design document.
- Files from Talos keep their MPL-2.0 notice; MPL code is not moved into new Apache files.
- No code or text copied from Business Source License projects (`siderolabs/omni`, `siderolabs/discovery-service`) or from `siderolabs/docs`.
- No new artifact is named "Talos".

## Writing the review

- Put the most important finding first. Mark each comment as blocking or as a suggestion.
- For each blocking comment, say what is wrong, why it matters, and what would fix it; propose the code when it is short.
- Do not repeat what linters report; point to the failing check instead.
- Approve only when every blocking comment is resolved and the checks are green. QA verdicts (`### QA Result:` comments) and the "QA verdicts" check are information for you, not a substitute for reading the code.
- If you are an agent, say so in the review, and do not approve your own pull request.
