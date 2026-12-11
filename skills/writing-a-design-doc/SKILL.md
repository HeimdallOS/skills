---
name: writing-a-design-doc
description: Write a design document for a HeimdallOS change in docs/design of HeimdallOS/heimdall. Use before adding an API, a configuration document, a system service, a talosctl command, a change to boot, install or upgrade, or anything that affects compatibility with Talos clusters and machine configs.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Writing a design document

A design document lets the maintainers agree on a change before anyone writes the code.
It is cheaper to change a paragraph than a pull request with tests, and the document stays in the repository as the explanation of why the code looks the way it does.

## When a design document is needed

Write one when the change does any of these:

- adds or changes a machine configuration document, an API method, a resource or a `talosctl` command;
- adds a system service or changes what machined starts at boot;
- changes install, boot, upgrade or rollback;
- touches compatibility with Talos: a field that Talos would reject, a resource that Talos does not have, a default that differs;
- removes or replaces a component that comes from Sidero Labs.

A bug fix, a refactoring without a change in behaviour, or a documentation change does not need one.

## Steps

1. File an issue in `HeimdallOS/heimdall` that describes the problem, if there is none yet.
2. Read the existing documents in `docs/design/` to see the format and to find designs that yours depends on. Take the next free number.
3. Create `docs/design/NNNN-short-title.md` with the sections below.
4. Open a pull request with only the document. The title is `docs(design): ...` and the body says `Part of HeimdallOS/heimdall#N`.
5. Ask for review at the weekly community meeting or in the issue. Lazy consensus applies: the design is accepted if no maintainer objects within one week (see `GOVERNANCE.md`).
6. Change `Status: proposed` to `Status: accepted` when the pull request merges, and to `implemented` in the pull request that completes the work.

## Sections

```markdown
# Design NNNN: <what the change does, as a sentence>

Status: proposed
Tracking: HeimdallOS/heimdall#N

## Summary
Four to six sentences: what changes for the user and how it works, in plain words.

## Why
The problem, with evidence: an issue, a failure seen on a cluster, a user request.

## Goals
## Non-goals

## Design
How it works. Name the configuration documents, resources, controllers and
API methods, and show an example of the configuration and of the output.

## Compatibility
What happens to an existing Talos or HeimdallOS cluster on upgrade and on
downgrade, and to a machine config written for Talos. Say which parts stay
compatible with the Talos API and which do not.

## Security
What a node, a tenant or the network can do with the new feature that it
could not do before. Who holds which keys.

## Testing
Which unit tests, integration tests (internal/integration/api) and
scenarios (tests/scenarios) prove that it works, including a QEMU boot for
any change to boot, install or upgrade.

## Alternatives
What else was considered and why it was not chosen.
```

## Rules for the text

- Write for a maintainer who did not take part in the discussion. Explain every term before using it.
- Show the configuration and the command output a user would see. Examples are worth more than adjectives.
- When the design removes or replaces something from Talos or Sidero Labs, say why and what replaces it, in the same paragraph.
- Do not paraphrase the Talos documentation in `siderolabs/docs`; it has no license. Do not read code under the Business Source License.
- Do not name new components "Talos"; it is a trademark of Sidero Labs.
- English, full sentences, no emoji.

## Before asking for review

- Every goal has a test in the Testing section.
- The Compatibility section answers "what happens to a cluster that upgrades from the previous release".
- Someone who reads only the Summary knows what will change for them.
