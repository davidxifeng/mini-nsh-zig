# Deferred compatibility work

These items do not block M4.1. P1 targets macOS correctness or product workflows. P2 covers lower-frequency compatibility and other platforms. Counts refer to the pinned Native Shell checkout in the [public contract report](PUBLIC_CONTRACTS.md).

| Priority | Work | Next comparison |
| --- | --- | --- |
| P1 | M5 rich text thread isolation | Keep TextKit 1 layout stacks local to each engine call with background layout disabled. Only immutable attributed strings and value geometry may cross to AppKit. Run Main Thread Checker and TSan during concurrent measure, reload and window close. Compare CoreText line and attachment geometry before moving off TextKit. |
| P1 | RichEditor complex structural transactions | Cross-table and isolating edits, custom schema marks, collaborative rebase, composition and history for structural commands without step maps. |
| P1 | Native transfer and editing | Embedded HTML, WebArchive and RTF images, file promises during reload, signed sandbox and real Finder, Safari and Mail input in M5. |
| P1 | Streams edge cases | Both branches of `tee()` and cancellation or errors during `pipeThrough()`. |
| P2 | Web Crypto | Remaining algorithms, invalid inputs and exception names. |
| P2 | macOS properties | [24 low-frequency prop names](PUBLIC_CONTRACTS.md#macos-application-scope) across 88 component/prop pairs, to be prioritized from real application use. |
| P2 | Non-macOS properties | 371 platform props. Revisit with the corresponding backend. |
| P2 | `nsh/test` | 111 test driver methods. Track independently of application runtime behavior. |
| P2 | Remaining parity research | Other method shapes, accessibility and style variants, archive interchange and idle compaction after exceptional memory bursts. |
