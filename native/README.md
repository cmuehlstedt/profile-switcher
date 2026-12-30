# Native build and recovery

The primary app is SwiftUI/AppKit2.0.0, targeting macOS13. Normal runtime has no Electron/Node/Bun dependency. Build tools require Xcode and Bun.

```sh
bun install --frozen-lockfile
bun run test
bun run typecheck
bun run build
bun run verify
```

The native builder signs in a private temporary directory, freezes disposable fixture tools separately, and emits DMG/ZIP containers in native/artifacts. Signing is ad hoc, not notarized. bun run start opens the built native app; package is an alias of the native build.

Existing state versions1/2 and opaque snapshots are imported into a separate native-v1 store after validation, with source preservation and retry protection. Keep prior app/store backups until recovery is verified. Snapshots remain unencrypted, matching the original format. Export recovery copy writes the original JSON/snapshot wire format; keep state.json and snapshots from the same export together. Never mix recovery copies or overwrite a live private store during testing.

Default verification is headless. Native GUI/host fixtures remain opt-in under bun native/verify.ts --ui-fixtures and use disposable roots only. Native signed fixture clones retain early argumentless exit78 protection; the retired Electron clone/comparator is no longer built. See [verification limits](VERIFICATION.md).
