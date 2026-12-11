---
name: writing-an-integration-test
description: Write an integration test that runs against a booted HeimdallOS cluster, in internal/integration/api of HeimdallOS/heimdall. Use when a change in behaviour has to be proven on a real node rather than in a unit test, for example a new controller, config document, API method or a change to boot or upgrade.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Writing an integration test

Unit tests check a controller with fake inputs.
An integration test checks the same feature on a cluster that booted from the images you built: the config is applied through the API, the kernel and the services are real, and the result is read back with the same calls that `talosctl` makes.
The `e2e-qemu` workflow runs these tests on our runners.

## Where things live

| What | Where |
|---|---|
| API suites, one file per feature | `internal/integration/api/` |
| Shared suite helpers | `internal/integration/base/` |
| Plain Go tests of helpers | `internal/integration/api/*_test.go` |
| The runner script | `hack/test/e2e-qemu.sh`, called by `hack/heimdall/e2e-qemu.sh` |

Read `internal/integration/api/hardware.go` (short) and `network-config.go` (applies config documents) before you start.

## Steps

1. Create `internal/integration/api/<feature>.go` with the Apache-2.0 header and the build tag `//go:build integration_api`.
2. Define a suite that embeds `base.APISuite`, with `SuiteName()` returning `"api.<Feature>Suite"`. Create a context with a timeout in `SetupTest` and cancel it in `TearDownTest`.
3. Skip what the cluster cannot do, with a reason: `suite.T().Skip("cluster is not qemu/docker")` when the test needs a provisioner feature, `if testing.Short() { suite.T().Skip(...) }` for a test that takes minutes.
4. Pick nodes with `suite.RandomDiscoveredNodeInternalIP(machine.TypeWorker)` or `suite.DiscoverNodeInternalIPsByType`, and put the node in the context with `client.WithNode`.
5. Apply configuration with `suite.PatchMachineConfig(nodeCtx, documents...)` and remove it at the end with `suite.RemoveMachineConfigDocuments`, so that the next suite gets a clean node.
6. Check the result through resources, the way a user would with `talosctl get`: `rtestutils.AssertResources`, `rtestutils.AssertNoResource`, or `safe.StateGetByID` on `suite.Client.COSI`. Wait with the assert helpers instead of `time.Sleep`.
7. Register the suite at the end of the file:

   ```go
   func init() {
       allSuites = append(allSuites, new(FeatureSuite))
   }
   ```

8. Make sure the file compiles with the tag, in the dev pod:

   ```sh
   go vet -tags integration,integration_api,integration_cli,integration_k8s ./internal/integration/...
   ```

9. Run it on a real cluster (see the `running-e2e-on-runners` skill) and link the run in the pull request.

## What a good integration test looks like

- It tests one feature from the outside and says in its name what it proves: `TestDummyLinkGetsAddress`, not `TestNetwork2`.
- It cleans up everything it creates, including on failure (`suite.T().Cleanup` or `defer`).
- A failure message says what was expected on which node: `"link dummy1 on 172.20.1.3 has no address 192.168.1.100/24"`.
- It works on a cluster with one control plane node and one worker, which is what our runners boot, and skips with a reason when it needs more.
- A test that reboots or resets a node is marked with `testing.Short()` so that the short run, which every pull request with the `e2e-qemu` label gets, stays under an hour.
