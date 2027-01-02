---
name: reviewing-selinux-changes
description: Review a HeimdallOS change to the SELinux policy or to SELinux labelling - the CIL sources in internal/pkg/selinux/policy, the committed policy.33, the selabel directory, labels that services, containers, files, mounts and volumes get, MCS categories (SecurityProfileConfig selinuxCategories) and the CRI settings that use them. Rebuilds the policy with secilc, diffs the compiled rules with sediff and sesearch to see what a rule grants in effect, follows domain transitions and the labels of new objects, and demands AVC evidence from a node in enforcing mode, because the default CI runs in permissive mode and cannot fail on a missing rule. Use from code-review step 4 when a diff touches a .cil file, policy.33, selabel, a WithSelinuxLabel or SetLabel call, a mount or volume label, the CRI SELinux settings, or documentation that tells users how SELinux behaves. Not for roles, secrets or the node API; use auditing-privilege for those.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Reviewing SELinux changes

HeimdallOS loads its own SELinux policy at boot, in permissive mode unless the kernel command line carries `enforcing=1`.
In permissive mode the kernel logs every access the policy refuses and then allows it, so a node with a broken policy boots, runs its services and passes CI.
A missing rule therefore shows up only on a user's node in enforcing mode, and an excessive rule shows up nowhere.
The SELinux bugs cited below passed review for that reason: nobody ran the change in enforcing mode, and nobody read the compiled policy to see what the new rule granted.

This skill is the deep part of the SELinux check in [auditing-privilege](../auditing-privilege/SKILL.md), which only asks whether a change breaks or bypasses the policy.
The mount side of labelling, such as early returns that skip the label, is shared with category 6 of [auditing-os-lifecycle](../auditing-os-lifecycle/SKILL.md).
Findings use the severities and the review format of [code-review](../code-review/SKILL.md).

Read everything on `origin/main` of `heimdall`, not from memory:

```sh
git -C heimdall fetch -q origin
git -C heimdall show origin/main:<path>
```

## Rules for findings

- A finding about a grant needs the compiled rule: a line of `sediff` or `sesearch` output from the policy built from the pull request.
- A finding about a denial needs the AVC record, with its `scontext`, `tcontext`, `tclass` and permission, from a node that ran the pull request's build.
- A finding about a label needs the label read from a node (the LABEL column of `talosctl -n <ip> ls -l <path>`, or the integration test that reads it) or the code path that sets it.
- "The policy might refuse this in enforcing mode" without a denial record is a question, not a finding. Say which run would settle it.
- A reviewer may not withdraw a finding without stronger evidence than the one that raised it, such as a run in enforcing mode that shows no denial.

## 1. Where the policy lives

