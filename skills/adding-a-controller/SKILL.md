---
name: adding-a-controller
description: Add a COSI controller to machined in HeimdallOS/heimdall, with its resources, registration and ctest unit tests. Use when a feature needs to turn configuration or observed state into actions or new resources on the node.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Adding a controller

machined is built from controllers.
A controller watches input resources, computes output resources and applies them to the system; the next controller reads those outputs, and so on.
The pattern is `<feature>ConfigController` (machine config to a spec), `<feature>SpecController` (spec to the system) and a status resource that `talosctl get` shows to the user.

## Where things live

| What | Where |
|---|---|
| Controllers, by area | `internal/app/machined/pkg/controllers/<area>/` |
| Registration of all controllers | `internal/app/machined/pkg/runtime/v1alpha2/v1alpha2_controller.go` |
| Resource types | `pkg/machinery/resources/<area>/` |
| Resource registry | `pkg/machinery/resources/resources.go` |
| Protobuf of resource specs | `api/resource/definitions/<area>/<area>.proto` |
| Test harness | `internal/app/machined/pkg/controllers/ctest/` |

Read `internal/app/machined/pkg/controllers/network/hostname_config.go` and its test before you start.

## Steps

1. Define the output resource in `pkg/machinery/resources/<area>/<name>.go`: the spec struct with `protobuf:"N"` tags, the resource type constant, the resource definition (aliases, printed columns for `talosctl get`), and `protobuf.RegisterDynamic`. Add the spec message to the `.proto` file and the type to the `deep-copy` line of the package.
2. Add the resource to the list in `pkg/machinery/resources/resources.go`, so the state accepts it and `talosctl get` knows it.
3. Write the controller in `internal/app/machined/pkg/controllers/<area>/<name>.go`. A controller that maps one resource to another can use `transform.NewController` (see `controllers/cluster/info.go`); otherwise implement `Name`, `Inputs`, `Outputs` and `Run`:
   - `Inputs` lists what the controller watches; it is woken up when any of them changes.
   - `Run` loops on `r.EventCh()`, reads the inputs, writes outputs with `safe.WriterModify`, and removes outputs it no longer produces (`r.StartTrackingOutputs()` at the start of each pass and `safe.CleanupOutputs` at the end).
   - Keep side effects (netlink, files, services) in the spec controller, and keep the config controller a pure function of its inputs, so that it is easy to test.
4. Register the controller in `v1alpha2_controller.go`, next to the controllers of the same area.
5. Write `<name>_test.go` with a `ctest.DefaultSuite`: create input resources, then `ctest.AssertResource` and `ctest.AssertNoResource` on the outputs. Cover the empty input, a change of input, and removal of the input.
6. Regenerate and test in the dev pod or on the CI runner:

   ```sh
   make generate
   make unit-tests TESTPKGS=./internal/app/machined/pkg/controllers/<area>/... UNITTEST_PARALLELISM=4
   ```

7. Add an integration test that checks the result on a booted node (see `writing-an-integration-test`), and run it on the runners (see `running-e2e-on-runners`).

## Rules

- A controller never reads the machine config struct directly; it reads the `config.MachineConfig` resource and the feature interface from `pkg/machinery/config/config/`.
- An error returned from `Run` restarts the controller with backoff. Return errors for failures that a retry can fix; log and continue for invalid input, and report it in a status resource the user can see.
- Log with the `logger` passed to `Run`, with fields, not formatted strings.
- Do not change a resource type that exists in Talos in a way that `talosctl` of the same Talos version could not read.
