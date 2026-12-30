# Development

The application lives in native/Sources: ProfileCore handles profiles, snapshots, path restrictions and transactional recovery; ProfileSwitcher implements AppKit/SwiftUI presentation and graceful application handling. Native tests are in native/Tests.

```sh
bun install --frozen-lockfile
bun run test
bun run typecheck
bun run build
bun run verify
```

Build and package are aliases for the native signed app/DMG/ZIP builder. Start opens its native app. Default verification is headless and native-only. The system/window and disposable-host fixtures remain opt-in via bun native/verify.ts --ui-fixtures and require an exclusive synthetic desktop session; they are not run or counted by the default command.

43 native XCTest cases retain registration, switching, crash recovery, import, rollback, path and credential restrictions. The obsolete TypeScript engine/renderer tests and original-app comparator are retired, not replaced with claimed comparison passes. Bun retains process-cleanup regressions and unchanged website tests. Run fresh commands for actual counts.

Build/test/site tools may use TypeScript. Website React/Vite/Cloudflare dependencies are development-only and are never bundled into the native application. Site source, assets, metadata and deployment are unchanged. See [website maintenance](website.md).

Keep fixtures disposable and synthetic. Never commit profiles, snapshots, receipts, secrets or personal paths. Native behavior/UI changes need their own rendered verification; compilation alone does not prove appearance or operating-system permission behavior.
