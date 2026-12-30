import {execFileSync,spawnSync} from 'node:child_process';
import {readFileSync,writeFileSync,mkdtempSync,readdirSync,lstatSync,readlinkSync} from 'node:fs';
import {join} from 'node:path';
import {homedir} from 'node:os';
import {createHash,randomUUID} from 'node:crypto';
const runtime=await Bun.file(new URL('./artifacts/runtime.json',import.meta.url)).json();
const root=mkdtempSync('/private/tmp/profile-switcher-fixture-apps-'),app=join(root,'Profile Native Fixture.app');
const run=(cmd:string,args:string[])=>execFileSync(cmd,args,{encoding:'utf8'});
const hash=(p:string)=>createHash('sha256').update(readFileSync(p)).digest('hex');
function bundleDigest(app:string){const h=createHash('sha256');function walk(rel:string){const path=join(app,rel),s=lstatSync(path);h.update(rel+'\0'+(s.mode&0o777)+'\0');if(s.isSymbolicLink())h.update(readlinkSync(path));else if(s.isDirectory())for(const name of readdirSync(path).sort())walk(join(rel,name));else h.update(readFileSync(path));}walk('');return h.digest('hex');}
const originalBinary=join(runtime.nativeApp,'Contents/MacOS/ProfileSwitcher'),before=bundleDigest(runtime.nativeApp);
if(spawnSync('/usr/bin/plutil',['-extract','NativeMigrationFixtureOnly','raw','-o','-',join(runtime.nativeApp,'Contents/Info.plist')]).status===0)throw Error('Distributable must be unmarked');
run('/usr/bin/ditto',['--norsrc',runtime.nativeApp,app]);
const id='local.profileswitcher.fixture.native.r'+randomUUID().replaceAll('-',''),info=join(app,'Contents/Info.plist');
run('/usr/bin/plutil',['-replace','CFBundleIdentifier','-string',id,info]);
run('/usr/bin/plutil',['-insert','NativeMigrationFixtureOnly','-bool','YES',info]);
run('/usr/bin/codesign',['--force','--deep','--sign','-',app]);run('/usr/bin/codesign',['--verify','--strict','--deep',app]);
if(bundleDigest(runtime.nativeApp)!==before)throw Error('Original bundle changed');
const record={fixtureOnly:true,root,nativeApp:app,nativeBundleIdentifier:id,binaryDirectory:runtime.binaryDirectory,originalsUnchanged:true};
writeFileSync(new URL('./artifacts/fixture-runtime.json',import.meta.url),JSON.stringify(record,null,2));
if(process.argv.includes('--negative-check')){
 const profile=join(root,'negative.sb');
 writeFileSync(profile,'(version 1)\n(allow default)\n(deny file-read* file-write* (subpath '+JSON.stringify(join(homedir(),'Library'))+'))\n(deny mach-lookup (global-name-regex ".*(securityd|keychain|Keychain|pasteboard|Pasteboard|pboard|servicemanagement|ServiceManagement|backgroundtaskmanagement|BackgroundTaskManagement).*$"))\n');
 const result=spawnSync('/usr/bin/sandbox-exec',['-f',profile,join(app,'Contents/MacOS/ProfileSwitcher')],{encoding:'utf8',timeout:15000});
 if(result.status!==78||result.stdout!=='PROFILE_SWITCHER_NATIVE_FIXTURE_ONLY_REJECTED\n')throw Error('Early fixture refusal failed');
 writeFileSync(new URL('./evidence/fixture-only-negative.json',import.meta.url),JSON.stringify({fixtureOnly:true,outcomes:[{kind:'native',exitCode:78,exactSentinel:true}],originalsUnchanged:bundleDigest(runtime.nativeApp)===before},null,2));
}
console.log(JSON.stringify(record));
