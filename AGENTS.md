# Project notes

Profile Switcher is a native macOS SwiftUI/AppKit application. Swift sources and tests live under native/Sources and native/Tests. TypeScript is limited to build, site and test tooling.

Preserve snapshot/state formats, native-v1 isolation, transaction authority and interrupted recovery. Replacement must remain behind path/link/special-file/credential validation and graceful quit; never force quit. Do not add an Electron renderer, preload, IPC or TypeScript application runtime.

Use Bun for tooling: bun run test, bun run typecheck, bun run build and bun run verify. Keep site files and published releases unchanged unless explicitly requested. React/Vite dependencies serve only the website tooling. Normal app runtime must remain system-only.

Use only disposable roots and signed fixture bundles for integration checks. UI/system/host fixtures require an exclusive synthetic desktop session; default verification is headless. No real app profiles or credentials in tests. No snapshots, personal paths, private audit metadata or secrets in Git. Documentation must describe actual commands and distinguish retired comparison coverage from fresh native checks.
