import {spawn,execFileSync} from 'node:child_process';
import {mkdtempSync,mkdirSync,readFileSync,writeFileSync,readdirSync,lstatSync,readlinkSync,existsSync} from 'node:fs';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
import {stopChild} from './process';

const fixture=await Bun.file(join(import.meta.dir,'artifacts/fixture-runtime.json')).json();
if(fixture.fixtureOnly!==true)throw Error('Marked fixture manifest required');
function digest(app:string){const h=createHash('sha256');function walk(relative:string){const p=join(app,relative),s=lstatSync(p);h.update(relative+'\0'+(s.mode&0o777)+'\0');if(s.isSymbolicLink())h.update('link\0'+readlinkSync(p));else if(s.isDirectory())for(const n of readdirSync(p).sort())walk(join(relative,n));else h.update(readFileSync(p));}walk('');return h.digest('hex');}
const normal=await Bun.file(join(import.meta.dir,'artifacts/runtime.json')).json();
const reference=await Bun.file(join(import.meta.dir,'../.package-result.json')).json();
const originals=[normal.nativeApp,reference.app],before=originals.map(digest);
const outcomes=[];
for(const [kind,app,id] of [['native',fixture.nativeApp,fixture.nativeBundleIdentifier],['electron',fixture.electronApp,fixture.electronBundleIdentifier]]){
 const info=join(app,'Contents/Info.plist');
 const plist=(key:string)=>execFileSync('/usr/bin/plutil',['-extract',key,'raw','-o','-',info],{encoding:'utf8'}).trim();
 if(!app.startsWith('/private/tmp/profile-switcher-fixture-apps-')||plist('NativeMigrationFixtureOnly')!=='true'||plist('CFBundleIdentifier')!==id)throw Error('Fixture identity/marker mismatch');
 if(kind==='electron'&&!existsSync(join(app,'Contents/Resources/native-migration-fixture-only')))throw Error('Source marker missing');
 execFileSync('/usr/bin/codesign',['--verify','--strict','--deep',app],{stdio:'pipe'});
 const base=mkdtempSync('/private/tmp/profile-switcher-fixture-positive-');
 const root=kind==='native'?base:join(base,'work/source');mkdirSync(root,{recursive:true});
 const args=kind==='native'?['--fixture','--root',root,'--probe-import']:['--fixture','--use-mock-keychain','--capture'];
 const child=spawn(join(app,'Contents/MacOS',kind==='native'?'ProfileSwitcher':'Electron'),args,{env:{...process.env,PROFILE_SWITCHER_FIXTURE_ROOT:root},stdio:'ignore'});
 const pid=child.pid;
 try{
  const result=join(root,kind==='native'?'probe-results.json':'ready.json');
  const started=Date.now();
  while(!existsSync(result)){
   if(child.exitCode!==null||Date.now()-started>15000)throw Error(kind+' fixture readiness failed');
   await Bun.sleep(25);
  }
  const data=JSON.parse(readFileSync(result,'utf8'));
  if((kind==='native'?data.loaded:data.ready)!==true)throw Error('Positive fixture failed');
  if(kind==='electron'&&data.mockKeychain!==true)throw Error('Source fixture did not enable mock credentials');
  if(kind==='native'){
   const ended=Date.now();while(child.exitCode===null&&Date.now()-ended<5000)await Bun.sleep(25);
   if(child.exitCode!==0)throw Error('Native probe did not exit normally');
  }
  outcomes.push({kind,pid,fixtureOnly:true,isolatedRoot:true,positive:true,mockKeychain:kind==='electron'?data.mockKeychain:null,nativeExit:kind==='native'?child.exitCode:null});
 }finally{await stopChild(child)}
 if(pid){try{process.kill(pid,0);throw Error('Fixture process remains')}catch(error){if((error as NodeJS.ErrnoException).code!=='ESRCH')throw error}}
}
if(originals.some((app,index)=>digest(app)!==before[index]))throw Error('Original bundle changed');
const evidence={outcomes,originalsUnchanged:true,ownedProcessesGone:true};
writeFileSync(join(import.meta.dir,'evidence/fixture-only-positive.json'),JSON.stringify(evidence,null,2));
console.log(JSON.stringify(evidence));
