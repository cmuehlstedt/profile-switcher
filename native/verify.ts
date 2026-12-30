import {spawnSync} from 'node:child_process';
import {mkdirSync,writeFileSync} from 'node:fs';
import {join,resolve} from 'node:path';
const repo=resolve(import.meta.dir,'..'),evidence=join(import.meta.dir,'evidence');mkdirSync(evidence,{recursive:true});
const commands=[['bun','run','test'],['bun','run','typecheck'],['bun','run','build'],['bun','native/upgrade-fixture.ts'],['bun','native/crash-fixture.ts'],['bun','native/verify-package.ts'],['bun','native/fixture-app.ts','--negative-check'],['bun','native/fixture-positive.ts']];
if(process.argv.includes('--ui-fixtures'))commands.push(['bun','native/system-fixture.ts'],['bun','native/fixture.ts']);
const checks:{command:string[];exitCode:number|null;log:string}[]=[];
for(const command of commands){const r=spawnSync(command[0],command.slice(1),{cwd:repo,encoding:'utf8',timeout:180000});const log='verify-'+checks.length+'.log';writeFileSync(join(evidence,log),(r.stdout??'')+(r.stderr??''));checks.push({command,exitCode:r.status,log});writeFileSync(join(evidence,'verification.json'),JSON.stringify({complete:false,checks},null,2));if(r.status!==0)throw Error('Failed '+command.join(' ')+'; see '+log);}
writeFileSync(join(evidence,'verification.json'),JSON.stringify({complete:true,checks,scope:'Native-only validation. Original Electron reader/comparator and comparative benchmark retired. GUI fixtures run only with explicit --ui-fixtures; no visual/platform acceptance implied.'},null,2));
console.log(JSON.stringify({complete:true,commands:checks.length}));
