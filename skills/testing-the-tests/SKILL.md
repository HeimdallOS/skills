---
name: testing-the-tests
description: Prove that the tests of a HeimdallOS change can fail and test the right thing - revert each hunk of the fix on its own and mutate its lines by hand with a script that restores the files, read surviving mutants one by one, optionally run gremlins, repeat runs with -race -count -cpu to expose timing dependence, look for sleeps and single-connection tests, fuzz parsers of untrusted input with go test -fuzz, use property tests and TLA+ model checks where they fit, and accept a negative result only when the check could have found the defect. Use when reviewing or writing a pull request that fixes a bug or adds tests, when a test is flaky, and before citing a test as evidence in a review. Not for writing a first test; use go-code-style and adding-a-controller for that.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Testing the tests

A test is evidence only if it fails when the behaviour it claims breaks.
In HeimdallOS reviews this has failed more than once: in #261 and #262 the reviewer removed the fix by hand, at the call site and one level up, and the new tests still passed; in #137 a helper that waited for "no event" waited less than one poll interval, so it could never fail; and #273 lists tests that fail now and then for reasons unrelated to the change, because they depend on timing or on one network connection.
This skill turns "the PR has tests" into "these tests catch this bug, and only this bug".
It extends step 3 of the `code-review` skill, which already shows how to revert the whole non-test part of a change and watch the new tests fail; do that first, and use this skill to go further.
Findings use the `code-review` severities and format.

Work in a worktree of the reviewed commit, as `code-review` step 3 sets up, and run the commands below there.
Build and test in a pod of the test cluster or on a CI runner; on a shared machine limit the load with `GOFLAGS=-p=2 nice`.
`pkg/machinery` is a separate Go module: run its tests from `pkg/machinery/`, with package paths such as `./config/configloader/`.

## 1. Name the claim of each test

For every test the change adds or modifies, write one line: the behaviour it claims (from its name and assertions), the trigger (the setup that reaches the code), and the oracle (the assertions that would fail).
Then ask: if the claimed behaviour broke, which assertion would fail?
A test with no such assertion is a candidate for a finding before you run anything.
Look for the mechanical signs: an assertion inside an `if` or a loop that may run zero times, a `require.Eventually` or retry whose "not yet" branch returns nil (Talos `f7790816e`: `retry.ExpectedError(nil)` succeeded at once, so the helper could never fail), assertions inside `Eventually` or `Never` closures that touch suite state (Talos `ee18fb424`), errors discarded with `_`, goroutines whose failures are never joined, and a `time.Sleep` that stands in for a condition.

## 2. Revert each hunk of the fix on its own

Reverting the whole fix proves that the tests see something; reverting each hunk separately proves that they see each part.
A fix of five hunks whose tests fail only when one specific hunk is reverted has four hunks that no test protects, and those are often the error paths.

Save this script outside the worktree, for example as `../ablate.sh`:

```sh
#!/usr/bin/env bash
# Reverts each hunk of the non-test part of a change on its own, runs the given
# tests, and restores the file. Usage: ablate.sh <base> <head> <package> <test regex>
set -u
base=$1 head=$2 pkg=$3 run=$4
dir=$(mktemp -d) file=
trap '[ -n "$file" ] && git checkout -q -- "$file"' EXIT
trap 'exit 130' INT TERM HUP PIPE
git diff "$base" "$head" -- . ':(exclude)*_test.go' ':(exclude)*.md' > "$dir/fix.patch"
python3 - "$dir" <<'PY'
import sys, pathlib
d = pathlib.Path(sys.argv[1]); header, n, cur = [], 0, None
for line in (d / "fix.patch").read_text().splitlines(keepends=True):
    if line.startswith("diff --git"):
        header, cur = [line], None
    elif line.startswith("@@"):
        n += 1; cur = d / f"hunk-{n:03d}.patch"; cur.write_text("".join(header) + line)
    elif cur is None:
        header.append(line)
    else:
        with cur.open("a") as f: f.write(line)
PY
for h in "$dir"/hunk-*.patch; do
  file=$(sed -n 's|^+++ b/||p' "$h")
  where=$(grep -m1 '^@@' "$h")
  if ! git apply -R "$h" 2>/dev/null; then echo "SKIP     $file $where (does not revert alone)"; file=; continue; fi
  if go test -count=1 -run "$run" "$pkg" > "$h.log" 2>&1; then
    echo "LIVED    $file $where"
  elif grep -q 'build failed' "$h.log"; then
    echo "NO BUILD $file $where"
  else
    echo "KILLED   $file $where: $(grep -m1 -- '--- FAIL' "$h.log")"
  fi
  git checkout -q -- "$file"; file=
done
echo "patches and logs: $dir"
```

