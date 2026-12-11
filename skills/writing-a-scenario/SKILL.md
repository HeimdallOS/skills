---
name: writing-a-scenario
description: Write a user scenario for HeimdallOS in tests/scenarios of HeimdallOS/heimdall, or run one as a tester and post a QA verdict. Use when a feature needs to be checked the way a user meets it (install, upgrade, failure and recovery, documentation walk-through), beyond what an integration test asserts.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Writing and running a scenario

An integration test asserts a fact about one node.
A scenario follows a user through a whole task, such as "install a three-node cluster from the ISO by the documentation" or "upgrade from the previous release while a workload keeps serving", and records what happened.
Scenarios are run by the scenario runner in CI and by agents that act as testers; both produce a verdict with evidence.

## The scenario file

A scenario is a YAML file under `tests/scenarios/<area>/`, for example `tests/scenarios/upgrade/from-previous.yaml`.
`tests/scenarios/example/README.md` and the README of the runner describe the format that the current code accepts; read them first, because they win over this skill when the two differ.
Whatever else the file contains, `covers:` lists the elements of the feature inventory (`tests/inventory/inventory.yaml`) that the scenario exercises, and `make inventory-coverage` reports what no scenario covers yet.

A scenario answers six questions, and the fields follow them:

```yaml
id: upgrade-from-previous
title: Upgrade a cluster from the previous release while a workload serves traffic
covers:
  - api.machine.MachineService.Upgrade
  - talosctl.upgrade*
setup:                 # the state before the first step
  version: previous
  workloads: [web]
steps:                 # what the user does, in the user's words and commands
  - run: talosctl upgrade --nodes ${worker} --image ${installer}
success:               # what must be true at the end, checked by commands
  - run: talosctl version --nodes ${worker}
    expect: ${version}
evidence:              # what the run keeps for the verdict
  - recording
  - support-bundle
```

## Writing a good scenario

1. Start from a real complaint or task: an issue, a question from the community chat, a step in the documentation. Write in `title` what the user wants to achieve, not what the code does.
2. Write the steps as the user would type them, with `talosctl`, `kubectl` and the documented configuration. A step that a user would not take does not belong in a scenario; put it in an integration test.
3. Make every success condition a command with an expected result. "The cluster is healthy" is not checkable; `talosctl health --wait-timeout 10m` is.
4. For a failure scenario, say how the fault is injected and what the user should see: the error message, the exit code, the time until the node recovers.
5. Keep it runnable on the runners: one or three control plane nodes, QEMU, no cloud accounts.

## Running a scenario as a tester

An agent that tests a pull request or a release follows the scenario as a user would and reports the result.

1. Get a clean cluster of the build under test: the `e2e-qemu` artifacts of the pull request, an edge release, or a release candidate (see `running-e2e-on-runners`).
2. Record the terminal from the first command to the last with `asciinema rec`, and keep the support bundle (`talosctl support`) when something fails.
3. Follow only the documentation and the scenario. When you need knowledge that neither gives, that is a finding: write it down, then continue.
4. Post the verdict as a comment on the pull request or the release issue:

   ```markdown
   ### QA Result: PASS

   Build: v1.15.0-edge.20261214 (commit abc1234), three-node QEMU cluster.
   Scenario: tests/scenarios/upgrade/from-previous.yaml
   Steps: all passed; the web workload answered every request during the upgrade.
   Evidence: <recording link>, <run link>
   ```

   Use `FAIL` when a success condition did not hold, with the step, the command and its output.
   Use `BLOCKED` when the scenario could not run, for example because the cluster did not boot, and say what blocked it.

The `qa-verdicts` workflow in HeimdallOS/heimdall turns the latest verdict into a `qa: ...` label and the "QA verdicts" check.
