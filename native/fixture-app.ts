import {execFileSync,spawnSync} from 'node:child_process';
import {readFileSync,writeFileSync,mkdtempSync,mkdirSync,existsSync,readdirSync,lstatSync,readlinkSync} from 'node:fs';
import {join,resolve} from 'node:path';
import {homedir} from 'node:os';
import {createHash,randomUUID} from 'node:crypto';

const repo=resolve(import.meta.dir,'..');
const runtime=JSON.parse(readFileSync(join(import.meta.dir,'artifacts/runtime.json'),'utf8'));
const reference=JSON.parse(readFileSync(join(repo,'.package-result.json'),'utf8'));
const root=mkdtempSync('/private/tmp/profile-switcher-fixture-apps-');
const identitySuffix='r'+randomUUID().replaceAll('-','');
const run=(command:string,args:string[])=>execFileSync(command,args,{encoding:'utf8',stdio:['ignore','pipe','pipe']});
const hash=(file:string)=>createHash('sha256').update(readFileSync(file)).digest('hex');
function bundleDigest(app:string){
 const digest=createHash('sha256');
 function walk(relative:string){
  const path=join(app,relative),info=lstatSync(path);
  digest.update(relative+'\0'+(info.mode&0o777)+'\0');
  if(info.isSymbolicLink())digest.update('link\0'+readlinkSync(path));
  else if(info.isDirectory())for(const name of readdirSync(path).sort())walk(join(relative,name));
  else digest.update(readFileSync(path));
 }
 walk('');return digest.digest('hex');
}
const originals=[runtime.nativeApp,reference.app];
const before=originals.map(bundleDigest);
const clones=originals.map((source,index)=>{
 const app=join(root,index===0?'Profile Native Fixture.app':'Profile Electron Fixture.app');
 run('/usr/bin/ditto',['--norsrc',source,app]);
 const info=join(app,'Contents/Info.plist');
 run('/usr/bin/plutil',['-replace','CFBundleIdentifier','-string',`local.profileswitcher.fixture.${index===0?'native':'electron'}.${identitySuffix}`,info]);
 run('/usr/bin/plutil',['-insert','NativeMigrationFixtureOnly','-bool','YES',info]);
 if(index===1)writeFileSync(join(app,'Contents/Resources/native-migration-fixture-only'),'fixture-only\n');
 run('/usr/bin/codesign',['--force','--deep','--sign','-',app]);
 run('/usr/bin/codesign',['--verify','--strict','--deep',app]);
 return app;
});
for(let index=0;index<originals.length;index++){
 if(bundleDigest(originals[index])!==before[index])throw Error('Original bundle changed');
 if(existsSync(join(originals[index],'Contents/Resources/native-migration-fixture-only')))throw Error('Original marked');
 const check=spawnSync('/usr/bin/plutil',['-extract','NativeMigrationFixtureOnly','raw','-o','-',join(originals[index],'Contents/Info.plist')],{encoding:'utf8'});
 if(check.status===0)throw Error('Original fixture flag present');
}
const record={fixtureOnly:true,root,nativeApp:clones[0],electronApp:clones[1],nativeBundleIdentifier:`local.profileswitcher.fixture.native.${identitySuffix}`,electronBundleIdentifier:`local.profileswitcher.fixture.electron.${identitySuffix}`,binaryDirectory:runtime.binaryDirectory,originalsUnchanged:true};
writeFileSync(join(import.meta.dir,'artifacts/fixture-runtime.json'),JSON.stringify(record,null,2));
if(process.argv.includes('--negative-check')){
 const profile=join(root,'negative.sb');
 const library=JSON.stringify(join(homedir(),'Library'));
 writeFileSync(profile,`(version 1)\n(allow default)\n(deny file-read* file-write* (subpath ${library}))\n(deny mach-lookup (global-name-regex ".*(securityd|keychain|Keychain|pasteboard|Pasteboard|pboard|servicemanagement|ServiceManagement|backgroundtaskmanagement|BackgroundTaskManagement).*$"))\n`);
 const outcomes=clones.map((app,index)=>{
  const executable=join(app,'Contents/MacOS',index===0?'ProfileSwitcher':'Electron');
  const result=spawnSync('/usr/bin/sandbox-exec',['-f',profile,executable],{encoding:'utf8',timeout:15000});
  const sentinel=index===0?'PROFILE_SWITCHER_NATIVE_FIXTURE_ONLY_REJECTED':'PROFILE_SWITCHER_ELECTRON_FIXTURE_ONLY_REJECTED';
  if(result.status!==78 || result.stdout!==sentinel+'\n')throw Error(`Argumentless clone ${index} failed: exit=${result.status}, signal=${result.signal}, sentinelMatch=${result.stdout===sentinel+'\n'}, ${result.stderr.slice(-500)}`);
  return {kind:index===0?'native':'electron',exitCode:result.status,sentinel,exactSentinel:true,binarySha256:hash(executable)};
 });
 const noMockRoot=join(root,'work/no-mock');mkdirSync(noMockRoot,{recursive:true});
 const noMock=spawnSync('/usr/bin/sandbox-exec',['-f',profile,join(clones[1],'Contents/MacOS/Electron'),'--fixture'],{env:{...process.env,PROFILE_SWITCHER_FIXTURE_ROOT:noMockRoot},encoding:'utf8',timeout:15000});
 const sentinel='PROFILE_SWITCHER_ELECTRON_FIXTURE_ONLY_REJECTED';
 if(noMock.status!==78||noMock.stdout!==sentinel+'\n')throw Error('Marked source accepted missing mock-keychain switch');
 outcomes.push({kind:'electron-missing-mock-switch',exitCode:noMock.status,sentinel,exactSentinel:true,binarySha256:hash(join(clones[1],'Contents/MacOS/Electron'))});
 writeFileSync(join(import.meta.dir,'evidence/fixture-only-negative.json'),JSON.stringify({fixtureOnly:true,outcomes,originalsUnchanged:true},null,2));
}
console.log(JSON.stringify(record));
