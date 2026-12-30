# Verification scope

Swift is the current implementation. The former Electron app, TypeScript engine/renderer tests, original-reader comparison and comparative resource benchmark are retired from the active graph; Git history retains them. The obsolete PUBLIC-SOURCE.json binding was removed because this cleanup changes build/test inputs.

Run bun run verify for fresh results. It runs native XCTest and Bun tool/site tests, typecheck, native packaging, focused native legacy-import regressions,20 crash/restart cases,7 package checks and native fixture-only guard/load probes. GUI system/disposable-host checks are opt-in under --ui-fixtures and are not counted by the headless suite. Native upgrade tests verify legacy-format acceptance and preservation; they no longer claim comparison against an independently executing old engine.

The native XCTest suite contains43 cases. Exact fresh outcomes and command logs are local under native/evidence; no historical53-test TypeScript count is a current claim. Existing UI behavior/source is retained, but rendered acceptance, full system permission states, private-data adoption, reboot and other-platform runtime require separate evidence.

See [build and recovery](README.md). This source change does not install, launch private profiles, deploy the website or publish a release.
