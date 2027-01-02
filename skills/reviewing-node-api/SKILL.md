---
name: reviewing-node-api
description: Review a change to the HeimdallOS node API, the node.heimdallos.dev/v1alpha1 group that internal/app/nodeapi serves on every node and that kube-apiserver aggregates through an APIService. Checks the API shape against design 0001 and the Kubernetes API conventions - action versus state objects, kinds, verbs and subresources, spec fields (enums, booleans, optional fields, defaults, durations), status and phase, error codes, discovery and OpenAPI, the role and ClusterRole entries, the talosctl alias table and the feature inventory, and what a mixed-version cluster sees during a rolling upgrade. Use for code-review step 4 items 1 and 2 when a pull request adds or changes a kind, verb, subresource, field or enum value in internal/app/nodeapi, or touches the alias table in cmd/heimdall-talosctl. Not for proving who may call what; use auditing-privilege for roles, SubjectAccessReview and secrets. Not for the gRPC API or the machine configuration; use checking-talos-compatibility for those.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Reviewing node API changes

The node API lets `kubectl` and every other Kubernetes client read and manage HeimdallOS nodes.
Every node runs `nodeapi` on port 50003; a control plane registers the `v1alpha1.node.heimdallos.dev` APIService, so the same group is reachable through kube-apiserver, and the control plane forwards each request to the node the object belongs to.
Nothing is stored: state kinds are read from COSI resources, and action kinds exist only for the length of the `create` request that carries them.
Once users and scripts create an object of a kind, its name, its fields and the values they accept are a contract, so a bad shape costs a deprecation to undo.

This skill reviews the shape of the API.
It plugs into the [code-review](../code-review/SKILL.md) skill, step 4, items 1 (purpose and design) and 2 (compatibility), and uses its severities and review format.
Whether a lower role can reach the new kind is the job of [auditing-privilege](../auditing-privilege/SKILL.md); run it on the same pull request, because every new kind needs both.
The gRPC API, the machine configuration and the behaviour of the inherited `talosctl` belong to [checking-talos-compatibility](../checking-talos-compatibility/SKILL.md).
A kind that design 0001 does not list needs a design first; [writing-a-design-doc](../writing-a-design-doc/SKILL.md) says how to write one.

Read everything below on `origin/main` of `heimdall`, not from memory, and read the pull request from its own ref:

```sh
git -C heimdall fetch -q origin
git -C heimdall fetch -q origin pull/<number>/head:refs/remotes/pr/<number>
git -C heimdall log --oneline origin/main..pr/<number>
```

The nodeapi pull requests of December 2026 form a chain in which each one contains the ones before it, so review only the top commit: `git show pr/<number>`.

## What to read first

