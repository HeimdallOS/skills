<!-- SPDX-License-Identifier: Apache-2.0 -->

# Ruled out

Each entry records a decision that a kind of finding is not a defect of HeimdallOS, with the reason and the scope of the decision.
The verifying-findings skill, section 7, says when to read this file and how to match a finding against an entry: mechanism, consequence, trigger and configuration must all match.
A finding that matches only some of them is a new finding.

A maintainer adds an entry through a pull request to this repository.
Every entry names the source of the decision (a design, a merged pull request, a maintainer's review comment), the `heimdall` commit on which it was last checked, and what it does not cover.
An entry whose reason is a measurement also records the conditions of the measurement: the number of runs, the configuration and the version.
An entry that later evidence overturns is removed in the same pull request that fixes the defect, with a link.

## Entry format

```markdown
### <short name of the mechanism>

- Mechanism: <what the code does>
- Consequence accepted: <the harm that is accepted, and no more>
- Trigger: <the attacker position, input or event>
- Configuration: <the configuration and versions>
- Reason: <why it is not a defect>
- Source: <link>; checked on `<heimdall commit>`
- Not covered: <the nearby findings that stay findings>
```

## Entries

### A privileged pod reaches root on its own node

- Mechanism: a pod with `privileged: true` and the host PID namespace uses the privileges it was given to act as root on the host.
- Consequence accepted: root on the node that runs the pod.
- Trigger: a workload that an operator admitted as privileged.
- Configuration: any.
- Reason: a privileged pod is root on its node in any Kubernetes distribution; the security stand records this and does not report it.
- Source: [design 0003, threat model](https://github.com/HeimdallOS/heimdall/blob/main/docs/design/0003-security-stand.md#threat-model); checked on `6d9d04d50`.
- Not covered: a way from that pod to other nodes or to the secrets of the cluster; a pod that gets these privileges without being admitted as privileged; a node credential reachable from an unprivileged pod.

### Floods and resource exhaustion against a node service

- Mechanism: an attacker sends enough requests, connections or packets to exhaust a service or the node.
- Consequence accepted: the service slows down or stops answering while the flood lasts.
- Trigger: volume of traffic, not the content of one input.
- Configuration: any.
- Reason: load and stress testing are a non-goal of the security stand.
- Source: [design 0003, non-goals](https://github.com/HeimdallOS/heimdall/blob/main/docs/design/0003-security-stand.md#non-goals); checked on `6d9d04d50`.
- Not covered: one request, packet or object that crashes or hangs a component (the design keeps minimal crashing inputs in scope); a wait without a deadline in PID 1 or in a shutdown, reboot or upgrade path; a connection a client can hold open forever, such as the registryd server without timeouts in HeimdallOS #281.

### Extension services and containers with machined access have full API rights

- Mechanism: an extension service (`ext-*`) or a container whose spec sets `MachinedAccess` reaches the machined socket, and the authorizer in `internal/app/machined/pkg/system/services/machined.go` gives both patterns `role.All`.
- Consequence accepted: the container can do anything the node API allows.
- Trigger: an admin installs the extension or writes the configuration that grants the access.
- Configuration: any.
- Reason: granting it is an admin decision, as the trust table of the auditing-privilege skill records.
- Source: [auditing-privilege](../auditing-privilege/SKILL.md), the row for extension services; checked on `6d9d04d50`.
- Not covered: a path that installs such a container, or sets `MachinedAccess`, without the admin role; access to the socket from a container that did not ask for it.

### Machine configuration set by the admin

- Mechanism: a setting in the machine configuration makes the node do something harmful to itself, such as wiping a disk the admin named or disabling a service.
- Consequence accepted: the harm the admin asked for.
- Trigger: the admin, or a platform that already owns the node, applies the configuration.
- Configuration: any.
- Reason: the machine configuration is trusted input; the admin already owns the node.
- Source: [auditing-privilege](../auditing-privilege/SKILL.md), the row for machine configuration; checked on `6d9d04d50`.
- Not covered: secrets of the configuration that reach a resource, log, event or error a reader can see; a patch that grants more than it says, survives a reset or leaks other documents (the malicious-patch position in design 0003); a configuration that Talos v1.15.0 accepts and HeimdallOS refuses or reads differently.
