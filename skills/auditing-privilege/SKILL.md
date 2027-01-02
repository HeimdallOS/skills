---
name: auditing-privilege
description: Audit a HeimdallOS change for privilege and security-boundary bugs - machined gRPC roles, apid forwarding and its metadata allowlist, the node.heimdallos.dev roles and SubjectAccessReview, what nodeapi may do in machined, SELinux domains, where secrets from the machine configuration may flow, pre-authentication paths (maintenance mode), and GitHub workflows. Builds the threat-model row for every entry point the change touches and proves each finding with a call made with the lower role. Use for code-review step 4 items 2 and 4 when a pull request adds or changes an RPC, a node API kind, verb or subresource, a role, a forwarded header, a listener, a process or container, an SELinux rule, a secret or credential, or a workflow. Not for general Go style or concurrency; use code-review and go-code-style for those.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Auditing privilege

Every process that faces the network in HeimdallOS ends in machined, which runs as PID 1 and can do anything to the host.
A privilege bug therefore turns a network request into control of the node or into every Kubernetes Secret of the cluster.
This skill finds such bugs in a pull request and proves them; it plugs into the [code-review](../code-review/SKILL.md) skill, step 4, items 2 (compatibility, where a change of roles or metadata is also a change of the Talos contract) and 4 (security).
Its findings use the severities and the review format of code-review.

Fetch first and read everything below on `origin/main` of `heimdall`, not from memory:

```sh
git -C heimdall fetch -q origin
git -C heimdall show origin/main:<path>
```

## The pattern to look for first

