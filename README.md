<!-- SPDX-License-Identifier: Apache-2.0 -->
# HeimdallOS skills

This repository holds the procedures that AI coding agents follow when they work on [HeimdallOS](https://heimdallos.github.io), a community fork of Talos Linux.
Each procedure is a skill: a `SKILL.md` file that describes one task, such as adding a controller or reviewing a pull request, with the files to read, the steps, the commands and the checks that come before a pull request.
Claude Code loads a skill by itself when the task matches the skill's description, so an agent follows the same procedure that a maintainer would.

The skills complement `AGENTS.md` in each HeimdallOS repository.
`AGENTS.md` sets the rules that apply to every change: licensing, sign-off, commit titles, testing; a skill explains how to do one kind of work within those rules.

## Skills

| Skill | Use it to |
|---|---|
| [writing-a-design-doc](skills/writing-a-design-doc/SKILL.md) | write a design document before a change to the API, the configuration, boot or upgrade |
| [adding-a-config-document](skills/adding-a-config-document/SKILL.md) | add a machine configuration document with validation, schema, documentation and tests |
| [adding-a-controller](skills/adding-a-controller/SKILL.md) | add a controller to machined, with its resources and unit tests |
| [writing-an-integration-test](skills/writing-an-integration-test/SKILL.md) | prove a change on a booted cluster in `internal/integration/api` |
| [writing-a-scenario](skills/writing-a-scenario/SKILL.md) | write a user scenario, or run one as a tester and post a QA verdict |
| [running-e2e-on-runners](skills/running-e2e-on-runners/SKILL.md) | build images and run the QEMU end-to-end tests on the project's runners |
| [writing-docs-from-a-live-run](skills/writing-docs-from-a-live-run/SKILL.md) | write a documentation page from a real run, with recordings |
| [triaging-an-issue](skills/triaging-an-issue/SKILL.md) | check, reproduce, label and answer an issue |
| [reviewing-a-pull-request](skills/reviewing-a-pull-request/SKILL.md) | check your own pull request before you mark it ready, so the first review is not left to the maintainers |
| [code-review](skills/code-review/SKILL.md) | review someone else's pull request as the agent reviewer and post findings with severity and evidence |
| [auditing-concurrency](skills/auditing-concurrency/SKILL.md) | audit the concurrency of a Go change blind, from the diff and the code only, with a goroutine timeline and race, stress or ctest evidence for each finding |
| [testing-the-tests](skills/testing-the-tests/SKILL.md) | prove that the tests of a change fail without it, by reverting and mutating the fix hunk by hand, repeating runs with the race detector, fuzzing parsers and checking that a negative result could have found the defect |
| [auditing-os-lifecycle](skills/auditing-os-lifecycle/SKILL.md) | audit a change for shutdown, upgrade, crash-consistency, persistent-state, clock, mount and PID 1 bugs, as part of code review |
| [go-code-style](skills/go-code-style/SKILL.md) | write and review Go code to the HeimdallOS code style and pass the `heimdall-lint` check |
| [weighing-a-change](skills/weighing-a-change/SKILL.md) | decide where a change pulls the project in the long run, whether it belongs in the base, and in what order to do it |
| [auditing-privilege](skills/auditing-privilege/SKILL.md) | audit a change for privilege and security-boundary bugs: roles in machined and the node API, forwarded metadata, secrets, SELinux, pre-authentication paths and workflows |
| [checking-talos-compatibility](skills/checking-talos-compatibility/SKILL.md) | prove that a change keeps the API, the machine configuration, resources, `talosctl`, upgrades and the way back compatible with Talos v1.15.0 |

## Installing the skills

The repository is a Claude Code plugin marketplace.
In Claude Code, add it and install the plugin:

```text
/plugin marketplace add HeimdallOS/skills
/plugin install heimdallos@heimdallos
```

To use the skills without the plugin system, clone the repository and link the skills into the personal skills directory of Claude Code:

```sh
git clone https://github.com/HeimdallOS/skills.git ~/src/heimdallos-skills
mkdir -p ~/.claude/skills
ln -s ~/src/heimdallos-skills/skills/* ~/.claude/skills/
```

A skill is plain Markdown, so other agents can use it too: give the agent the `SKILL.md` file as part of its instructions.

## Changing a skill

A skill is only as good as the last time someone followed it.
Change a skill in the same pull request that changes the procedure in the code, and follow the changed skill once on a real task before you open the pull request.

- Keep the front matter: `name` equals the directory name, and `description` says what the skill does and when an agent should use it, in at most 1024 characters.
- Write in plain English, in full sentences, without emoji. Show real commands and file paths that exist in the HeimdallOS repositories.
- Sign off every commit with `git commit --signoff`.
- Run `python3 hack/check-skills.py` before you push; the `check` workflow runs it too.

File issues in [HeimdallOS/heimdall](https://github.com/HeimdallOS/heimdall/issues), which is the tracker for every HeimdallOS repository.
The development process, including the tracker bot, QA verdicts and edge releases, is described in [docs/development-process.md](https://github.com/HeimdallOS/heimdall/blob/main/docs/development-process.md).

## License

The skills are licensed under the [Apache License 2.0](LICENSE).
