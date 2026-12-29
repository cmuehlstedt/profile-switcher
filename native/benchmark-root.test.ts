import {expect, test} from 'bun:test';
import {realpathSync, rmSync} from 'node:fs';
import {dirname} from 'node:path';
import {benchmarkRoot} from './benchmark-root';

test('benchmark roots satisfy fixture contracts outside a work checkout', () => {
  const native = benchmarkRoot('native');
  const electron = benchmarkRoot('electron');
  try {
    for (const root of [native, electron]) {
      expect(root.startsWith('/private/tmp/profile-switcher-fixture-')).toBe(true);
      expect(realpathSync(root)).toBe(root);
    }
    expect(electron.includes('/work/')).toBe(true);
    expect(electron.startsWith(native + '/')).toBe(false);
    expect(native.startsWith(electron + '/')).toBe(false);
  } finally {
    rmSync(native, {recursive: true});
    rmSync(dirname(dirname(electron)), {recursive: true});
  }
});