- **Sources.** CIL files under `internal/pkg/selinux/policy/selinux/`: `immutable/` (classes, initial SIDs, the preamble with `handleunknown deny`, `mls true` and the policy capabilities), `common/` (file types, process attributes, macros in `typeattributes.cil`, MCS constraints in `mcs.cil`), and `services/` with one file per domain (`machined.cil`, `cri.cil`, `kubelet.cil`, `pods.cil`, `nodeapi.cil`, `metricsd.cil`, `discoveryd.cil`, `diagnostics.cil`, `virt.cil` and the others).
- **Compiled policy.** The `selinux` stage of the `Dockerfile` runs `secilc -o /policy/policy.33 -f /policy/file_contexts -c 33 /selinux/**/*.cil -O`; `make generate` copies the result into `internal/pkg/selinux/policy/`. `internal/pkg/selinux/selinux.go` embeds the committed `policy.33` with `//go:embed`, and `Init` writes it to `/sys/fs/selinux/load`.
- **Two outputs, two paths.** The image build recompiles `file_contexts` from the sources and `labeled-squashfs` labels the root filesystem with it, but machined loads the committed `policy.33`. A pull request that changes a `.cil` file and forgets to regenerate `policy.33` ships new file labels with an old policy. No HeimdallOS workflow compares the two.
- **Mode.** `IsEnabled` needs `selinux=1` on the command line (the imager adds it by default; see the expected command lines in `pkg/imager/imager_test.go`) and `/sys/fs/selinux`. `IsEnforcing` also needs `enforcing=1`. The `SecurityState` resource reports the mode (`talosctl get securitystates -o yaml`).
- **Labels in Go.** Every label that code applies comes from `internal/pkg/selinux/selabel` (`selabel.go`, `getters.go`). Services get theirs with `runner.WithSelinuxLabel(selabel.X())`; the process runner writes it to `/proc/thread-self/attr/exec` before exec (`internal/app/machined/pkg/system/runner/process/process.go`). Files and mounts get theirs through `SetLabel`, `FSetLabel`, `SetLabelRecursive` and `FSetLabelRecursive` in `selinux.go`, and through `SelinuxLabel` in mount and volume specs (`controllers/block/mount.go`).
- **Categories.** `SecurityProfileConfig` has `selinuxCategories` (`pkg/machinery/config/types/runtime/security_profile_config.go`), off by default. When it is on, `controllers/files/cri_config.go` writes `enable_selinux = true` and `selinux_category_range` (`constants.SELinuxCRICategoryRange`, 768) into the CRI configuration, `controllers/containers/selinux/selinux.go` (`AllocateLevels`) gives `ContainerConfig` containers a stable pair from c768-c1007, and the kube-apiserver static pod runs at `s0:c1022,c1023`.
- **Container runtime contexts.** `hack/selinux/containers_contexts` tells the CRI to run containers as `pod_t` with files `pod_file_t`.
- **Tests.** `internal/integration/api/selinux.go` and `selinux_volume.go` (`SELinuxSuite`, run with `-talos.enforcing` for the enforcing checks); `hack/heimdall/e2e-nodeapi.sh` (`check_selinux`) greps the audit log for nodeapi denials; `internal/pkg/selinux/selabel/selabel_test.go` checks the shape of the label directory only.

## 2. Build and query the policy

Install the SELinux userspace tools in a throwaway container; they are not needed on the host.
The tools must know every policy capability in `preamble.cil`: the secilc of Fedora 41 stops with `Invalid policycap (bpf_token_perms)`.
secilc 3.12.1 and setools 4.7.1 from `fedora:rawhide` rebuild `policy.33` of `origin/main` byte for byte.

```sh
mkdir -p sepol/base sepol/head
git -C heimdall archive origin/main internal/pkg/selinux/policy | tar -x -C sepol/base
git -C heimdall archive <pr-head-sha> internal/pkg/selinux/policy | tar -x -C sepol/head
docker run --rm -v "$PWD/sepol:/w" fedora:rawhide bash -c '
  dnf -q -y install setools-console secilc diffutils >/dev/null
  cd /w/head/internal/pkg/selinux/policy; shopt -s globstar
  secilc -o /tmp/policy.33 -f /tmp/file_contexts -c 33 selinux/**/*.cil -O || exit 1
  sha256sum /tmp/policy.33 policy.33; cmp /tmp/file_contexts file_contexts && echo file_contexts matches
  sediff /w/base/internal/pkg/selinux/policy/policy.33 /tmp/policy.33'
```

Build the head policy from its sources, not from the committed file, and diff it with the base.
Keep in mind what the binary policy does not contain: `seinfo` reports `Neverallow: 0`, because secilc checks `neverallow` rules at compile time and drops them.
A neverallow question is answered by compiling, and a quick way to see that a neverallow covers a case is to add the forbidden rule and watch secilc fail with `neverallow check failed at selinux/services/pods.cil:76`, followed by the offending `allow`.

Queries that answer most review questions:

- `sesearch --allow -s <domain> -t <type> policy.33`: what a domain may do to a type, after macros and attributes are expanded.
- `sesearch --allow -t <type> -p relabelfrom` and `-p relabelto`: who may move objects out of a type and into another.
- `sesearch -T -s <domain>`: type transitions, for processes and for files created in a directory.
- `seinfo -t <type> -x`: the attributes a type belongs to; `seinfo -a <attribute> -x`: its members.
- `seinfo --permissive`, `seinfo --polcap`: permissive domains and policy capabilities.

## 3. The checks

### 3.1 The committed policy matches the sources

