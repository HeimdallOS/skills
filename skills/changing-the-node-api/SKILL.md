---
name: changing-the-node-api
description: Write, test and submit a change to the HeimdallOS node API, the node.heimdallos.dev group that internal/app/nodeapi serves in HeimdallOS/heimdall - a new kind, verb, subresource or field, or a bug fix. Covers what needs a design first, every file a new kind touches, rights in machined, streams behind kube-apiserver, the tests, the checks before a push and the pull request. Use when a talosctl command gets a kubectl equivalent or when you change nodeapi in any other way. To review someone else's pull request, use the code-review skill.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Changing the node API

nodeapi runs on every node and lets `kubectl` read and manage it.
A request arrives in one of two ways: directly on port 50003 of a node, or through kube-apiserver, which passes it to the nodeapi of a control plane node.
A change has to work on both ways, and most mistakes come from testing only one of them.

Run all commands below in the root of a clone of `HeimdallOS/heimdall`. Use a clone and not a git worktree, because the Docker commands see only this directory.

## 1. Before you write code

1. Find the issue. If there is none, file one. Write `Fixes` in the pull request only for the issue that your change completes, and open that issue once more to check the number.
2. Search for the same work, in open and closed pull requests:

   ```sh
   gh pr list -R HeimdallOS/heimdall --state all --search "<plural or talosctl command>"
   gh pr view <number> -R HeimdallOS/heimdall --comments
   ```

   Open every hit, the closed ones too, and read the review to the end. It often says what has to be merged before yours. If something does, stop and ask in the issue.

3. Read the table under "API group and resources" in `docs/design/0001-kubectl-node-api.md`. Use the name and the shape from there. A plural that has shipped can't get another meaning later. The row may promise more than the first version needs. Say in the pull request what you leave out.
4. Stop and write a design first (see the `writing-a-design-doc` skill) if one of these is true:
   - the table doesn't list your kind, or you need another shape than it describes;
   - the action replaces the machine configuration, wipes disks or restores etcd;
   - the answer can contain secrets of the cluster, as an etcd snapshot does.

   If the action keeps a node off or takes a member out of etcd, ask in the issue which safety checks it needs, and whether the node or nodeapi makes them.

## 2. An action, step by step

`Reboot` is the smallest complete action.
List every place that knows it, and give your kind the same places:

```sh
git grep -n "resourceReboots\|createReboot\|Reboot(ctx" -- internal/app/nodeapi
```

1. `api.go`: the Go types. The spec has `nodeName`, the status embeds `ActionStatus`. The comment of a field says what it does, its unit and its default.
2. `kinds.go`: a `resource...` constant, an entry in `handwrittenKinds` with only the verbs you serve, and the role in `nodeRole` if it isn't the default, which is the operator for `create` and the reader for everything else.
3. `local.go`: the method in the `Machine` interface. `machined.go`: its implementation, which wraps the error with what it was doing.
4. A new file for the handler, as `upgrade.go` is for upgrades. Copy the order of `createReboot`: `decodeAction`, `checkActionMeta` with your own checks added to the same list, `checkTarget`, the checks that ask the node, the dry run, the call. The dry run comes after the last check, so that it refuses whatever the real request refuses. In one point, follow `createReset` and not `createReboot`: put a refusal from machined into `apierrors.NewBadRequest`. A plain error reaches the client as a 500.
5. `server.go`: a case in `createLocal`.
6. `register.go`: the rules of the operator and admin ClusterRoles. The admin rule also lists what the operator may do.

An action that wipes data also needs `spec.confirmNodeName`, checked with `checkConfirmation` as in `createReset`.

## 3. Rights

- **Who may call it.** Take the role that the gRPC method has in the `rules` map of `internal/app/machined/pkg/system/services/machined.go`. If you choose another one, say why in the pull request. What shows every Secret of the cluster is for admins, even if Talos lets an operator do it.
- **What nodeapi may call.** If `internal/app/machined/pkg/system/services/nodeapi_rules_test.go` exists, nodeapi has a role of its own, and machined refuses every method that doesn't list `role.NodeAPI`. Add the role to the rule of the method you call and the method to the list in `TestNodeAPIMethods`. Say in the pull request why nodeapi needs it.

The fake machined in `server_internal_test.go` allows everything, so your other tests pass even when the right is missing.

## 4. Subresources and streams

- kube-apiserver ends every request after 60 seconds, and after the time in a query parameter called `timeout`. Only the subresources `attach`, `exec`, `log`, `portforward` and `proxy` are exempt, and nodeapi can't change that list. Name a subresource that can take longer `log` if it returns text lines, or `proxy` with a path behind it.
- Kubernetes lets a reader `get` every subresource, because the reader role has `resources: ["*"]`. A subresource that needs more than the reader role is therefore checked with the verb `create`.
- A stream that costs the node something has a limit on time, on size and on how many run at once. If a request may choose the first two, they have a default and also a maximum.
- machined reports most errors of a stream with the first message. Wait for it before you send the headers, and pass on what it says: `interface "eth9" not found` helps, "the stream failed to start" doesn't.

