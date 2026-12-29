import {stopChild} from './process';
import * as fs from 'node:fs/promises';
import {spawn} from 'node:child_process';
import {join} from 'node:path';
import {randomUUID} from 'node:crypto';
const runtime=await Bun.file(join(import.meta.dir,'artifacts/runtime.json')).json(),exe=join(runtime.nativeApp,'Contents/MacOS/ProfileSwitcher');
async function run(args:string[]){
 const child=spawn(exe,args,{stdio:'ignore'});
 const status=await new Promise<number|null>((done,reject)=>{child.once('error',reject);child.once('exit',done);setTimeout(()=>{if(child.exitCode===null){child.kill('SIGTERM');reject(Error('System fixture timed out'))}},20_000).unref()});
 if(status!==0)throw Error('System fixture exited '+status);
}
const writerRoot=await fs.mkdtemp('/private/tmp/profile-switcher-fixture-writer-');
const primary=spawn(exe,['--fixture','--root',writerRoot],{stdio:'ignore'});
let checks:Record<string,boolean>={};
try {
 const start=Date.now();
 while(!await fs.stat(join(writerRoot,'ready.json')).then(()=>true).catch(()=>false)){
  if(primary.exitCode!==null || Date.now()-start>15_000)throw Error('Primary writer readiness failed');
  await Bun.sleep(25);
 }
 const root=await fs.mkdtemp('/private/tmp/profile-switcher-fixture-system-');
 await run(['--fixture','--root',root,'--self-check']);
 checks=await Bun.file(join(root,'system-results.json')).json();
 await fs.copyFile(join(root,'menus.json'),join(import.meta.dir,'evidence/menus-runtime.json'));
 await fs.copyFile(join(root,'confirmation-keys.json'),join(import.meta.dir,'evidence/confirmation-keys.json'));
 await fs.copyFile(join(root,'edit-menu.json'),join(import.meta.dir,'evidence/edit-menu-runtime.json'));
 for(const name of ['defaultDimensions','minimumDimensions','applicationMenuParity','editMenuParity','windowMenuParity','switchConfirmationCancellation','deleteConfirmationCancellation','setupConfirmationCancellation','separateStore','profileMenu','alternateCopyNotMatched','busyMenuDisabled','closeHidesWindowAndDock','openRestoresWindowAndDock','browsingPreservesArchive','syntheticSecondCopyDetected','productionModelWriterGuard','productionFilesystemWriterGuard'])if(checks[name]!==true)throw Error('System outcome failed: '+name);
 for(const name of ['confirmationEscapeDefaultCancel','confirmationEscapeSecondCancel','confirmationReturnDefaultCancel','confirmationReturnDefaultAccept'])if(checks[name]!==true)throw Error('System key outcome failed: '+name);
 await run(['--fixture','--root',writerRoot,'--probe-import']);
 checks.concurrentWriterRejected=(await Bun.file(join(writerRoot,'probe-results.json')).json()).loaded===false;
 if(!checks.concurrentWriterRejected)throw Error('Concurrent writer accepted');
} finally {
 await stopChild(primary)
}
const unsafe=await fs.mkdtemp('/private/tmp/profile-switcher-fixture-arguments-'),outside='profile-switcher-fixture-'+randomUUID()+'.png';
await run(['--fixture','--root',unsafe,'--capture',unsafe+'/../'+outside]);
checks.captureTraversalRejected=!await fs.stat(join(unsafe,'Library')).then(()=>true).catch(()=>false)&&!await fs.stat(join(unsafe,'..',outside)).then(()=>true).catch(()=>false);
if(!checks.captureTraversalRejected)throw Error('Unsafe capture argument accepted');
await fs.writeFile(join(import.meta.dir,'evidence/system-fixture.json'),JSON.stringify(checks,null,2));
console.log(JSON.stringify(checks));
