---
name: running-e2e-on-runners
description: Build HeimdallOS images and run the QEMU end-to-end tests on the project's self-hosted runners through GitHub Actions, then read the results and logs. Use before merging a change to boot, install, upgrade, a controller or a config document, or to reproduce a failure on a real cluster without a local build.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Running the end-to-end tests on our runners

Building HeimdallOS takes hours on a laptop and booting it needs KVM, so we build and test on self-hosted runners with the labels `self-hosted`, `heimdall` and `kvm`.
The `e2e-qemu` workflow in HeimdallOS/heimdall builds the kernel, the initramfs and the installer into a registry on the runner, boots a QEMU cluster with one control plane node and one worker, and runs the short integration tests.
A run takes one to two hours.

## Start a run

On a pull request, add the `e2e-qemu` label.
The workflow starts and runs again on every push while the label is there:

```sh
gh pr edit <number> -R HeimdallOS/heimdall --add-label e2e-qemu
```

On a branch without a pull request, start it by hand:

```sh
gh workflow run heimdall-e2e-qemu.yaml -R HeimdallOS/heimdall --ref <branch>
```

The workflow also runs on main every Sunday at 18:00 UTC, and the weekly edge release uses that run.

## Watch it

```sh
gh run list -R HeimdallOS/heimdall --workflow heimdall-e2e-qemu.yaml --limit 5
gh run watch <run-id> -R HeimdallOS/heimdall --exit-status
```

Do not poll in a tight loop; `gh run watch` waits for you.
A run that stays queued means that all runners are busy with other builds; it starts when one is free.

## Read the result

- The job log shows each integration test with `--- PASS` or `--- FAIL`. Fail-fast is off, so one run lists every failing test.
- The artifact `e2e-qemu-logs` holds the logs of every node (`/tmp/logs-*.tar.gz` on the runner). Download it with `gh run download <run-id> -R HeimdallOS/heimdall -n e2e-qemu-logs`.
- Read the console log of a node that did not join first: most "cluster never came up" failures are visible there.

Link the run in the pull request, and quote the failing test with its output, not a summary of it.

## Known traps

- **UEFI on nested virtualization.** The runners are virtual machines. OVMF hangs before it prints anything in about half of the boots under nested KVM, so the workflow boots the nodes with SeaBIOS (`WITH_UEFI=false`) and skips the UKI check (`-talos.verifyukibooted=false`). Keep both when you change the workflow.
- **Files left by an earlier run.** The QEMU provisioner runs as root. The first step of the workflow removes `_out`, `/tmp/e2e` and old logs; keep it, or the checkout fails on root-owned files.
- **Version.** Integration tests derive the machine config contract from the version, so a test build carries a version of the current minor (`v1.15.0-e2e.<run>`). Do not set a version of another minor.
- **Registry.** The images go to a plain HTTP registry on the runner; the cluster reaches it at `172.20.1.1:5005` through the patch in `hack/heimdall/e2e-local-registry.yaml`. A test that pulls from elsewhere needs network access from the runner.

## When you need a cluster to poke at

The workflow destroys the cluster at the end.
To debug interactively, ask a maintainer for a throwaway virtual machine in the project's test cluster, boot it from the ISO of an edge release or a release candidate, and delete the machine and its disk when you are done.
Do not run QEMU clusters or image builds on a laptop.
