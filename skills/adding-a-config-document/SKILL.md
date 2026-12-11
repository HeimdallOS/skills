---
name: adding-a-config-document
description: Add a new machine configuration document (a multi-document config kind such as DummyLinkConfig) to HeimdallOS/heimdall, with validation, generated code, schema, documentation and tests. Use when a feature needs new user configuration.
---

<!-- SPDX-License-Identifier: Apache-2.0 -->

# Adding a machine configuration document

The machine configuration of HeimdallOS is a stream of YAML documents.
Besides the legacy `v1alpha1` document, each feature has its own document kind with `apiVersion`, `kind` and usually `name`, for example:

```yaml
apiVersion: v1alpha1
kind: DummyLinkConfig
name: dummy1
addresses:
  - address: 192.168.1.100/24
```

A new feature gets a new document kind rather than a new field in `v1alpha1`.
Machine configs must stay compatible with Talos, so a design document comes first (see the `writing-a-design-doc` skill) and says how a Talos node treats the new kind.

## Where things live

| What | Where |
|---|---|
| Document types, grouped by area | `pkg/machinery/config/types/<area>/` |
| Interfaces that controllers read | `pkg/machinery/config/config/` |
| Accessors on the whole config | `pkg/machinery/config/container/` |
| Test data, one YAML file per kind | `pkg/machinery/config/types/<area>/testdata/` |
| Generated docs and JSON schema | `<area>_doc.go`, `pkg/machinery/config/schemas/`, `website/content/v1.15/` |

`pkg/machinery/config/types/network/dummy.go` is a short, complete example; read it before you start.

## Steps

1. Create `pkg/machinery/config/types/<area>/<name>.go` with the Apache-2.0 header and `//docgen:jsonschema` after the package clause.
2. Declare the kind constant and register a constructor for each version in `init()` with `registry.Register`.
3. Define `<Name>V1Alpha1` with `meta.Meta` inlined and the fields of the document. Every field has a doc comment with `description`, `examples` and, where needed, `schema` and `schemaRequired`; docgen turns these into the reference documentation and the JSON schema.
4. Add an example constructor (`example<Name>V1Alpha1`) and reference it in the `examples:` comment of the type.
5. Implement the interfaces: `Clone()` through the generated `DeepCopy()`, `Name()` for a named document, `Validate()` that returns warnings and errors which say which field is wrong and what is allowed, and `ConflictsWithKinds()` if the kind cannot coexist with another.
6. Add an interface for the feature in `pkg/machinery/config/config/` with the accessors a controller needs, and assert it with `var _ config.<Interface> = &<Name>V1Alpha1{}`. Controllers read the interface, never the struct.
7. Add the type to the `deep-copy` and `docgen` `//go:generate` lines of the package (in `network.go` for the network package).
8. Add `testdata/<kind lowercase>.yaml` and a `<name>_test.go` that marshals the example and compares it with the test data, and that checks `Validate()` on good and bad documents.
9. Regenerate in the dev pod or on the CI runner, not on a laptop:

   ```sh
   make generate docs
   ```

   Commit the generated files together with the change.
10. Run the package tests and the config tests:

    ```sh
    make unit-tests TESTPKGS=./pkg/machinery/config/... UNITTEST_PARALLELISM=4
    ```

## Checks before the pull request

- The JSON schema in `pkg/machinery/config/schemas/` contains the new kind.
- `talosctl validate --mode metal --config <file>` accepts the example and rejects a broken document with a message that names the field.
- A controller consumes the document (see the `adding-a-controller` skill), and an integration test or a scenario applies it on a real node.
- The pull request explains what a Talos node does with the new kind, as the design document says.
