# Native Shell import audit

Reference checkout `d9266d3fc286fed2facaf1702803fdcae1a6b7c9`. Run from the Zig repository root with a freshly built binary.

```sh
mise exec -- zig build
python3 scripts/upstream_imports.py --root ../native-shell --markdown docs/UPSTREAM_IMPORTS.md
```

## Public names

The base and plot rows use the component lists pinned in nsh-base. The desktop row combines the hand-written exports, Application and flat DesktopFiles functions. The Application row checks callable enumerable members on the headless JS object. The standard library row checks bare module resolution. These sets overlap the cases below.

| Surface | Present | Expected | Missing |
| --- | ---: | ---: | --- |
| nsh/base | 80 | 80 | None |
| nsh/base/plot | 17 | 17 | None |
| nsh/desktop | 16 | 16 | None |
| Application | 8 | 8 | None |
| standard modules | 11 | 11 | None |

## Upstream cases

Each distinct case selected by `tap id:case-…` in the listed scripts is linked independently with its original manifest using `--check-imports`. Only macos and desktop target macOS explicitly. Shared suites include platform-specific imports. A successful link leaves props, signatures, behavior, permissions, native presentation and performance unverified.

| Domain | Linked | Failed | Cases |
| --- | ---: | ---: | ---: |
| macos | 17 | 0 | 17 |
| desktop | 10 | 0 | 10 |
| base | 105 | 0 | 105 |
| core | 31 | 0 | 31 |
| events | 13 | 0 | 13 |
| layout | 9 | 0 | 9 |
| modules | 27 | 0 | 27 |
| paint | 20 | 0 | 20 |
| props | 24 | 0 | 24 |
| Total | 256 | 0 | 256 |

The checker reported 0 unique missing module/export pairs. Unresolved modules, assets or syntax errors can prevent further diagnostics. One missing export can affect many cases. A case can also need many exports.

## Failed cases

| Case | First failure category | Missing names or first diagnostic |
| --- | --- | --- |