For a pull request, the base is the merge base: `../ablate.sh "$(git merge-base origin/main HEAD)" HEAD ./internal/pkg/dns/doh/ 'TestClose|TestExchange'`.
Run it on a clean worktree; it restores each file from `HEAD` after each run, and `git status --short` must be empty when it finishes.

Here is a real run on HeimdallOS commit `72252d55e` ("close DoH connections when the proxy is closed", #136), from a worktree of `origin/main`, where `internal/pkg/dns/doh/` has not changed since:

```text
$ GOFLAGS=-p=2 nice ../ablate.sh 72252d55e^ 72252d55e ./internal/pkg/dns/doh/ 'TestClose|TestExchange'
NO BUILD internal/pkg/dns/doh/doh.go @@ -21,6 +21,7 @@ import (
NO BUILD internal/pkg/dns/doh/doh.go @@ -50,6 +51,9 @@ const (
NO BUILD internal/pkg/dns/doh/doh.go @@ -67,8 +71,33 @@ type Proxy struct {
KILLED   internal/pkg/dns/doh/doh.go @@ -84,19 +113,20 @@ func NewProxy(addr, serverName string) *Proxy {: --- FAIL: TestExchange (0.02s)
KILLED   internal/pkg/dns/doh/doh.go @@ -139,7 +169,7 @@ func (p *Proxy) Healthcheck() {: --- FAIL: TestCloseDuringHealthcheck (4.00s)
NO BUILD internal/pkg/dns/doh/doh.go @@ -155,19 +185,76 @@ func (p *Proxy) Healthcheck() {
KILLED   internal/pkg/dns/doh/doh.go @@ -189,6 +276,12 @@ func (p *Proxy) connect(ctx context.Context, req *dns.Msg) (*dns.Msg, error) {: --- FAIL: TestCloseIdle (0.01s)
```

Read the result this way:

- `KILLED` counts only when the log shows a test failing on an assertion or a timeout, not a build error. Open the log and check that the failure is about the claimed behaviour.
- `NO BUILD` is not a kill. The hunk adds a declaration that other code uses, so reverting it alone says nothing. Mutate the lines of that hunk by hand instead (section 3).
- `LIVED` is a finding candidate: no test notices that this part of the fix is gone.
- `SKIP` means the hunk overlaps another one; mutate it by hand.

## 3. Mutate the fix by hand, one change at a time

A mutation is the smallest change that breaks one decision the fix makes: delete a call, negate a condition, change `<` to `<=`, return `nil` instead of the error, drop a `defer`, skip a lock.
Pick mutations from the hunks the ablation could not judge, then from every guard, error return and cleanup call in the fix.
This script applies one `sed` expression, runs the tests and restores the file:

```sh
#!/usr/bin/env bash
# Applies one hand mutation to one file, runs the tests, and restores the file.
# Usage: mutate.sh <file> <sed expression> <package> <test regex>
set -u
file=$1 expr=$2 pkg=$3 run=$4
log=$(mktemp)
trap 'git checkout -q -- "$file"; rm -f "$log"' EXIT
trap 'exit 130' INT TERM HUP PIPE
sed -i "$expr" "$file"
if git diff --quiet -- "$file"; then echo "NO CHANGE  $expr"; exit 2; fi
if go test -count=1 -run "$run" "$pkg" > "$log" 2>&1; then
  echo "LIVED      $expr"
elif grep -q 'build failed' "$log"; then
  echo "NO BUILD   $expr"
else
  echo "KILLED     $expr: $(grep -m1 -- '--- FAIL' "$log")"
fi
```

The same commit, with four mutations of `Close`, `release` and `acquire` in `internal/pkg/dns/doh/doh.go` on `origin/main`:

```text
$ P=./internal/pkg/dns/doh/ R='TestClose|TestExchange' F=internal/pkg/dns/doh/doh.go
$ ../mutate.sh $F '193s/p.cancelStop()/\/\/ p.cancelStop()/' $P "$R"
KILLED     193s/p.cancelStop()/\/\/ p.cancelStop()/: --- FAIL: TestCloseDuringHealthcheck (4.00s)
$ ../mutate.sh $F '223s/p.drainLocked()/\/\/ p.drainLocked()/' $P "$R"
KILLED     223s/p.drainLocked()/\/\/ p.drainLocked()/: --- FAIL: TestCloseDuringExchange (2.01s)
$ ../mutate.sh $F '208s/if p.closed {/if false \&\& p.closed {/' $P "$R"
KILLED     208s/if p.closed {/if false \&\& p.closed {/: --- FAIL: TestCloseIdle (0.01s)
$ ../mutate.sh $F '192s/p.probe.Stop()/\/\/ p.probe.Stop()/' $P '.'
LIVED      192s/p.probe.Stop()/\/\/ p.probe.Stop()/
```

Check the line numbers with `grep -n` before each run; a `sed` address that points at the wrong line mutates something else, and `NO CHANGE` means the pattern matched nothing.

## 4. Read every surviving mutant

A surviving mutant is a question, not yet a finding.
Decide for each one whether it is equivalent (the program behaves the same, so no test can kill it) or a gap (the behaviour changes and no test looks).
Prove equivalence from the code: show that every caller and every input gives the same result with and without the mutation.
If you cannot show that, it is a gap.

The surviving mutant above is a gap. `Close` stops the periodic health check that `Start` begins, but no test in `internal/pkg/dns/doh/` calls `Start` or checks for leaked goroutines (`grep -n 'Start(\|goleak' internal/pkg/dns/doh/*_test.go` finds nothing), so removing the stop goes unnoticed; a test that calls `Start`, then `Close`, then `goleak.VerifyNone(t)` would kill it.
On a pull request, a gap in the code the change adds or fixes is a finding; a gap in code the change does not touch is a note for an issue, not part of this review.

Price a gap by what the mutated line does, not by how many mutants survive: one surviving mutant in an authorisation check, a quorum check or a cleanup path outweighs a hundred in logging.
A surviving mutant that replaces an error with `nil` means the failure path is untested, which is where most catastrophic failures start.

## 5. Optional tools: gremlins and mewt

Tools find operator mutations faster than a person, but they do not replace section 3: they mostly change operators and constants, not statements, so "delete this call" is still a hand mutation.

[gremlins](https://github.com/go-gremlins/gremlins) is a Go mutation tester; install it where you run tests with `go install github.com/go-gremlins/gremlins/cmd/gremlins@v0.10.2`.
It gathers coverage, maps each test to the lines it runs, and tests only covered mutants; `--diff <base>` restricts it to the lines changed since the base.

```sh
gremlins unleash --workers 2 --output-statuses l --diff "$(git merge-base origin/main HEAD)" ./internal/pkg/dns/doh
```

On `internal/pkg/dns/doh` at `origin/main` it ran 24 mutants in about a minute and reported 18 killed and 6 lived (timeouts such as `dialTimeout`, the health check condition at `doh.go:173`, and two lines of `connect`); it did not report the deleted `p.probe.Stop()`, because deleting a statement is not one of its mutations.
With `--diff 72252d55e^` on the same package it tested only the 6 mutants on the lines that commit changed and killed all of them, which says nothing about the surviving mutants elsewhere in the file. Treat its `LIVED` lines as candidates for section 4.

[mewt](https://github.com/trailofbits/mewt) from Trail of Bits also supports Go, reads the test command from `[test] cmd` in `mewt.toml`, and runs with `mewt run <path>`.
We have not run it on HeimdallOS yet; if you do, record the command and the result in the review.
Both tools are only run, never vendored, so their licenses do not reach the repository.

## 6. Expose timing dependence

A test that passes once proves little if it depends on timing.
Run the changed tests many times, under the race detector and with different GOMAXPROCS values:

```sh
GOFLAGS=-p=2 nice go test -race -count=<N> -cpu=1,4 -shuffle=on -run '<TestName>' ./<package>/
```

Choose N from the rate you need to rule out.
Zero failures in N runs bounds the failure rate, at 95% confidence, only below about 3/N: zero in 20 still allows 15%, zero in 300 allows 1%.
To reproduce a known flake with rate p, about 3/p runs find it with 95% probability: `TestDummyAlias` failed in 28 of 200 runs (#273), so about 20 runs show it.
A pull request that claims to fix a flake must show the test failing at the old rate before the fix and passing at least 3/p times that many runs after it.
Add load when the test passed on an idle machine: run it while other packages build, or with `-p` above the number of CPUs; `ctest.DefaultSuite` with a short `Timeout` fails on a slow runner (#189).

Then read the test for the causes that HeimdallOS and Talos have already paid for:

- **Sleeps** instead of a condition. Replace `time.Sleep` with `ctest.AssertResource` or `require.EventuallyWithT` on the state, or with `testing/synctest` and a fake clock, as `internal/app/machined/pkg/controllers/cri/image_gc_test.go` does.
- **A wait shorter than the thing it waits for**: `assertNoEvent` that waited less than one poll interval (#137), a timeout budget smaller than two retries (Talos `b04d378c6`).
- **One connection or one external service**: `TestVerifyImage` failed when one connection to ghcr.io timed out (#273). Use a local server (`httptest.NewServer`) or retry the connection, and never rely on an address being unroutable (#182 relied on 242.242.242.242 being dropped).
- **Process-wide state**: a shared singleton that one test shuts down under another (#142, fixed in `80fbd8591`), fixed names in parallel tests, files written while other tests fork.
- **Ordering the test does not control**: a controller that may act before the test creates the next object (`TestLeftoverTearingDownStatus` and `TestDoesNotRerunFinishedInstance` in #273). Create the objects in an order the controller cannot overtake, or assert on the final state only.

## 7. Fuzz parsers of untrusted input

Code that decodes input from the network or from a user (machine configuration, node API requests, META values, boot entries) must return an error or a result for any bytes, never panic or hang; in `machined` a panic is a reboot.
Native fuzzing in `go test` checks exactly that.
HeimdallOS already has `FuzzConfigLoader` in `pkg/machinery/config/configloader/configloader_fuzz_test.go`, `FuzzDecode` in `internal/pkg/efivarfs/boot_test.go` and `FuzzDiff` in `pkg/machinery/textdiff/textdiff_test.go`:

```sh
cd pkg/machinery
GOFLAGS=-p=2 nice go test -run='^$' -fuzz='^FuzzConfigLoader$' -fuzztime=60s -parallel=2 ./config/configloader/
```

A change that adds a decoder without a fuzz target is a `MINOR` finding; one that adds a decoder of network input to PID 1 without one is `MAJOR`.
This harness fuzzes the request parsing and body decoding of the node API; it compiles in `internal/app/nodeapi/` as `fuzz_internal_test.go` and passed 10-second runs of both targets on `origin/main`:

```go
// SPDX-License-Identifier: Apache-2.0
// Copyright The HeimdallOS Authors.

package nodeapi

import (
	"testing"

	apierrors "k8s.io/apimachinery/pkg/api/errors"
)

// FuzzParseRequest checks that any path and method either map to a verb the kind allows
// or are refused with a Kubernetes API error, and never panic.
func FuzzParseRequest(f *testing.F) {
	all := handwrittenKinds()

	f.Add("GET", "reboots", "")
	f.Add("POST", "reboots", "")
	f.Add("GET", "nodeservices/apid/log", "")
	f.Add("DELETE", "resets/x/y/z", "0")

	f.Fuzz(func(t *testing.T, method, rest, watch string) {
		req, err := parseRequest(all, method, rest, map[string][]string{"watch": {watch}})
		if err != nil {
			if _, ok := err.(apierrors.APIStatus); !ok {
				t.Fatalf("parseRequest(%q, %q) returned %T, not an API status: %v", method, rest, err, err)
			}

			return
		}

		if req.kind == nil || !req.kind.allows(req.verb) {
			t.Fatalf("parseRequest(%q, %q) accepted verb %q that the kind does not allow", method, rest, req.verb)
		}
	})
}

// FuzzDecodeAction checks that any request body either decodes or is refused as a bad request.
func FuzzDecodeAction(f *testing.F) {
	var reboot *kind

	for _, k := range handwrittenKinds() {
		if k.Kind == "Reboot" {
			reboot = k
		}
	}

	f.Add([]byte("apiVersion: node.heimdallos.dev/v1alpha1\nkind: Reboot\nspec:\n  nodeName: n1\n  mode: force\n"))
	f.Add([]byte("spec: [1, 2"))
	f.Add([]byte(nil))

	f.Fuzz(func(t *testing.T, body []byte) {
		var out Reboot

		if err := decodeAction(reboot, body, &out); err != nil && !apierrors.IsBadRequest(err) {
			t.Fatalf("decodeAction returned %v, not a bad request", err)
		}
	})
}
```

```sh
GOFLAGS=-p=2 nice go test -run='^$' -fuzz='^FuzzParseRequest$' -fuzztime=10s -parallel=2 ./internal/app/nodeapi/
```

Rules for a harness:

- It asserts a contract (an error of the documented kind, or a result that satisfies an invariant), not only "does not panic".
- It is deterministic, resets any global state, does not call `os.Exit` or `log.Fatal`, and waits for the goroutines it starts.
- Show that it can find a defect before you trust a clean run: plant a bug and fuzz again. With `req.name = parts[1]` changed to `parts[len(parts)]` in `parseRequest`, the harness above failed in under a second with `index out of range [2] with length 2`.
- A failing input is written to `testdata/fuzz/<Target>/`; commit it with the fix, so that `go test` replays it on every run. Delete the inputs of a planted bug.
- A short `-fuzztime` in review finds shallow bugs only; say how long you ran it.

## 8. Property tests

A property test checks a statement for generated inputs: a round trip (encode then decode gives the input back), an invariant after every step of a state machine, or agreement with a simpler model.
`pgregory.net/rapid` is not in `go.mod` of `heimdall`; adding it (`go get pgregory.net/rapid@v1.3.0`) is a new dependency, which the maintainers weigh as any other (see `weighing-a-change`), so prefer table tests and fuzz targets, which need nothing new, unless the state space needs a generator.
A property must not recompute the implementation (a tautology) and must not discard most generated inputs (a vacuous property).

## 9. Model checks

Some bugs live in the order of events across nodes or across a crash, where no unit test reaches every order.
`verification/tla/` holds TLA+ models that TLC checks in the `heimdall-verify.yaml` workflow; `models.json` lists each model and configuration with the expected outcome.
The `reset-quorum-guard` model checks the guard that keeps a reset from breaking etcd quorum, and its `MC_hunt_*` configurations are expected to find violations of `NoUnforcedQuorumLoss`: they describe the code before a fix or a known limit, and keep the model able to find the problem again, which makes them the model's positive control.
Run one model with `python3 -I verification/tla/run.py --jar tla2tools.jar --only <text in the config path>`.

A model check is the right evidence when the claim is about every interleaving or every crash point ("no two control planes reset at once", "the deleted tag never comes back after a restart"), the state space is small enough to enumerate, and a test could reach only a few orders.
It is not evidence about the code unless each action of the model maps to a function in the code and a hunting configuration reproduces the bug the fix removes.

## 10. When a negative result counts

"The test did not fail" or "I found no flake" is evidence only if the check could have found the defect.
Before you write a negative result into a review, check all four:

- **Reach.** The test runs the code in question; check with `go test -cover -coverprofile` or a temporary log line.
- **Attempts sized to the rate.** Zero in N runs bounds the rate only below about 3/N; say N.
- **Configurations that change behaviour.** `-cpu=1` and `-cpu=4`, a loaded runner, a control plane and a worker, the platforms the code branches on.
- **A positive control.** The same harness fails when you plant the defect by hand: the ablation of section 2, a mutation of section 3, a planted bug for a fuzz target, a hunting configuration for a model.

A run that misses one of them reports what it ran ("not reproduced in 20 runs at -cpu=4") and leaves the question open.

## 11. Report

Use the `code-review` format.
A new test that passes with the fix reverted, a hunk of a fix that no test protects when the hunk carries behaviour, and a test that cannot fail are `BLOCKER`, as `code-review` already rules.
A surviving mutant in a guard, an error path or a cleanup of the changed code, and a test that depends on a sleep or a single external connection, are `MAJOR`.
A missing fuzz target for a new decoder is `MINOR`, or `MAJOR` for network input parsed in PID 1.
Put the commands and their output in the evidence: the ablation table, each mutation with its result, the `-count` and `-cpu` values, the fuzz time.
End with what you checked and found clean, for example "each of the 7 hunks killed or covered by a hand mutation; `-race -count=100 -cpu=1,4`: passed".

## Credits

The ablation with a claim run and a control behind every finding about a blind test, and the conditions under which a refutation can detect a defect, are adapted from ben-manes/caffeine, `.claude/skills/audit-test-efficacy/SKILL.md` and `.claude/docs/finding-taxonomy.md` (commit `061f82c4baaf07f0469139e81fccb61800d626b2`), Copyright Ben Manes, licensed under the Apache License 2.0. This file changes them: the method is rewritten for Go, the HeimdallOS tools and HeimdallOS bugs.
The questions on tests of fixes and on timing dependence follow maypok86/otter, `.claude/skills/review-change/roles/tests.md` (commit `a02bef6083b536bd38aec4a7fc9e20d669ac0a9a`), Copyright 2023-present Alexey Mayshev and contributors, Apache License 2.0.