## 5. Tests

Write them next to the existing ones, with `newNode`, `nodeRequest`, `aggregatedRequest` and `serve` from `server_internal_test.go`.
A new action needs at least these:

- it is accepted, and the fake machined got the right request;
- a dry run returns `DryRun`, and the fake machined got nothing;
- the next lower role gets a 403, once with `nodeRequest` and once with `aggregatedRequest`;
- a wrong value and a wrong `nodeName` get a 422 that names the field;
- an error from machined reaches the client with its text;
- `TestDiscovery` lists the kind with its verbs.

Then break your change on purpose, one place at a time: the role, the dry run, the ClusterRole, the rule in machined. Each time a test has to fail. The test of the machined rule needs Linux, so run it with the Docker command below.

## 6. Check before you push

Commit first, and run all of these on the commit you're going to push.
If a command prints `command not found`, the check didn't run, and that isn't a pass.

```sh
go version
docker version --format '{{.Server.Version}}'
```

Format, vet and test the package:

```sh
gofmt -l internal/app/nodeapi
go vet ./internal/app/nodeapi/
go test -race -count=1 ./internal/app/nodeapi/
```

`gofmt` must not name a file that you changed. If it names one that was wrong before you, format it as well and say so in the pull request.

Regenerate the inventory and test what needs Linux:

```sh
docker run --rm -v "$PWD":/src -w /src -v heimdall-go:/go -v heimdall-build:/root/.cache/go-build \
  -e CGO_ENABLED=0 golang:1.27.5 bash -ec '
  git config --global --add safe.directory /src
  go run ./tests/inventory/generate -root . -output tests/inventory/inventory.yaml
  go test -count=1 ./tests/... ./internal/app/nodeapi/
  go test -count=1 -run NodeAPI ./internal/app/machined/pkg/system/services/'
git status --short
```

If `tests/inventory/inventory.yaml` changed, commit it.

Run the two scripts that are required checks in CI.
`BASE` is `origin/main`, or the branch below yours if your pull request builds on another one.
The linter has to run on Linux, because parts of machined don't compile anywhere else:

```sh
BASE=origin/main
hack/heimdall/check-licenses.sh "$BASE" HEAD
docker run --rm -v "$PWD":/src -w /src -v heimdall-go:/go -v heimdall-build:/root/.cache/go-build \
  -e BASE="$BASE" golang:1.27.5 bash -ec '
  git config --global --add safe.directory /src
  apt-get -qq update && apt-get -qq install -y jq > /dev/null
  go build -o /tmp/builder github.com/golangci/golangci-lint/v2/cmd/golangci-lint
  /tmp/builder custom
  GOLANGCI_LINT=./custom-gcl hack/heimdall/lint-heimdall.sh "$BASE" HEAD'
```

The last line must be `HeimdallOS Go code follows the code style.`
The first run takes several minutes, later ones use the cache.

## 7. The rest of the surface

- Update the row of your kind in `docs/design/0001-kubectl-node-api.md`.
- If the kind replaces a `talosctl` command, `cmd/heimdall-talosctl/translations.json` still says that there is no equivalent. Add the command to `SUPPORTED` in `hack/heimdall/generate-alias.py`, translate it in `translate.go` and run `python3 hack/heimdall/generate-alias.py`, or name the pull request that will do it.
- Add the new call to `hack/heimdall/e2e-nodeapi.sh`, once as it should work and once as it should be refused. If the cluster doesn't survive the call, for example because a node stays off, put it at the very end, or use a dry run and say so. Unit tests don't show whether machined, SELinux and kube-apiserver let the request through. The `running-e2e-on-runners` skill says how to start the run; if you can't add the label, ask a maintainer in the pull request.

## 8. The pull request

- One kind, or one group of kinds that belong together, per pull request. A fix for code from another open pull request goes into that one.
- The title is a Conventional Commit subject with the scope `nodeapi`, for example `feat(nodeapi): shut down a node with kubectl`.
- Fill in the template. Show one `kubectl` command a user would run and its real output. Without a cluster, show only the command and say that it hasn't run yet. Name the role it needs and the machined methods it calls.
- Under "AI use", name the tool and say whether a person read the code.
- Under "QA", say what you ran and on which commit, and what you did not run. Nobody minds an open point that is written down.
- If pull requests build on each other, say so in the first line of each, with the order. When you change an earlier one, the later ones have to be rebuilt on it, so ask the maintainers before you do that while a review is going on.
- CI on a pull request from a fork waits until a maintainer approves the run, and every push needs a new approval. Push once, when everything above is done.
- Before you mark it ready, go through the `reviewing-a-pull-request` skill and the review roles that `AGENTS.md` names.

When a review asks for a change, make that change and nothing else in the same commit.
If a scanner reports something, first find out whether it is right. If it isn't, say why in the pull request and leave the code as it is.
When you change what the code does, change the description too.
