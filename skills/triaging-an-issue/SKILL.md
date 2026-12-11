---
name: triaging-an-issue
description: Triage an issue in HeimdallOS/heimdall - check that the report is complete, reproduce it, find duplicates, label it and reply. Use when asked to look at new issues, to answer a bug report, or to follow up on the heimdall-bot labels needs-info and possible-duplicate.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Triaging an issue

Triage turns a report into something a maintainer can act on: a confirmed bug with a reproduction, a feature request with a clear goal, a duplicate that points to the original, or a question that has an answer.
The `heimdall-bot` workflow already adds area labels, asks for missing information and links likely duplicates every morning.
Triage is the human-quality step after that: check what the bot did, then go further than keyword rules can.

## Steps

1. Read the whole issue and every comment, including the bot's.
2. Check the area labels the bot chose. Remove wrong ones and add the right ones; at most three `area/...` labels.
3. Decide what the issue is:
   - **Bug.** The report must have the version (`talosctl version`), the relevant configuration with secrets removed, and logs or a support bundle. If something is missing and the bot has not asked, ask once, naming exactly what you need and the command that collects it, and add `needs-info`.
   - **Feature request.** It must say what the user wants to achieve, not only which field they want. If the feature affects compatibility with Talos, mention that it needs a design document.
   - **Question.** Answer it with a link to the documentation, and suggest GitHub Discussions for the next one. Close the issue when the reporter confirms.
4. Look for duplicates. Search open and closed issues by the error message and the component, not only by the title:

   ```sh
   gh issue list -R HeimdallOS/heimdall --state all --search "<error text> in:body"
   ```

   If the bot added `possible-duplicate`, confirm or reject it. For a real duplicate, comment with the link and close it as a duplicate; otherwise remove the label and say how the issues differ.
5. Reproduce a bug when you can. Use a throwaway cluster on the runners or the project's test cluster, never a laptop (see the `running-e2e-on-runners` skill). Write down the exact steps and the output.
6. Check whether the bug also exists in Talos. If the same version of Talos has it, say so and link an upstream issue if there is one; the fix may come from upstream.
7. Reply in one comment: what you checked, what you found, and what happens next. Add `good first issue` to a bug with a clear cause and a small fix.

## Rules

- Be precise and polite, in plain English. Thank the reporter once, at the start.
- Never ask for unredacted machine configurations, talosconfig or kubeconfig files; they contain keys.
- Do not guess the cause in public. Separate what you saw from what you suspect, as the bug template asks reporters to do.
- Do not close a bug because it is old. Close it when it is fixed, a duplicate, or the reporter cannot provide information after two requests.
- Security problems go to the private process in `SECURITY.md`. If a public issue discloses a vulnerability, tell a maintainer and do not discuss details in the issue.