The hash of the policy built from the head sources must equal the hash of the committed `policy.33`, and `file_contexts` must match too.
A mismatch is a `BLOCKER`: the node would load a policy that nobody reviewed.
Two pull requests that both change the policy conflict in `policy.33`, a binary file; PR #301 noted that the one merged second must regenerate it, and the check above is the only proof that it did.

### 3.2 What a rule grants in effect

The text of a CIL rule rarely equals the grant.
Read the `sediff` output, not the diff of the `.cil` file, and answer each question with it.

- **Is the delta what the pull request says?** In PR #301 the CIL lines for `pod_containerd_t` on `unlabeled_t` list `getattr open read search relabelfrom`, but `sediff` shows that only `relabelfrom` is new: the rest was granted already by broader rules.
- **Does the rule go through an attribute?** A rule on `pod_p` applies to every pod domain, including any added later. Upstream `ba625bc5e` granted `pod_p relabelfrom` on `fs_t` so that CSI volumes could be mounted with a context option; that is a grant to all pods, and the reviewer has to accept it for all of them. A `call service_p`, `pod_domain` or `pod_privileged_domain` adds the new type to attributes that carry dozens of rules: `nodeapi.cil` has two `allow` lines, and `sesearch --allow -s nodeapi_t` lists 196 rules.
- **Does a permission set use `not` or `all`?** Since upstream `32faec5a7`, the `any_p` socket rules grant `(not (relabelfrom relabelto))`. Such a rule grants every permission the kernel adds to the class later, once `classes.cil` defines it, as upstream `274dc8581` did for Linux 6.18.
- **Does the grant pair `relabelfrom` on one type with `relabelto` on a type that someone weaker can read?** That pair moves objects across the boundary. After #301, `pod_containerd_t` may relabel any `unlabeled_t` file, directory or symlink to `pod_file_t`, which every pod may read and write. The question is which `unlabeled_t` objects the CRI can be made to relabel (see 3.4).
- **Is a host type now reachable from a pod domain?** That is a `BLOCKER` unless a design accepts it (auditing-privilege). Check with `sesearch --allow -s pod_t -t <host type>` and the same for `pod_privileged_t`.
- **Does a neverallow cover the new type?** `pods.cil` pins what pods and the CRI may do to `system_state_t`, and `kubelet.cil` does the same for `k8s_conf_t`. A new type that holds secrets or node state needs the same neverallow, so that a later rule which grants more fails the build.
- **Is a domain permissive?** `typepermissive` makes a domain permissive even in enforcing mode. On `origin/main` only `svirt_t` and `svirt_tcg_t` are (`virt.cil`). A new `typepermissive` is a `MAJOR` finding unless the pull request says why and when it ends.
- **Does the change add a policy capability or a class permission?** Capabilities change the labelling of whole object classes. Upstream `13a70e7fb` enabled `memfd_class`, after which memfds carried the creator's domain, and `0297b7e94` had to let machined kexec from its own memfds, because every reboot in enforcing mode fell back to firmware.

### 3.3 Domain transitions

- **Which domain does a new process run in?** A service started without `WithSelinuxLabel` gets `unconfined_service_t` (`process.go`). HeimdallOS `01eb1f24b` is the example: nodeapi ran there, could neither execute its binary nor connect to machined, and a node in enforcing mode would not have started it.
- **Can the old domain enter the new one?** The policy needs `allow <old> <new> (process (transition))`, `entrypoint` on the executable's type, and, for `no_new_privs` or `nosuid` cases, `nnp_transition` or `nosuid_transition`. `service_p` supplies this for host services started by machined; check the macro used, then check the transition with `sesearch --allow -s init_t -t <new> -c process`.
- **Containers.** The system containerd labels `ContainerConfig` and system containers; the CRI containerd enters `pod_t` through `type_transition pod_containerd_t containerd_state_t:process pod_t` and privileged containers enter `pod_privileged_t` from their `pod_file_t` rootfs. Upstream `3dfa4d6e40dc` is the example of a container without its label: the installer ran unlabeled and every upgrade failed in enforcing mode.
- **Can a pod leave its domain?** The neverallow rules at the end of `pods.cil` (upstream `8d423986c`) forbid `transition`, `dyntransition`, `nnp_transition` and `nosuid_transition` out of `pod_p`. A change that needs an exception needs a design.
- **Kernel-spawned processes.** The usermode helper starts from `kernel_t`. Upstream `058d555ee` gave it `usermode_helper_t`, because module loading on demand never worked in enforcing mode.