Four pull requests to the node API in December 2026 (#288, #290, #293, #296) had the same bug, and the reviewer found it each time only by sending the request with a lower role.
nodeapi talks to machined as `os:admin` (`internal/app/nodeapi/main.go`, `withRoles(role.MakeSet(role.Admin))`), so the role table of machined no longer protects anything that nodeapi does.
The only guard is `nodeRole` in `internal/app/nodeapi/kinds.go`:

```go
switch {
case verb != verbCreate:
    return role.Reader
case k.Plural == resourceResets || k.Plural == resourceUpgrades:
    return role.Admin
default:
    return role.Operator
}
```

Every new create fell into the `default` branch and every new read into the first one, whatever the handler then asked machined to do.
A reader or an operator reached etcd leadership moves, diagnostics, the machine configuration and, in #296, an etcd snapshot, which holds every Kubernetes Secret of the cluster; `authorizeNode` does not even see the subresource.
On the aggregated path the same gap was open in the cluster roles of `internal/app/nodeapi/register.go`, where the reader rule grants `get` on `resources: ["*"]`, and in Kubernetes RBAC `*` also matches every subresource.
The unit tests passed each time because `fakeMachine` in `internal/app/nodeapi/server_internal_test.go` answers every call, so no test ever met the real role table.

The rule that follows: **the node API role of a request must be at least the strongest role that machined requires for any method its handler calls.**
The machined rules are the `rules` map in `internal/app/machined/pkg/system/services/machined.go`; a method missing from the map falls back to `os:admin` (`FallbackRoles`).

How to check it, in this order:

1. List the machined methods the new handler calls. Read the handler, or record them with a gRPC server that refuses every call and logs the method, as `refusingMachined` does in the test of PR #285 (`nodeapi_rules_test.go`).
2. Look up each method in `rules` and take the strongest role. `EtcdForfeitLeadership`, `EtcdLeaveCluster`, `Copy`, `Read` and any method that is not listed are admin-only.
3. Compare with `nodeRole(verb)` for the new kind, and with the verb in the reader, operator and admin rules of `register.go`. A new subresource needs its own entry in both, because neither `nodeRole` nor `resources: ["*"]` tells a subresource from its parent.
4. Prove it with a call made with the lower role, on both paths: direct with a certificate of the machine CA (`nodeRequest(..., "os:reader", ...)` in the unit tests) and aggregated, where the fake Kubernetes client in the same test file answers the SubjectAccessReview. Expect 403 and the message `needs the node API role os:admin`.

A test that settles it for good iterates over every kind that `kinds()` returns, every verb and every subresource, and compares the result of `authorizeNode` for each role with a table written by hand; a second test compares that table with the roles machined demands for the methods each handler calls. Until PR #285 lands, `rules` is unexported, so such a test lives in the `services` package.

## Threat model

HeimdallOS keeps no written threat model yet, so this table, built from the code on `origin/main`, stands in for one.
For every entry point the change touches, find its row, and answer for the change: who can reach it, which identity the code derives, and what the caller may not do.
An entry point the change adds without a row here is itself a finding (`MAJOR`): the pull request must say who can reach it.

| Entry point | Who can reach it | Identity and where it is derived | What the caller must never get |
|---|---|---|---|
| apid, TCP `ApidPort` 50000 | anyone who can route to the node | client certificate of the machine CA; roles from its Organization; `authz.Injector` | a role its certificate does not carry; a role or identity set by request metadata |
| apid in maintenance mode | anyone on the network before the node has a configuration | none: `SkipVerifyingClientCert` and `ReadonlyRoleMode` in `internal/app/machined/pkg/controllers/runtime/api_service_config.go` make every caller `os:reader` | anything beyond reading non-sensitive state and `ApplyConfiguration`, which `v1alpha1_server.go` allows a reader only while `ConfigCompleteForBoot` is false |
| apid to apid, apid to machined | the apid of another node, forwarding | roles resolved by the first apid, rewritten by `authz.SetMetadata` in `pkg/grpc/proxy/backend/metadata.go` | any incoming metadata key outside `forwardedMetadataKeys` |
| machined socket `MachineSocketPath` | local processes | PID and service ID (`unix.Authorizer`, `AllowedServices` in `machined.go`), intersected with the requested roles | more than the `AllowedRoles` of its service entry |
| nodeapi, TCP `Port` 50003, direct | anyone who can route to the node | machine CA certificate; `os:impersonator` plus the forwarded-role header for a control plane that forwards | an action above the role `nodeRole` returns; a forwarded role above what the original request needed |
| nodeapi, aggregated | Kubernetes users through kube-apiserver; a client with a bearer token | front-proxy certificate with `FrontProxyClientName` and `X-Remote-*` headers, or a TokenReview; then a SubjectAccessReview in `authorizeAggregated` | identity from headers on a connection without the front-proxy certificate; a verb or subresource that the ClusterRoles in `register.go` do not grant |
| trustd, TCP `TrustdPort` 50001 | nodes joining the cluster | the machine token (`basic.NewTokenCredentialsDynamic` in `internal/app/trustd/main.go`) | a certificate for a node that does not hold the token |
| metricsd | the subnets in `NodeMetricsConfig.allowedSubnets` | source address only (`isAllowed` in `internal/app/metricsd/server.go`) | anything but metrics; a connection from another subnet reaching TLS or HTTP code |
| machine configuration | the admin, the platform (user data, metadata URLs), kernel arguments | trusted input, but its secrets are data the node must keep | its secrets in a resource, log, event, error or ConfigMap that a reader can see |
| Kubernetes objects the node reads or writes | anyone with RBAC on them, for example ConfigMap edit rights in the namespaces of `KubeMachineCAConfig` | Kubernetes RBAC, not the node | a way to make the node trust or publish content that an ordinary tenant controls |
| extension services (`ext-*`), containers with `machinedAccess` | whoever the admin lets install them | `role.All` on the machined socket | this is admin by design; the finding is a path that installs one without admin |
| GitHub workflows | any contributor who opens a pull request | the event type and the token permissions of the job | secrets, a write token or a self-hosted runner (`[self-hosted, heimdall, kvm]`) for code from a fork |

What the node must not do to its host, whoever asks: run code from a network caller in PID 1, give a network-facing process the containerd socket or root group (#211 gave nodeapi root without capabilities, and the root group still opened the containerd socket), mount without `nosuid`, `nodev` and `noexec` where the normal path sets them, or leave STATE or other system files `unlabeled_t`.

When you dismiss a possible finding, record why, with one of these dispositions, so that a reader sees the reasoning:

- **in model**: reachable by an attacker as the table defines one; report it;
- **trusted input**: reachable only by the admin or the platform that already owns the node;
- **not shipped**: the code runs only in tests, `hack/` or a build that no release produces; name the file that shows it;
- **by design**: documented behaviour with a design that accepts the risk; link it.

## The checks

Each check is a question.
A finding needs a concrete path through the code, from a caller in the table to the protected action, or a failing test; "structurally possible" is not enough here.

### gRPC roles in machined and apid

- Does the pull request add an RPC? Then it must add an entry to `rules` in `machined.go`. Without one the method is admin-only through `FallbackRoles`, which is safe but usually not what the author meant; an entry that lists `role.Reader` for a method that returns secrets or changes the node is a `BLOCKER`.
- Does a handler check a role itself, as `ApplyConfiguration` does? Then read the branch that skips the check. A condition that lets the call through when a fact cannot be read is fail-open.
- Does the change touch the stream path? `authz.Authorizer` has a unary and a stream interceptor; a server that registers one of them leaves the other kind of method open.
- Is an unknown or unauthorised header rejected, not ignored? Upstream `b6a32fc1642f` made the injector reject the impersonation header from a caller without `os:impersonator`; ignoring it had hidden misuse.
- Does a new caller of the socket get a new `AllowedServices` entry? List every legitimate caller, including kernel usermode helpers (upstream `210f4e369a18` had denied ACPI shutdown because the helper's PID belongs to no service), and test each.

Evidence: a unit test that calls the method with `os:reader` and `os:operator` through the real `authz.Authorizer` with `rules` and expects `codes.PermissionDenied` (`ErrNotAuthorized`), and the same call with the role that should pass.

### Metadata that crosses apid

Only the keys in `forwardedMetadataKeys` in `pkg/grpc/proxy/backend/metadata.go` reach the next hop; the roles are always rewritten from what this apid resolved.
The list existed because upstream `d7d41b53d3f8` found apid forwarding client metadata without any filter.

- Does the change add a key? The comment on the list says a key must be informational, because the caller controls it. PR #280 adds `x-heimdallos-allow-quorum-loss` (`client.QuorumLossHeader`), which switches off the etcd quorum check on the target node. It is not informational; the argument in the pull request is that the same role can stop the node anyway. Check that argument for every method that reads the key: the receiving handler must still require the role that the unguarded action needs, and the key must not widen what a lower role can do.
- Can the key reach a node that the caller could not address directly? Forwarding to other nodes is apid's job, so the target's own check must hold.

Evidence: `pkg/grpc/proxy/backend/metadata_test.go` shows which keys pass; a handler test with the key set and the lower role expects `PermissionDenied`.

### The node API

- Every new kind, verb and subresource: the role rule above, checked on both paths.
- Forwarding between nodes: `remoteGet`, `forwardCreate` and `forwardLog` forward with `req.kind.nodeRole(...)`. A new handler that forwards must do the same, never with the caller's full roles, and a subresource must be forwarded to the node that owns it (review of #296 found one that worked only when the request landed on the right API server).
- Generated kinds come from COSI resource definitions, and `generatedKind` drops those with `meta.Sensitive`. A new resource type that holds a secret must be declared `Sensitive`; a new hand-written kind that reads such a type bypasses the filter and needs its own admin rule.
- Authentication: identity from `X-Remote-*` headers is trusted only on a connection with the front-proxy certificate (`callerFromFrontProxy`). Any new path that reads those headers elsewhere is a `BLOCKER`.
- Log lines: `callerName` takes the user and the roles, not the caller, so that groups and extras from headers never reach the log. Logging a value from a header was a CodeQL finding in #48.

Evidence: a table test over `kinds()` with each of `os:reader`, `os:operator`, `os:admin`, direct and aggregated; `hack/heimdall/e2e-nodeapi.sh` on a live cluster with a user bound only to `node.heimdallos.dev:reader`.

### What nodeapi itself may do

Issue #284: nodeapi uses nine machined methods and holds `os:admin` on the socket, so a bug in a process that listens on the network can read any file, replace the configuration and issue certificates.
PR #285 gives it a role of its own, `os:nodeapi`, outside `role.All` so that no user can carry it, with a test that lists the nine methods and fails on a tenth.

- Does the change make nodeapi call a new machined method, or read a new secret? Then the pull request must extend that list, and say why nodeapi needs it. If #285 has merged, the test fails without the rule; if not, say that the change widens what an admin-level network process does.
- Does the change move work into nodeapi that machined could do and hand over as a result? Reading the machine CA key to sign a certificate is the example #285 left out on purpose.

### SELinux

HeimdallOS ships the Talos policy, with its own additions, as CIL sources in `internal/pkg/selinux/policy/selinux/`, compiled by the `selinux` stage of the `Dockerfile` with `secilc`. This audit is about changes that could break or bypass the policy, not about new policy features.

- A new process or container: which domain does it run in? A new service gets its own `services/<name>.cil`, as `nodeapi.cil` does, with the smallest set of `allow` rules. Upstream `3dfa4d6e40dc` had an installer container without its label, and upgrades failed under `enforcing=1`.
- A new file, mount or volume on the host: which type does it get? An early return in a mount path that skips labelling leaves the file `unlabeled_t` (upstream `cdad69f15553`); the `neverallow` rules in `pods.cil` keep pods away from `system_state_t`, and a new type needs the same treatment.
- A rule that grants a pod domain access to a host type is a `BLOCKER` unless a design accepts it.

Evidence: `hack/heimdall/e2e-nodeapi.sh` greps the audit log for denials of host domains (`check_selinux`); the integration suite `internal/integration/api/selinux.go` (`TestNoHostDenials`, `TestProcessLabels`) on an image built with `enforcing=1` (`integration-build-enforcing-triggered.yaml`).

### Secrets and where they may flow

The machine configuration carries the cluster CA keys, the machine token, the etcd CA, the AES-CBC or Secretbox key for Secrets at rest, the discovery cluster secret, and credentials for registries and other services.
An etcd snapshot contains every Kubernetes Secret.

For every value from the configuration that the change reads, follow it to every sink:

```sh
git diff origin/main...HEAD | grep -nE '^\+.*(Secret|Key|Token|Password|Credential|Endpoint|URL)'
git grep -n '<field accessor>' HEAD -- internal pkg cmd
```

Then check each sink:

- **Resources.** A new resource type that carries the value must be `meta.Sensitive`, or `internal/app/resources/access.go` serves it to any role, and the node API serves it to readers as a generated kind. Redaction (`redactable.Register` and `redact:` tags) applies only to types registered for it.
- **Logs, events and errors.** No secret, and no URL that may carry credentials, in a log line, an error returned to the client, or a Kubernetes event. Review of #261 found a manifest name printed in an error, and on older nodes that name is the raw URL with its credentials. The gRPC log middleware hides only the `token` key (`sensitiveFields` in `pkg/grpc/middleware/log/log.go`).
- **ConfigMaps and other objects the node publishes.** A ConfigMap is readable by anyone with `get` in its namespace. Publishing the machine CA certificate (#227) is fine; anything with a private key or a token is not.
- **Support bundles.** `talosctl support` collects resources and logs; since `8083fc531` it writes the bundle unencrypted unless the user names recipients with `--encrypt-to`. A new sensitive resource or log must be left out of the bundle or redacted.
- **etcd snapshots and backups.** Who can take one (`EtcdSnapshot` in `rules` allows `os:operator` and `os:etcd:backup`, inherited from Talos), where it goes, and whether the destination credentials and the snapshot itself end up in a readable place.
- **Credentials for external services** (an S3 bucket for backups, an OTLP collector, a registry mirror): a new setting must not put them in a URL, must be redacted in `Redact` of its document, and must not reach a reader through a status resource.

Evidence: the grep above with every sink named, and a test that reads the new resource with `os:reader` and expects `PermissionDenied` or a redacted value.

### Untrusted input

- Network input: parse before use, bound the size, and reject unknown fields, as the node API does for request bodies (the `misspelled field` case in `server_internal_test.go`).
- Configuration input that reaches a path, a command or a URL: join paths inside a root, never with `filepath.Join` on a user value alone; no `sh -c`; no value starting with `-` passed as an argument.
- TLS: no `InsecureSkipVerify` without a verification of its own (CodeQL found one in `internal/app/diagnostics/httpcheck.go`, fixed in `c4e09a817`). A setting named `insecure` must do what its documentation says; review of #325 found one that switched TLS off although the field said it only skipped verification.

### Pre-authentication paths

Maintenance mode answers anyone on the network, and design 0001 adds a one-time token that a node in maintenance mode exchanges for a kubeconfig.
For any change that runs before the node has a configuration:

- What does an unauthenticated caller see and change? Only non-sensitive reads and the first configuration may be possible.
- For the one-time token, when it lands: is it compared in constant time, accepted once, bound to this node, and removed after use and on reset? Does it appear in the console log, in a resource or in the support bundle?

For a change to the policy sources, `policy.33` or labels, the [reviewing-selinux-changes](../reviewing-selinux-changes/SKILL.md) skill rebuilds and diffs the compiled policy.

### GitHub workflows

- `pull_request_target` runs with secrets on code from forks. On `origin/main` only the generated `project-auto-add.yaml` uses it, with `permissions: {}` and no checkout of the pull request. Any new use is a `BLOCKER` unless the job never checks out or runs pull request code.
- A job that holds secrets or runs on `[self-hosted, heimdall, kvm]` must not run code from forks. A `github.event.pull_request.head.repo.full_name == github.repository` condition in the workflow is not that boundary on a `pull_request` event: the workflow file comes from the merge commit, so the fork can delete the condition in its copy. The boundary is where the job runs (a runner the fork cannot reach, or a fresh machine per job) and whether a maintainer approves the run.
- Every action is pinned to a commit that its repository published; `heimdall-action-pins.yaml` runs `hack/heimdall/check-action-pins.sh` and fails otherwise.
- Token permissions are the smallest the job needs, set at the top of the workflow and narrowed per job; `actions/checkout` uses `persist-credentials: false`.
- A value from the event (a branch name, a title, a label) is passed through `env:`, never expanded inside `run:`.
- `heimdall-redteam.yaml` attacks a booted cluster on the runners; a change that widens what it publishes, or who can trigger it with a label, needs the same scrutiny.

## Write the findings

Put each finding in the code-review format.
For a privilege finding, the evidence is one of:

- a test that calls with the lower role and gets through, or the fixed version of it that expects `PermissionDenied` or 403;
- the SubjectAccessReview request the handler sends (resource, subresource, verb) and the ClusterRole rule that allows it;
- a run on a live cluster with a user bound only to the reader or operator ClusterRole, with the command and its output;
- for a secret, the grep that shows the flow from the configuration to a sink a reader can see.

A suspicion without one of these is a question, not a finding.
A reviewer may not withdraw a finding later without stronger evidence than the one that raised it, such as a guard found and read in the code.

End the security part of the review with what you checked and found clean, so that a negative result is visible, for example:

```markdown
**Privilege checks.**
- New kind `etcdalarms`, verbs get, list, create: `nodeRole(create)` returns Operator; the handler calls `EtcdAlarmDisarm`, which `rules` allows for Admin and Operator. Reader gets 403 directly and through kube-apiserver (test `TestEtcdAlarmRoles` in this pull request).
- No new metadata key, no new listener, no new resource type.
- Not checked: SELinux under `enforcing=1`; the change adds no process or file.
```

## Credits

The threat-model table, the "never do to the host" list and the dispositions follow ideas from the `threat-model` and `audit-authz` skills of [alpha-omega-security/scrutineer](https://github.com/alpha-omega-security/scrutineer) (MIT, commit `d5257007eb84edb7323c55127380f2fb715c0e36`). No text was copied; the wording and the HeimdallOS content are our own.
