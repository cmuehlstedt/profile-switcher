# Profile Switcher verification scope

The published application, build and test inputs are byte-identical to the locally tested Swift source snapshot. [PUBLIC-SOURCE.json](PUBLIC-SOURCE.json) records their Git blob IDs and a reproducible digest. This publication changes documentation and excludes private audit metadata; it does not claim a new CI or hardware run.

| Prior local suite | Passed |
| --- | ---: |
| Swift tests | 43 |
| Bun tests | 53 |
| Bun assertions | 235 |

Normal/compact windows, profile dialogs and synthetic setup/file-picker flows. Complete menus, system alerts and private-profile adoption are not verified.

Rendered checks were scoped comparisons, not proof of universal glyph/pixel identity. Full appearance variants, normal startup with private data, permission prompts, reboot/login and older-macOS/Intel runtime remain unverified. Detailed local measurements and audit receipts were delivered separately and are not embedded in this public source tree.

Run the commands in the [native build guide](README.md) to produce fresh local results. No merge, release or default-branch replacement is represented by this migration branch.