- `docs/design/0001-kubectl-node-api.md`: the table of resources under "API group and resources" names each planned kind, what it replaces in `talosctl` and what it does. Check the `Status:` line too; on `origin/main` it still says `proposed`, and code-review requires an accepted design for node API changes.
- `internal/app/nodeapi/api.go`: the Go types of every hand-written kind, `ActionStatus` and the phases `PhaseAccepted` and `PhaseDryRun`.
- `internal/app/nodeapi/kinds.go`: the `resource*` constants, `handwrittenKinds`, `generatedKind`, `nodeRole` and `apiResource`.
- `internal/app/nodeapi/actions.go`: `decodeAction`, `checkActionMeta`, `checkTarget` and the handlers of `Reboot` and `Reset`, which new actions copy.
- `internal/app/nodeapi/discovery.go` and `internal/app/nodeapi/register.go`: discovery documents, the APIService and the three ClusterRoles.
- `cmd/heimdall-talosctl/translations.json`, `hack/heimdall/generate-alias.py` and `tests/inventory/inventory.yaml`.
- The Kubernetes [API conventions](https://github.com/kubernetes/community/blob/main/contributors/devel/sig-architecture/api-conventions.md) and [Changing the API](https://github.com/kubernetes/community/blob/main/contributors/devel/sig-architecture/api_changes.md). Cite the section you apply, for example "api-conventions, Units".

## 1. Action or state

Decide first which of the two kinds of resource the change adds, because most other questions follow from the answer.

A **state kind** describes something that exists on the node.
Its objects have stable names, it serves `get` and `list` (and `watch` where COSI can watch), and its contents come from the node; `nodeinfos`, `nodeservices` and the generated COSI kinds are state kinds.
An **action kind** asks the node to do something once.
It serves only `create`, the server generates the name from `metadata.generateName` or from the node name (`checkActionMeta`), the object is never stored, and its status is returned once, in the response to the `create`; `reboots`, `resets` and `upgrades` are action kinds.
Kubernetes has the same split: `TokenReview`, `SubjectAccessReview` and the pod `eviction` subresource are create-only objects that nothing stores.

Check these questions:

- Does the new kind have the role that design 0001 gives the same name? A plural is taken for good once it ships. In PR #293 `machineconfigs` arrived as a create-only action, while the design describes it as one object per node with `get`, `edit`, `patch` and a diff; issue #308 was still working out that shape, and a maintainer took the pull request out of the merge chain because the action would have fixed the other API first. If the shape differs, the pull request must change the design in the same set of pull requests, or use another name.
- For an action: what does the user see after `Accepted`? The response is the only status the action will ever have. Anything that can fail after the node accepted the request must either be checked before the node accepts it, or show up in a state kind that the status message names. Commit `18cfaec5e` is the example: an `Upgrade` with a misspelled image was accepted and failed minutes later where nobody looked, and the fix made nodeapi pull the image first. PR #321 does the other half right: the message of an accepted `EtcdRecovery` names `kubectl get etcdmembershipstatuses`, where the controller writes the error of a failed restore.
- Does a server-side dry run run every check that the real request runs? A dry run that returns `DryRun` for a request that the real run would refuse is a `MAJOR` finding. Compare the two code paths line by line; the dry-run branch must come after the last check, as it does in `createReset`.
- Does the action depend on state left by an earlier request, such as an uploaded file? Then say how the user sees that state, and whether the action names which state it uses.
- For a state kind: is the data read from a COSI resource, or does the handler compute it from machined calls on every request? A computed state kind needs a reason in the design, because `watch` and the generated columns come for free only with COSI.

## 2. Kinds, verbs and subresources

Each hand-written kind is one `kind` literal in `kinds.go` and one `resource*` constant.
Check:

- `Kind` is CamelCase and singular, `Plural` and `Singular` are lower case, and `Plural` is the constant (api-conventions, "Types (Kinds)"). Short names go in `ShortNames` only when `talosctl` users know them already.
- The plural does not hide a generated kind by accident. `kinds()` drops a COSI type whose plural a hand-written kind already uses, so the COSI resource disappears from `kubectl` without any error. Find the collisions with the COSI types in the inventory:

  ```sh
  git show pr/<number>:internal/app/nodeapi/kinds.go | grep -E '^\s+resource[A-Za-z]+\s+= "' | awk -F'"' '{print $2}' | sort > hw.txt
  git show origin/main:tests/inventory/inventory.yaml | grep -E 'id: resource\.' | sed 's/.*id: resource\.//' | cut -d. -f1 | tr A-Z a-z | sort -u > cosi.txt
  comm -12 hw.txt cosi.txt
  ```

  `etcdmembers` hides `EtcdMembers.etcd.talos.dev` on purpose, because the hand-written kind lists the members of the cluster. `diagnostics` (commit `dc9ecdd06` in the chain) hides `Diagnostics.runtime.talos.dev` and delegates its `list` to the generated kind, so `kubectl get diagnostics` still works. A new collision needs one of these two answers in the code comment.
- `Verbs` lists exactly what the handler serves. `verbOf` answers any other verb with 405 (`errMethodNotSupported`), and discovery advertises `Verbs` as they are, so a listed verb without a handler is a broken promise to every client that reads discovery.
- A subresource appears in three places: `apiResourceList` in `discovery.go` (with its own verbs), the flag on its kind that the request parser checks (`HasLog` on `origin/main`; the chain adds `subresources()` and `allowsSubresource`), and the roles (see section 6). A name reused for a different direction needs a dispatch that tells them apart: in PR #321, `snapshot` is downloaded with GET from `etcdsnapshots` and uploaded with POST to `etcdrecoveries`, and `dispatch` checks `TakesSnapshot` before the older case.
- In this API the name segment of a subresource path is the node name, because nothing is stored: `etcdsnapshots/<node>/snapshot`, `etcdrecoveries/<node>/snapshot`. A new subresource follows that, or says why not.
- A kind served only on one path, such as `DirectOnly` in PR #321, is still listed in aggregated discovery, and `authorize` runs before the path check, so a user without a ClusterRole for it gets 403 and never sees the reason. Check that the pull request accepts this or reorders it, and that the error says where to send the request.
- `ClusterWide` is set only for kinds that describe the cluster rather than one node, so that the control plane answers them itself instead of fanning out.

## 3. Spec fields

The rules below come from the API conventions, the reviewer rules of kueue and calico, and the existing types in `api.go`.

- **Decoding.** Every action decodes its body with `decodeAction`, which refuses unknown fields and matches names exactly, and validates with `checkActionMeta`, which checks `apiVersion`, `kind` and `spec.nodeName`. A handler that uses `json.Unmarshal` accepts `confirmNodename` without an error and is a `BLOCKER`; the `misspelled field` case in `server_internal_test.go` is the test to copy.
- **The target node.** `spec.nodeName` is required and `checkTarget` refuses a request that reached another node. A destructive action also carries `spec.confirmNodeName`, checked against the hostname with `checkConfirmation`, as `Reset` does and `EtcdRecovery` does in PR #321.
- **Enumerations.** An enum field is a `string` with a closed set of values, parsed through a map such as `rebootModes` or `resetModes`; an unknown value is refused with `field.NotSupported` that lists the allowed values, and the empty string means the documented default. The API conventions ask for CamelCase values ("Constants"). The existing values (`powercycle`, `system-disk`, `no-reboot`) are lower case because the alias copies the `talosctl` flag value into `spec.mode` as it is (`translate.go`). So a kind that replaces a `talosctl` command uses the values of that command's flag, and any other enum uses CamelCase; one kind never mixes the two spellings.
- **Field comments.** The Go comment of every new field says what it does and, for an enum, lists every value with its meaning and the default. It does not mention values the pull request does not implement (kueue, `api-field-comments`). A reader must be able to write a correct object from `api.go` alone until the OpenAPI schema describes the fields.
- **Booleans.** The conventions say to think twice about a `bool`, because many start as yes-or-no and become a choice among three (api-conventions, "Primitive types"); calico's rule is `fooBar: Enabled | Disabled` instead of `fooBarEnabled`. In this API a `bool` is fine for an acknowledgement that switches off one safety check (`allowQuorumLoss`, `skipHashCheck`) and for a mirror of a `talosctl` boolean flag that the alias translates (`graceful`, `reboot`, `stage`). For anything else, ask what the third value would be; if one is plausible, use an enum. A boolean whose default is `true` must be a pointer, as `Graceful *bool` is, or the zero value cannot be told from "not set".
- **Optional fields and defaults.** An optional field has `omitempty` and a zero value that means the documented default; adding one to an existing kind must keep the meaning of every object that omits it (api_changes, "Adding a field"). Where the default decides what happens, the response shows what was used, as `ResetStatus.Wipes` and `Summary` do.
- **Durations and numbers.** Durations are integers with the unit in the name, `timeoutSeconds`, not Go duration strings, because every client would need Go's parser (api-conventions, "Units"). Integers are `int32` or `int64`, not `int`. PR #293 used `tryModeTimeout: 2m` parsed with `time.ParseDuration`; the alias can convert the `talosctl --timeout` flag into seconds.
- **Unions.** When a spec grows mutually exclusive options, group them in a sub-struct with one member per option (calico's union pattern) rather than a flat set of fields with rules between them.
- **Secrets in the echo.** The response repeats the spec. If a spec field carries a secret, such as a whole machine configuration, ask whether the response must repeat it; where it may flow is checked by auditing-privilege under "Secrets and where they may flow".

## 4. Status, phases and errors

- An action's status embeds `ActionStatus`: `phase`, `actorID` and a `message` that names the node and the next command. New phase values are CamelCase, are added to the constant block next to `PhaseAccepted`, and are documented on `ActionStatus.Phase`. The conventions deprecate `phase` for stored objects in favour of conditions ("Typical status properties"); for a response that is never stored and never changes, a phase is acceptable, but a state kind that reports progress uses fields or conditions that the node updates.
- `Accepted` means the node started the action. A handler that sets it before the machined call returns, or after an error it ignored, is a `BLOCKER`.
- Errors follow the HTTP codes of the conventions ("HTTP Status codes"): 422 through `errInvalid` with a field path for a wrong spec, 400 for a body that cannot be decoded, 403 for a missing role, 404 for an unknown kind or name, 405 for a verb the kind does not serve, 503 through `errUnavailable` when the node cannot answer yet. A refusal from machined is not consistent yet: `createReset` sends it as 400 with the node name, while `createReboot` returns a plain error, which `statusOf` turns into 500. A new handler wraps the refusal in an `apierrors` type so that the client gets a 4xx code, or explains why the error is internal.
- A status field that copies a number uses an integer type and a unit, and a list uses `omitempty`, as `ResetEtcdStatus` does.

## 5. Discovery and OpenAPI

Discovery comes from `kinds()`, so a new kind is listed automatically; a subresource is listed only if `apiResourceList` adds it.
Check it live with a kubeconfig for the cluster, or for one node:

```sh
kubectl api-resources --api-group=node.heimdallos.dev -o wide
kubectl get --raw /apis/node.heimdallos.dev/v1alpha1 | jq '.resources[] | {name, verbs}'
```

In the unit tests, `TestDiscovery` in `server_internal_test.go` is where a new kind or subresource gets its assertion; PR #321 adds one for `etcdrecoveries/snapshot`.

On `origin/main`, nodeapi serves no OpenAPI document, so `kubectl create -f` on a direct connection to a node fails unless the user passes `--validate=false`; PR #321 tells its users to do that.
PR #327, open at the time of writing, serves `/openapi/v3` generated from `kinds()` and an empty `/openapi/v2`, with the fields of the objects left open.
If it has merged, a new kind appears in the document without code of its own; check that `kubectl create -f` without `--validate=false` works on a direct connection and that `kubectl explain <kind>` finds the kind.
If it has not, a pull request that documents `--validate=false` is correct for now and must not add its own workaround.

## 6. Roles and ClusterRoles

The full privilege audit is in [auditing-privilege](../auditing-privilege/SKILL.md).
From the point of view of the API shape, check only that the new kind appears everywhere a role is decided, and that its role matches Talos:

- `nodeRole` in `kinds.go`, with `adminActions` and `operatorSubresources` where the chain has them.
- The reader, operator and admin rules in `clusterRoleRules` in `register.go`, including a `<plural>/<subresource>` entry for every subresource.
- The same role as the equivalent gRPC method in the `rules` map of `internal/app/machined/pkg/system/services/machined.go`. A lower role is a privilege finding for auditing-privilege. A higher role is a compatibility question for this skill: `EtcdSnapshot` allows `os:etcd:backup` in Talos, but `allowedRoles` in `auth.go` knows only admin, operator and reader, so a holder of `os:etcd:backup` cannot take a snapshot through the node API. The pull request says whether that is intended.

During a rolling upgrade, every control plane force-applies its own ClusterRoles every `registerInterval` (5 minutes) with the same field manager (`register` in `register.go`).
A control plane that still runs the previous release therefore puts back the old rules until it is upgraded: a new grant comes and goes, and a narrowed grant is widened again.
A change to `clusterRoleRules` states this in the release note, or it changes how the rules are applied.

## 7. The alias table and the inventory

The `nodeapi_resource` category of the inventory lists every `resource*` constant in `internal/app/nodeapi` (`tests/inventory/generate/nodeapi.go`).
A new constant changes `tests/inventory/inventory.yaml`, and the pull request must commit the result of `make inventory`.
The `heimdall-inventory.yaml` workflow reports a stale file but runs with `continue-on-error: true`, so nothing stops a merge; check it yourself:

```sh
git show pr/<number>:tests/inventory/inventory.yaml | grep -c 'id: nodeapi\.'
git show pr/<number>:internal/app/nodeapi/kinds.go | grep -cE '^\s+resource[A-Za-z]+\s+= "'
```

The two counts must match.

The thin `talosctl` in `cmd/heimdall-talosctl` translates old commands with `translations.json`, which `hack/heimdall/generate-alias.py` generates from the inventory; a command is translated only if its path is in `SUPPORTED`, and every other command is refused with "No node API equivalent is implemented".
When a new kind replaces a `talosctl` command (the "Replaces" column of design 0001), the pull request either adds the command and its flags to `SUPPORTED`, implements the translation in `translate.go`, regenerates the table and runs `hack/heimdall/e2e-talosctl-alias.sh`, or says in the description that the alias follows in a named pull request.
A refusal that the pull request makes false, without either, is a `MAJOR` finding: the alias tells users that no equivalent exists when one does.

## 8. Versions and deprecation

The group has one version, `Version = "v1alpha1"` in `api.go`, and no conversion code.
The Kubernetes rules allow an alpha version to break ("Incompatible API changes"), but the reason for care here is the rolling upgrade, which the kueue reviewer rule on deleted backward-compatibility code describes: objects and clients of the previous release must keep working while the nodes are mixed.

- Removing or renaming a kind, verb, subresource, spec field or enum value that the previous HeimdallOS release served is a `BLOCKER` unless the pull request has a deprecation note in the release notes and the alias of the previous release still gets a clear answer. The alias client of release N-1 keeps sending the old shape to upgraded nodes.
- A control plane on the new release forwards to nodes on the old one. An old node answers an unknown kind with 404 (`parseRequest`) and an unknown field with 400, because `decodeAction` is strict. Both fail closed, which is right; check that the user can tell from the message that the target node is older, or that the pull request says it cannot.
- Each kube-apiserver reaches the nodeapi on its own node (the Service is an `ExternalName` pointing to `localhost`), so during an upgrade discovery differs between API servers. A client that caches discovery can see a kind appear and disappear.
- Moving to `v1beta1` or adding a second version needs its own design: conversion, a storage question for any future stored kind, and the alias.

## Proof

A finding about the shape of the API needs one of these:

- the line in `api.go` or `kinds.go` and the rule it breaks, with the section of design 0001 or of the API conventions;
- a request and its response, from a unit test with `nodeRequest` and `fakeMachine` in `server_internal_test.go` or from a live node with `kubectl`;
- the discovery output, or the inventory and alias counts above;
- for a mixed-version claim, the code path on both releases.

A rule from the conventions that the existing API already breaks, such as the lower-case enum values, is not a finding against a pull request that follows the existing API; report it only when the pull request adds a new case of it without a reason.
A reviewer may not withdraw a finding without stronger evidence than the one that raised it.

## Write the findings

Use the code-review format and severities.
End the node API part of the review with what you checked and found clean, for example, from PR #321:

```markdown
**Node API checks.**
- `EtcdRecovery` is an action kind: create only, generated name, status returned once; the message names `kubectl get etcdmembershipstatuses`, where the controller writes a failed restore.
- Design 0001 lists `etcdrecoveries`; the pull request adds the safety rule to the design.
- Strict decoding, `spec.nodeName`, `checkTarget` and `spec.confirmNodeName` as in `Reset`; dry run after the last check.
- Discovery lists `etcdrecoveries/snapshot` with `create` (`TestDiscovery`).
- Not clean: the inventory and the alias table are not updated (`nodeapi.etcdrecoveries` missing; `bootstrap --recover-from` still refused).
```

## Credits

The checklist areas (spec and status, enumerations, optional fields and defaults, status, error handling) follow the `k8s-api-review` skill of [bootc-dev/bootc-operator](https://github.com/bootc-dev/bootc-operator) (`.agents/skills/k8s-api-review/SKILL.md`, commit `4af93e8b8173bd967fbc5d25626a4afffc15b4a2`, Apache-2.0).
We dropped its CRD-only and controller items (kubebuilder markers, CEL validation, finalizers, owner references, watches and informers), because nodeapi stores no objects and runs no controller.
The rule on deleted backward-compatibility code and the rule on field comments come from the reviewer skills of [kubernetes-sigs/kueue](https://github.com/kubernetes-sigs/kueue) (`cmd/experimental/skills/reviewer/buggy-behavior/deleted-backwards-compatibility-code/SKILL.md` and `reviewer/api-field-comments/SKILL.md`, commit `c3f077107074f4c41b28916997d192f858a60388`, Apache-2.0, copyright The Kubernetes Authors).
Enums over booleans and the union pattern come from the `design-kubernetes-api` skill of [projectcalico/calico](https://github.com/projectcalico/calico) (`.claude/skills/design-kubernetes-api/SKILL.md`, commit `ba4493466afd71bffb084c030493572276cc8b8b`, Apache-2.0).
The rules cited by section come from the Kubernetes API conventions and "Changing the API" in [kubernetes/community](https://github.com/kubernetes/community) (commit `fe52063599ddeecef8f13aaa405d5d382e87ba49`, Apache-2.0).
The wording and all HeimdallOS content are our own.
