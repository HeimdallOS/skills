---
name: go-code-style
description: Write and review Go code for HeimdallOS so that it reads as if a careful senior engineer wrote it - package boundaries, names, small functions, comments that explain why, wrapped errors, context and timeouts, no panics in services, structured logging, behaviour-named tests - and pass the heimdall-lint check. Use whenever you write, change or review Go code in a HeimdallOS repository.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Writing Go code that is pleasant to read

HeimdallOS code is written for the colleague who will maintain it in five years.
Code from an agent usually works before it reads well, so this skill asks you to write it the way a careful senior engineer would and to check it before anyone else has to.
The full standard, with examples from our own pull requests, is [`docs/process/code-style.md`](https://github.com/HeimdallOS/heimdall/blob/main/docs/process/code-style.md) in `heimdall`; read it once before your first Go change.
It builds on [Effective Go](https://go.dev/doc/effective_go), [Go Code Review Comments](https://go.dev/wiki/CodeReviewComments) and the [Google Go Style Guide](https://google.github.io/styleguide/go/), and the Google style decisions win where the three disagree.

The rules apply to files with the Apache-2.0 header and `Copyright The HeimdallOS Authors.`
In a file inherited from Talos, follow the style around you and do not reformat lines you did not otherwise change.

## Before you write

1. Decide where the code goes. A new service or API gets its own package under `internal/app/<service>`, and machined only starts it. Code that clients need goes to `pkg/machinery`; everything else stays under `internal`.
2. Put new code into new Apache-2.0 files. Never move MPL-2.0 code into an Apache-2.0 file.
3. Give the package one responsibility and a name that says which. No `util`, `common` or `helpers` packages, and no package for a single function.
4. If your code needs something from another package, declare a small interface in your package with only the methods you call, as `destructive.FactsClient` does.

## While you write

- **Names.** A name says what a thing is or does: `assessEtcd`, not `process`. It does not repeat the package (`nodeapi.Server`, not `nodeapi.NodeAPIServer`). Initialisms keep one case: `ID`, `URL`, `HTTP`.
- **Functions.** One job per function, at most 80 lines and 50 statements, cognitive complexity at most 20. When a function grows, split it into named steps so that the top-level function reads as a summary. Return early instead of nesting. Do not add `//nolint` for a complexity linter.
- **Comments.** Every exported identifier has a comment that starts with its name and says what a caller must know. Inside a function, comment only why, never what. No commented-out code. A TODO names its issue: `// TODO(#123): ...`.
- **Errors.** Wrap with what you were doing and with which object: `fmt.Errorf("reading machine type: %w", err)`. Lower case, no final punctuation, no `error` or `failed to` prefix. Compare with `errors.Is` and `errors.As`. Never discard an error with `_` silently; handle the harmless case and say why in a comment. At an API boundary return a gRPC status or a Kubernetes API error with the right code.
- **Context.** A function that does I/O takes `ctx` first and passes it on. Every network, disk or process call has a deadline, set where the budget is known, next to a named constant. A goroutine stops when its context is cancelled, and its starter waits for it.
- **Panics.** A service never panics; return an error. `panic` is only for programmer errors found at start-up.
- **Logging.** Use the `*zap.Logger` the service receives. The message is a constant lower-case phrase; variable parts go into fields with the names used elsewhere (`node`, `hostname`, `member_id`, `error`). Log an error or return it, not both.
- **Tests.** Several cases of one behaviour go into one table, and each case is named after the behaviour: `"refuses to reset two of three control planes"`, not `"two of three control planes"`. Assert through the public API, never sleep to wait, and add a test that fails without your fix.
- **Dead code.** No unused functions, parameters or speculative options.

## Before you open the pull request

1. Run the linter that CI runs, from the repository root, with the golangci-lint version pinned in `.custom-gcl.yml`:

   ```sh
   hack/heimdall/lint-heimdall.sh origin/main HEAD
   ```

   It lints only the HeimdallOS files your branch changes. Run it in a pod of the test cluster or let the `heimdall-lint` workflow run it; it type-checks large parts of the tree and is too heavy for a laptop. Fix every finding in the code, not with `//nolint`. If you believe a finding is wrong, say why in the pull request and let a maintainer decide.
2. Review your own diff as its maintainer would, against this checklist:
   - Can each function be understood without scrolling, and does its name say what it does?
   - Does every comment explain something the code cannot say?
   - Does every returned error say what failed and with which object?
   - Does every call that can block have a deadline?
   - Do the test names read as a specification?
3. Run the `maintainer` role of [agent-proof](https://github.com/tym83/agent-proof) on the diff, fix what it finds, and tick the code style box in the pull request template.

A maintainer reviews every pull request with Go code against the code style before it is merged, and blocks on readability as on bugs.