### 3.4 Labels of new files, mounts and volumes

Ask for each object the change creates: which label does it get, who sets it, and does the policy define that type?

- **Root filesystem files** get their label from `filecon` lines through `file_contexts` at build time.
- **Files created at runtime** inherit the label of the directory unless a `typetransition` names another type. HeimdallOS `19f3a56d0` shows the trap: the rule named `sys_containerd_socket_t`, but the socket was created in a directory labelled `sys_containerd_run_t` with no transition, so it got that label, and a node in enforcing mode would have refused every installer pull. The audit log of a run showed the real label; the code did not.
- **Files and mounts labelled by code** must take the label from `selabel`, and the type must exist in the policy. No test checks the second part: `selabel_test.go` only checks that each entry is named after its type. Check it with the policy built in section 2:

  ```sh
  git -C heimdall show <sha>:internal/pkg/selinux/selabel/selabel.go \
    | grep -oE '(process|file)\("[a-z0-9_]+"\)' | sed -E 's/.*"(.*)".*/\1/' | LC_ALL=C sort -u > selabel-types.txt
  seinfo -t policy.33 | sed -n 's/^ *//p' | LC_ALL=C sort -u > policy-types.txt
  LC_ALL=C comm -23 selabel-types.txt policy-types.txt   # must print nothing
  ```

- **Early returns.** A path that returns before the label is applied leaves the object `unlabeled_t`. Upstream `cdad69f15` is the example: detached mounts skipped labelling and left STATE unlabeled on disk, one policy rule away from a pod reading the machine configuration; `1b3f25828` is the same pattern for `nosuid`, `nodev` and `noexec`.
- **What `unlabeled_t` means.** `sids.cil` maps both the `file` and the `unlabeled` initial SIDs to `unlabeled_t`: a file without an xattr and a file whose xattr names a type the loaded policy does not know both read as `unlabeled_t`. New filesystems, files written while SELinux was off, the boot partition (HeimdallOS `f18e6a834`: kexec with GRUB passed unlabeled files from it and was denied) and files labelled by a newer or older policy all fall here. A rule on `unlabeled_t` reaches every such file, so ask which of them the domain can get to. PR #301 leaves one path open by its own account: files that etcd wrote while SELinux was off stay unlabeled, because machined does not relabel entries under a directory that already has the right label.
- **Volumes handed to pods.** The kubelet and the CRI relabel a pod's volumes to the pod's label when categories are on. Which volume types they relabel, and whether the kubelet mounts with a `context=` option instead, depends on the kubelet version and its SELinux feature gates; cite the version you checked. `TestKubeletVolumeLabels`, `TestNewVolume` and `TestNoStateRelabel` in the SELinux suite are the existing tests.

### 3.5 Permissive and enforcing

In permissive mode every AVC record carries `permissive=1` and the access succeeds; in enforcing mode the access fails with `EACCES` or `EPERM`, and the program decides what happens next.
A test that only checks that a pod started, or that a service answered, passes in permissive mode with or without the rule under review.

What the project CI runs, checked on `origin/main`:

- `heimdall-e2e-qemu.yaml` boots QEMU nodes in permissive mode, with `SHORT_INTEGRATION_TEST=yes` and without `-talos.enforcing`. The negative tests of the SELinux suite (`TestNoHostDenials`, `TestNoPtrace`, the enforcing cases of `TestPodDomains`) skip themselves there.
- The enforcing jobs in `ci.yaml` (`integration-build-enforcing`, `images-essential-enforcing`, `WITH_ENFORCING`) are the upstream Sidero pipeline on runners that HeimdallOS does not have; they do not run on HeimdallOS pull requests.
- The scenario and node API runs are permissive too; `check_selinux` in `e2e-nodeapi.sh` turns nodeapi denials into failures, which is the pattern to copy.

