import {execFileSync} from 'node:child_process';
const runtime=await Bun.file(new URL('./artifacts/runtime.json',import.meta.url)).json();
execFileSync('/usr/bin/open',[runtime.nativeApp]);
