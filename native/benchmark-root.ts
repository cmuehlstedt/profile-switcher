import {mkdirSync, mkdtempSync} from 'node:fs';
import {join} from 'node:path';

// Both fixture contracts must hold independently of the checkout's location.
export function benchmarkRoot(kind: 'native' | 'electron'): string {
  const owned = mkdtempSync('/private/tmp/profile-switcher-fixture-benchmark-');
  const root = kind === 'electron' ? join(owned, 'work', 'electron') : owned;
  mkdirSync(root, {recursive: true});
  return root;
}