So a green CI proves nothing about enforcing mode, and a pull request that claims enforcing behaviour must link a run in enforcing mode on its head commit, or the finding is `BLOCKER` (missing required evidence).
PR #301 shows how to get one: a throwaway branch with commits that change only `heimdall-e2e-qemu.yaml`:

```yaml
# build step
make installer IMAGER_ARGS="--extra-kernel-arg=console=ttyS0 --extra-kernel-arg=enforcing=1"
# test step env
WITH_ENFORCING: "true"
WITH_CONFIG_PATCH: "@hack/heimdall/e2e-local-registry.yaml:@hack/test/patches/selinux-categories.yaml"
EXTRA_TEST_ARGS: "-talos.verifyukibooted=false -talos.failfast=false -talos.enforcing"
INTEGRATION_TEST_RUN: "TestIntegration/api.SELinuxSuite"
QEMU_EXTRA_DISKS: "2"   # only for tests that format a disk
```

`WITH_ENFORCING` makes `hack/test/e2e-qemu.sh` add `enforcing=1` to the boot arguments, and `-talos.enforcing` turns on the enforcing tests.
Run it on the project's runners ([running-e2e-on-runners](../running-e2e-on-runners/SKILL.md)); do not merge the workflow commits.

A test can also be made meaningful in permissive mode: count the denials for the domain and type under review in the audit log (the suite's `denials` helper reads `auditd`) and assert zero.
`TestNewVolume` from #301 does not do this, so on the default CI it would pass without the rule; and it skips when the node has no spare disk, which the default CI does not give.

### 3.6 AVC denials as evidence

Collect them from every node of the run, in both the kernel log and the audit log:

```sh
talosctl -n <ip> logs auditd | grep -E 'avc: +denied'
talosctl -n <ip> dmesg | grep -E 'avc: +denied|not defined in policy'
```

Read each record by its fields: `scontext` (the domain that acted), `tcontext` (the label of the object), `tclass` and the permission in braces, and `permissive=`.
A denial with a pod domain as `scontext` is often the policy working; a denial with a host domain (`init_t`, `kubelet_t`, `pod_containerd_t`, a service domain) is a bug in enforcing mode.
"Permission X in class Y not defined in policy" means the kernel knows a permission that `classes.cil` lacks, and with `handleunknown deny` it refuses it (upstream `274dc8581`).

Compare with a baseline: collect the same logs from a run of `origin/main` with the same test, and report only new records.
Note what `TestNoHostDenials` does not see: it ignores every denial whose source level carries categories (`:c` in the context), so a host process running with categories, or an MCS denial of the kube-apiserver at `s0:c1022,c1023`, passes it.

### 3.7 MCS categories and shared volumes

`mcs.cil` adds one constraint: a subject may act on an object or a domain only if its category set dominates the target's, unless its type is in `mcs_exempt_p`.
On `origin/main` the exempt domains are `init_t`, `kubelet_t`, `pod_containerd_t` and `pod_privileged_t`; adding a type is a `MAJOR` finding unless the pull request shows why it must label or supervise workloads of every category.

Questions for a change near categories:

- **Which range does the label come from?** c0-c767 for the CRI, c768-c1007 for `ContainerConfig` containers, c1008-c1023 reserved. A change to `SELinuxCRICategoryRange` or to the reserved start moves the labels of files that workloads already wrote.
- **Is the pair stable?** `AllocateLevels` derives a pair from the container name and probes past collisions, so adding or removing a `ContainerConfig` can move the pair of another container and cut it off from its files. A change there needs a test with colliding names.
- **Do two workloads share a volume?** With categories on, the CRI picks a random pair per pod and relabels the volume to it, so the pod that starts last takes a shared volume away from the others in enforcing mode (issue #289, the second half, which PR #331 documents instead of fixing). The only workaround is the same `seLinuxOptions.level` on every pod that shares the volume.
- **Where does the reservation live?** The CRI labels containers through go-selinux, whose `label.InitLabels` reserves a level that a pod sets (`ReserveLabelV2`), so random pairs avoid it. The reservation lives in the memory of the CRI process and ends when the last container with that level stops. Ask what happens after a CRI restart, and ask for a run when the change depends on it.
- **Does the test prove isolation in both directions?** `TestPodMCSIsolation` writes with one level, reads with the same level and fails to read with another; a new test should do the same, in enforcing mode.

### 3.8 Compatibility with container-selinux

Workloads and Helm charts are written for the `container-selinux` policy of Fedora and RHEL, and they name its types in `seLinuxOptions`.
On `origin/main` the policy aliases `container_file_t` to `pod_file_t` and `spc_t` to `pod_privileged_t` (`pods.cil`), and it does not define `container_t`, `container_runtime_t` or `container_var_lib_t`; check with `seinfo -t <name>`.

- Does the change rename, remove or add a type that workloads may name? A removed alias breaks every pod that uses it, with an error from the CRI, not a denial.
- Does the change assume a `container-selinux` rule that this policy does not have, such as the runtime relabelling anything? Upstream siderolabs/talos#14875 proposed letting the runtime relabel unlabeled files and was held back, because a privileged pod could put the STATE partition in place of its volume; PR #301 took the rule only after `TestNoStateRelabel` and the `system_state_t` neverallow closed that path.
- Runtimes without SELinux label support (gVisor, youki, Spin) fail to start pods when categories are on; a change that turns categories on by default breaks them.

### 3.9 A policy change is a Talos compatibility question

The policy ships in the image, but the labels it writes stay on disk across upgrades and rollbacks, and users move between Talos v1.15.0 and HeimdallOS in both directions.
Run [checking-talos-compatibility](../checking-talos-compatibility/SKILL.md) for the change, and answer these in addition:

- **Upgrade from Talos.** Files in STATE, EPHEMERAL and user volumes carry the labels of the Talos policy. Does every type they carry still exist under the same name? A type that HeimdallOS renamed reads as `unlabeled_t` after the upgrade.
- **The way back.** A type that only HeimdallOS defines and writes to persistent storage reads as `unlabeled_t` on a Talos node. List such types and say what Talos domains lose; a new type on a persistent path needs a note in the documentation for going back.
- **Changed behaviour under the same name.** A rule that makes HeimdallOS allow what Talos refuses, or the reverse, changes what the same workload can do after a move. The `selinuxCategories` field belongs to the Talos document `SecurityProfileConfig`; HeimdallOS may document it more fully (PR #331) but may not change its meaning or default without a design.
- **Upstream fixes.** Before writing a rule, search `git log v1.15.0 -- internal/pkg/selinux` and open upstream pull requests for the same denial, so that HeimdallOS does not diverge from a fix Talos is about to ship.

## 4. Write the findings

Put each finding in the code-review format, with the evidence from the rules above.
Severity guidance for this area:

- `BLOCKER`: `policy.33` does not match the sources; a pod domain gains access to a host type without a design; a new process or container has no label; the pull request claims behaviour in enforcing mode with only permissive evidence; a new type holding secrets has no neverallow.
- `MAJOR`: a new `typepermissive` or `mcs_exempt_p` member without a stated reason; a grant through an attribute that is wider than the pull request says; a test that cannot fail in permissive mode and is the only evidence; a `relabelfrom` path to a readable type without a test that tries to abuse it.
- `MINOR`: CIL lines that repeat permissions already granted, comments that describe a grant the compiled policy does not match.

End the SELinux part of the review with what you checked and found clean, for example:

```markdown
**SELinux checks.**
- `policy.33` rebuilt from the head sources with secilc 3.12.1: same sha256 as the committed file; `file_contexts` matches.
- `sediff` base to head: 6 modified allow rules, no added types, no new permissive domains, no new `mcs_exempt_p` member.
- `selabel` types all defined in the head policy (`comm` printed nothing).
- Enforcing evidence: run <link> on the head commit with `WITH_ENFORCING` and `-talos.enforcing`; no new host denials compared with a run of `origin/main`.
- Not checked: the kubelet's volume relabelling with the `SELinuxMount` feature gate; the change does not touch it.
```
