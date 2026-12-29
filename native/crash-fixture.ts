import {spawnSync,execFileSync} from 'node:child_process';
import {mkdtempSync,readFileSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';

const runtime=JSON.parse(readFileSync(join(import.meta.dir,'artifacts/runtime.json'),'utf8'));
const executable=join(runtime.binaryDirectory,'ProfileCrashFixture');
if(!execFileSync('/usr/bin/lipo',['-archs',executable],{encoding:'utf8'}).trim().split(/\s+/).includes(process.arch==='arm64'?'arm64':'x86_64'))throw Error('Build the host architecture before crash fixtures.');
const boundaries=['after-authority','after-stage-0','after-stage-1','after-staging','after-backup-0','after-install-0','after-backup-1','after-install-1','before-commit','after-commit'];
const results:Record<string,boolean>={},details=[];
for(const direction of ['fresh','restore'])for(const boundary of boundaries){
 const root=mkdtempSync('/private/tmp/profile-switcher-crash-');
 const args=['--root',root,'--direction',direction,'--boundary',boundary];
 const killed=spawnSync(executable,[...args,'--initialize'],{encoding:'utf8',timeout:15000});
 if(killed.signal!=='SIGKILL')throw Error('Boundary was not reached: '+direction+' '+boundary+' '+killed.stderr);
 const restarted=spawnSync(executable,[...args,'--recover'],{encoding:'utf8',timeout:15000});
 const checks=restarted.status===0?JSON.parse(restarted.stdout):{};
 const passed=restarted.status===0&&Object.keys(checks).length===7&&Object.values(checks).every(v=>v===true);
 results[direction+':'+boundary]=passed;details.push({direction,boundary,terminatedBy:killed.signal,restartedExit:restarted.status,checks});
 if(!passed)throw Error('Recovery differs: '+JSON.stringify(details.at(-1)));
}
writeFileSync(join(import.meta.dir,'evidence/crash-fixture.json'),JSON.stringify(results,null,2));
writeFileSync(join(import.meta.dir,'evidence/crash-protocol.json'),JSON.stringify({protocol:'Twenty fresh-process termination/restart pairs. Only a disposable CLI kills itself; no managed or installed app is terminated. Two selected locations; fresh and saved incoming profiles. Prepared boundaries restore outgoing state; durable commit keeps incoming state. Native database authority, snapshots, live files, journal cleanup and an unrelated sentinel are checked.',details},null,2));
console.log(JSON.stringify(results));
