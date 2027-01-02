# Profile Switcher

Profile Switcher 2.0.0 is a native macOS SwiftUI/AppKit application for switching compatible applications between independent local profiles. It preserves named snapshots, transaction recovery, graceful quitting and the original profile formats. Normal runtime uses only system frameworks.

## Download

[Download Profile Switcher for Mac](https://github.com/cmuehlstedt/profile-switcher/releases/download/v2.0.0/Profile-Switcher-2.0.0-arm64-notarized.dmg) (Apple Silicon, macOS 13 or later). Open the DMG and drag the app into Applications. The recommended release is Developer ID-signed and Apple-notarized; macOS privacy permissions still apply. See the [release notes](https://github.com/cmuehlstedt/profile-switcher/releases/tag/v2.0.0) and [checksums](https://github.com/cmuehlstedt/profile-switcher/releases/download/v2.0.0/SHA256SUMS-notarized.txt).

## Build and run

Requires macOS13 or later, Xcode and Bun for development tooling.

```sh
bun install --frozen-lockfile
bun run test
bun run typecheck
bun run build
bun run start
```

Build and package commands produce an ad-hoc signed app, ZIP and DMG under native/artifacts. The start command opens that native build. The app does not need Bun, Electron or Node at runtime. Do not point tests at private profiles.

See [development](docs/development.md), [storage and recovery](docs/storage-and-recovery.md), [native verification scope](native/VERIFICATION.md) and [website maintenance](docs/website.md). The [download page](https://software.pcb-studios.com/profile-switcher/) follows the current release metadata.

The previous implementation remains in Git history, not in the current application tree. React/Vite/Cloudflare development packages are used solely by the unchanged website tooling. Full visual/platform identity and actual private-profile adoption remain outside automated synthetic coverage.
