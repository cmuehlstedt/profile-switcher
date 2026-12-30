# Compatibility scope

The native app preserves the original identity, icon, snapshot/state formats, supported workflows and recovery behavior. The old Electron/TypeScript implementation remains in Git history and is removed from the current tree.

Native tests cover synthetic registration, named profiles, round trips, refusal, imports and transactional recovery. Prior rendered comparisons describe only their historical observed states; this cleanup performs no new GUI comparison. The former original-app reader/comparator lane is retired explicitly, not counted as a fresh pass. Full visual/platform identity and actual private-profile adoption are unverified. See [verification](VERIFICATION.md).
