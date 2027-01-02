---
name: checking-talos-compatibility
description: Prove that a HeimdallOS change keeps the node compatible with Talos v1.15.0 - the gRPC API (buf breaking against the Talos descriptors), the machine configuration (decode with the v1.15.0 machinery, schema and registry diffs, unchanged meaning and defaults), the COSI resource types that talosctl, Omni and the Terraform provider read, talosctl behaviour, the upgrade from Talos and from the previous HeimdallOS release, and the way back to Talos. Enforces the rule that new behaviour comes only under new names. Use for code-review step 4 item 2, and whenever a pull request touches api/, pkg/machinery/config, pkg/machinery/resources, cmd/talosctl, cmd/heimdall-talosctl, the install or upgrade path, or a default. Not for deciding whether a feature belongs in HeimdallOS at all; use weighing-a-change for that.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Checking Talos compatibility

HeimdallOS promises, for now, that clusters, tools and configurations made for Talos keep working, and that a cluster can move from Talos to HeimdallOS and back.
The Talos release we track is `v1.15.0`; the tag is in the `heimdall` clone.
This skill proves that a pull request keeps that promise; it plugs into the [code-review](../code-review/SKILL.md) skill, step 4, items 2 (compatibility) and 4 (security, where a change of roles, resource sensitivity or defaults also changes what a Talos client sees).
The rules come from the "Compatibility with Talos" section of [docs/process/code-review.md](https://github.com/HeimdallOS/heimdall/blob/main/docs/process/code-review.md); a break of them is a `BLOCKER` unless an accepted design in `docs/design/` allows it.

## The rule: new behaviour under new names

New behaviour goes into a new configuration document, a new API group (`node.heimdallos.dev`), a new protobuf package under `api/heimdall/`, or a new resource type.
It never goes into a new field of an inherited document, message or resource.
Talos can add a field of the same name with another meaning in its next release, and a Talos node refuses a configuration that carries a field it does not know, so the user can no longer go back.
PR #280 shows the reasoning applied: it passes "allow quorum loss" as the gRPC metadata key `x-heimdallos-allow-quorum-loss`, not as a field of the Talos request messages, because a later Talos could give that field number another meaning.

A change to an inherited behaviour, such as a new default, a new refusal or a changed meaning, needs three things: an accepted design, an escape hatch that restores the Talos behaviour, and a test that pins both.
The removal of the Sidero discovery endpoint from the defaults (#28, commit `c0ae83253`) is the model: `RegistryServiceConfig.Enabled` now also needs an endpoint, design 0002 describes the in-cluster replacement, a user who sets the endpoint gets the Talos behaviour back, and `TestConfigEncodingStability` pins the old wire format with `generate.WithInClusterDiscovery(false)`.

Known, accepted breaks on `origin/main`, which a reviewer does not report again:

- the Talos hypervisor was removed (#29, `315f195d0`): `api/machine/hypervisor.proto`, `contentlibrary.proto`, `storagepool.proto`, `resource/definitions/hypervisor/hypervisor.proto`, the documents `VirtualMachineConfig`, `VirtualMachineProfileConfig`, `ContentLibraryConfig`, `StoragePoolConfig`, and their resource types;
- `TaskEvent` in `api/machine/machine.proto` gained `string message = 3` (`fcef08f34`), a new field in an inherited message. It is the kind of addition to avoid; a new one needs a design that explains why `api/heimdall/` would not do.

HeimdallOS-only names on `origin/main`: the documents `KubeMachineCAConfig`, `NodeMetricsConfig` and `ShutdownConfig`, the resource type `DiscoveryServiceCertificates.secrets.talos.dev`, and the gRPC service `heimdall.diagnostics.Diagnostics`.

## 1. List what the change touches

```sh
git diff --name-only origin/main...HEAD | grep -E '^(api/|pkg/machinery/(config|resources|client|role)/|cmd/talosctl/|cmd/heimdall-talosctl/|cmd/installer/|internal/pkg/(meta|partition|install)/)'
```

For each inherited file (one that exists in `v1.15.0`, `git cat-file -e v1.15.0:<path>`), the checks below apply in full.
A new file under a new name usually passes them by construction; check it anyway, because registration points such as `pkg/machinery/resources/resources.go` and the document registry are shared.

## 2. The gRPC API

`make lint-protobuf` runs `buf lint` and then `buf breaking` of the current descriptors against the committed `api/lock.binpb`.
That lock file is still the one from Talos `v1.15.0` (the `Dockerfile` stage `lint-protobuf`), so on `origin/main` the check fails with exactly the four accepted hypervisor deletions, and no workflow runs it.
Run it yourself, without the full Docker build, with the `buf` version pinned in `tools/go.mod`:

```sh
go install github.com/bufbuild/buf/cmd/buf@v1.76.0
mkdir -p /tmp/compat-head
git archive HEAD api | tar -x -C /tmp/compat-head
git show v1.15.0:api/lock.binpb > /tmp/compat-talos.binpb
cd /tmp/compat-head/api
buf build --exclude-source-info -o /tmp/compat-head.binpb
buf breaking /tmp/compat-head.binpb --against /tmp/compat-talos.binpb
```

On `origin/main` the output is exactly this, and `buf` exits with status 100:

```text
<input>:1:1:Previously present file "machine/contentlibrary.proto" was deleted.
<input>:1:1:Previously present file "machine/hypervisor.proto" was deleted.
<input>:1:1:Previously present file "machine/storagepool.proto" was deleted.
<input>:1:1:Previously present file "resource/definitions/hypervisor/hypervisor.proto" was deleted.
```

Any other line on the pull request's head is a `BLOCKER`: a removed, renumbered or retyped field or RPC.
`buf` checks the wire format only, so then check the meaning by reading the diff of every inherited `.proto` and its handler:

- Does a new field of an inherited message have a zero value that keeps the old behaviour? A Talos client never sets it.
- Does an existing field keep its meaning, its unit and its default? A field that used to be ignored and now has an effect is a change of meaning.
- Does an existing RPC keep its roles in `rules` (`internal/app/machined/pkg/system/services/machined.go`)? Taking a role away breaks Talos tools that use it; adding one is a security question for the `auditing-privilege` skill.

## 3. The machine configuration

### A Talos node must still accept what it accepted, and HeimdallOS must accept what Talos accepts

Decode the configurations that the change adds or documents (examples, test data, the documentation page) with the Talos `v1.15.0` machinery.
The quickest way is `talosctl` of `v1.15.0` from the Sidero release:

```sh
gh release download v1.15.0 -R siderolabs/talos -p talosctl-linux-amd64
chmod +x talosctl-linux-amd64
./talosctl-linux-amd64 validate --mode metal --config example.yaml
```

The decoder in `pkg/machinery/config/configloader/internal/decoder/decoder.go` refuses two things that matter here: unknown keys (`dec.KnownFields(true)` and `xyaml.CheckUnknownKeys`) and unknown document kinds (`registry.New`, error `ErrNotRegistered`).
These are the real messages, from the pull request #325 field and from a HeimdallOS document:

```text
error decoding document /v1alpha1/ (line 1): unknown keys found during decoding:
machine:
    telemetry:
        endpoint: otelcol.example.com:4317

error decoding document v1alpha1/NodeMetricsConfig/ (line 5): "NodeMetricsConfig" "v1alpha1": not registered
```

The first is a `BLOCKER`: #325 added `machine.telemetry` to the inherited `v1alpha1` document, so any configuration that uses it cannot be applied to a Talos node or kept across a move back.
The second is expected for a new document; it is what the release notes and the way back to Talos (section 7) must tell the user to remove.

To decode many files, or to test a Go-level behaviour, run a small program against the machinery of the tag; `pkg/machinery` is its own Go module:

```sh
mkdir -p /tmp/compat/prog && cd /tmp/compat
git -C <heimdall> archive v1.15.0 pkg/machinery | tar -x
cat > prog/go.mod <<'EOF'
module talos115decode

go 1.26

require github.com/siderolabs/talos/pkg/machinery v1.15.0

replace github.com/siderolabs/talos/pkg/machinery => /tmp/compat/pkg/machinery
EOF
cat > prog/main.go <<'EOF'
package main

import (
	"fmt"
	"os"

	"github.com/siderolabs/talos/pkg/machinery/config/configloader"
)

func main() {
	failed := false
	for _, path := range os.Args[1:] {
		if _, err := configloader.NewFromFile(path); err != nil {
			fmt.Printf("%s: refused by Talos v1.15.0: %v\n", path, err)
			failed = true
			continue
		}
		fmt.Printf("%s: accepted by Talos v1.15.0\n", path)
	}
	if failed {
		os.Exit(1)
	}
}
EOF
cd prog && go mod tidy && go run . <files>
```

The other direction matters as much: every configuration in `pkg/machinery/config/types/v1alpha1/testdata/stability/` and in the compatibility corpus (below) must still load on the pull request's head, with the same result.

### No new field in an inherited document, no document that Talos could claim

Diff the generated JSON schema of the tag with the head; every property of an inherited document that appears only on the head is a new field in that document:

```sh
props() { jq -r '."$defs" | to_entries[] | .key as $k | (.value.properties // {} | keys[] | "\($k).\(.)")' | sort; }
diff <(git show v1.15.0:pkg/machinery/config/schemas/config.schema.json | props) \
     <(git show HEAD:pkg/machinery/config/schemas/config.schema.json | props) | grep '^>'
```

On `origin/main` the only additions are properties of `k8s.KubeMachineCAConfigV1Alpha1`, `k8s.MachineCAConfigMap`, `runtime.NodeMetricsConfigV1Alpha1` and `runtime.ShutdownConfigV1Alpha1`.
A line that starts with `> v1alpha1.` is a `BLOCKER`.
If the pull request did not regenerate the schema, that is a finding of its own (the reviewer of #325 found a hand-edited generated file and a schema without the new fields); regenerate with `make generate` and `make docs` on the runner before you diff.

List the document kinds the change registers:

```sh
comm -13 <(git grep -h -o 'registry.Register(\s*[A-Za-z0-9_.]*' v1.15.0 -- pkg/machinery/config | sort -u) \
         <(git grep -h -o 'registry.Register(\s*[A-Za-z0-9_.]*' HEAD -- pkg/machinery/config | sort -u)
```

For each new kind, search upstream Talos for the same name, because a later Talos document with that name and another shape would collide:

```sh
git fetch --filter=tree:0 upstream main
git grep -n '"<KindName>"' upstream/main -- pkg/machinery/config
```

Two open pull requests, #237 and #324, each add a document named `EtcdBackupConfig` with different contents; that is a duplicate for the maintainers, and the name must be checked against upstream in the same way.

### Meaning, defaults and validation

- Does an existing field keep its default for configurations that already exist? Read the `Default*` constants in `pkg/machinery/constants` and the accessors in `pkg/machinery/config/types/v1alpha1` that the change touches. A new default is a change of inherited behaviour (see the rule above).
- Does `TestConfigEncodingStability` (`v1alpha1_stability_test.go`) still pass without edits to its `testdata/stability/` files? Editing those files to make the test pass is a `BLOCKER` unless the design accepts the new output.
- Does validation refuse anything that `v1.15.0` accepted? Run the stability configurations and the corpus through the head's `talosctl validate`. A new refusal needs a deprecation warning for one minor release first.
- Does the change rename anything that lands on disk or in a cluster: a partition or ISO label, a path, a Kubernetes label, a resource name? The image cache stopped mounting when rebranding changed the ISO label from `TALOS_` to `HEIMDALLOS_` while the node still looked for `TALOS_` (#297, open PR #298). Renames follow design 0005, which keeps the legacy names in compatible mode.

## 4. Resource types and namespaces that Talos tools read

`talosctl get`, Omni, the Terraform provider and talm read COSI resources through the Talos API by type and namespace, and decode their specs by the protobuf field numbers in the `protobuf:"N"` struct tags.

```sh
diff <(git grep -h -o 'resource.Type("[^"]*")' v1.15.0 -- pkg/machinery/resources | sort -u) \
     <(git grep -h -o 'resource.Type("[^"]*")' HEAD -- pkg/machinery/resources | sort -u)
git diff v1.15.0 HEAD -- pkg/machinery/resources ':(exclude)*deep_copy*' | grep -E '^[-+].*(protobuf:"|NamespaceName|Sensitivity)'
```

On `origin/main` the first diff shows only the hypervisor and storage pool removals and the new `DiscoveryServiceCertificates.secrets.talos.dev`, and every line of the second comes from the deleted hypervisor and storage pool files.

- A removed or renamed type or namespace is a `BLOCKER`.
- A changed `protobuf:"N"` tag on an existing spec field breaks every client that decodes it.
- A type that moves from `meta.NonSensitive` to `meta.Sensitive` makes it admin-only for Talos clients; the reverse exposes its contents to readers.
- A new type must be listed in `pkg/machinery/resources/resources.go`, or the API answers `resource type "<Type>" is not supported`; the reviewer of #325 met exactly this error with the real access rules.

## 5. talosctl

Each release ships two clients: `talosctl-<platform>`, built from the inherited `cmd/talosctl`, and `talosctl-alias-<platform>`, the thin Apache-2.0 client in `cmd/heimdall-talosctl` that translates old commands into node API calls with the table in `translations.json` (`heimdall-release-clients.yaml`).

- A change to `cmd/talosctl` must keep commands, flags, output and exit codes of `v1.15.0`, because scripts parse them. Compare `--help` and a real run of the old and the new binary.
- A change to the alias is checked live by `hack/heimdall/e2e-talosctl-alias.sh`, which `hack/heimdall/e2e-nodeapi.sh` runs: every translated command must print the equivalent `kubectl` command and return what the node API returns, and every command it cannot translate must be refused with a reason before anything is sent.
- `talosctl` of `v1.15.0` from Sidero must still work against a HeimdallOS node built from the pull request (`docs/testing/strategy.md`, "Compatibility").

## 6. Upgrades

A change to the install or upgrade path, to data on disk, to META or to the format of a stored resource needs upgrade evidence on the reviewed commit:

- **From the previous HeimdallOS release:** the scenario `tests/scenarios/upgrade/rollback.yaml` installs `previous` (the runner flag `-version-previous`), upgrades every node under load and rolls two back. `hack/heimdall/e2e-nodeapi-upgrade.sh` upgrades through the node API.
- **From Talos `v1.15.0`:** no automated test covers it on `origin/main`. The evidence is a run on the project's runners (the `running-e2e-on-runners` skill): boot a cluster from the Talos `v1.15.0` assets with the Sidero `talosctl`, run `talosctl upgrade --image <installer built from the pull request>` on each node, and record `talosctl version`, `talosctl health` and the state of the workloads.
- **Stored formats:** can the new code read everything that `v1.15.0` and the previous HeimdallOS release wrote? Upstream `ada51ff69601` is the example: META written by older Talos used an earlier shape of the encryption configuration, and newer code failed to read it after an upgrade.

## 7. The way back to Talos

Issue #152 asks that a cluster can move back to Talos without leftovers, and design 0005 requires a node to return to compatible naming before a downgrade.
A Talos node reads the stored machine configuration with the same decoder as above, so every HeimdallOS document and every HeimdallOS-only value in it must be removed before the move.
For a change that adds anything a Talos node cannot read, check that:

- the release notes name what the user must remove first, for example `talosctl patch mc` with a `$patch: delete` for the new document;
- the documentation page for going back to Talos lists it;
- objects the node created in the cluster are cleaned up or named: the `v1alpha1.node.heimdallos.dev` APIService stays after the last HeimdallOS node leaves (#152), and a ConfigMap published by `KubeMachineCAConfig` stays until someone deletes it;
- a default that HeimdallOS changed has a value the user can set so that Talos behaves the same after the move (the discovery endpoint of #28 is the example).

## 8. The compatibility corpus

PR #120 (open, `test(compat): validate machine configs on disposable QEMU nodes`) adds `tests/compat/` and the `hack/heimdall/compat-*.sh` scripts: ten configurations validated with `talosctl` and applied to maintenance-mode QEMU nodes, a client matrix with upstream `talosctl`, and checks with the Terraform provider, talhelper, talm and Cluster API; Omni is outside the matrix.
Until it merges, fetch it and run the client validation with the pull request's client:

```sh
git fetch origin pull/120/head:refs/remotes/pr/120
git worktree add ../compat-120 pr/120
cd ../compat-120
TALOSCTL=/absolute/path/to/talosctl hack/heimdall/compat-corpus.sh
```

The node acceptance and the ecosystem checks run on the KVM runners through `heimdall-compat.yaml` on that branch.
Add a configuration to the corpus when the change touches a configuration area that none of the ten covers.

## Write the findings

Use the code-review format. Each compatibility finding carries one of:

- the `buf breaking` output line;
- the Talos `v1.15.0` decode or `validate` output for a configuration from the pull request;
- the schema, registry or resource-type diff line;
- the stability test that fails, or the fixture the pull request edited to make it pass;
- a run of `talosctl` `v1.15.0`, of an upgrade, or of a move back to Talos, with the commands and the output.

End with what you checked and found clean, for example:

```markdown
**Talos compatibility checks.**
- `buf breaking` against the `v1.15.0` descriptors: only the four accepted hypervisor deletions.
- Schema diff: new properties only in the new document `EtcdBackupConfig`; no `v1alpha1` property added. The name does not exist in upstream/main.
- The example configuration decodes with Talos `v1.15.0` except the new document ("not registered"); the release notes say to remove it before moving back.
- Not checked: upgrade from Talos `v1.15.0`; the change does not touch install, upgrade or stored formats.
```
