import {spawnSync} from 'node:child_process';
import {mkdirSync,readFileSync,writeFileSync} from 'node:fs';
import {join,resolve} from 'node:path';

const repo=resolve(import.meta.dir,'..'),evidence=join(import.meta.dir,'evidence');
mkdirSync(evidence,{recursive:true});
const checks:{command:string;args:string[];exitCode:number|null}[]=[];
const commands=[
 ['swift','test','--package-path','native'],
 ['bun','test'],
 ['bun','run','typecheck'],
 ['bun','build.ts'],
 ['bun','package.ts'],
 ['bun','native/build.ts'],
 ['bun','native/system-fixture.ts'],
 ['bun','native/upgrade-fixture.ts'],
 ['bun','native/fixture.ts'],
 ['bun','native/crash-fixture.ts'],
 ['swift','build','--package-path','native','-c','release','--triple','x86_64-apple-macosx13.0'],
 ['bun','native/crash-fixture.ts'],
 ['bun','native/verify-package.ts'],
 ['bun','native/benchmark.ts'],
];
for(const [command,...args] of commands){
 console.log('Checking '+command+' '+args.join(' '));
 const result=spawnSync(command,args,{cwd:repo,encoding:'utf8'});
 writeFileSync(join(evidence,'verify-'+checks.length+'.log'),(result.stdout??'')+(result.stderr??''));
 checks.push({command,args,exitCode:result.status});
 writeFileSync(join(evidence,'verification.json'),JSON.stringify({checks,complete:false},null,2));
 if(result.status!==0){console.error((result.stdout??'')+(result.stderr??''));process.exit(1)}
}
const fixtureFiles=['system-fixture.json','upgrade-fixture.json','host-fixture.json','crash-fixture.json','package-verification.json'];
const fixtures=Object.fromEntries(fixtureFiles.map(file=>[file,JSON.parse(readFileSync(join(evidence,file),'utf8'))]));
for(const [file,values] of Object.entries(fixtures))if(!Object.values(values).every(value=>value===true))throw Error('Incomplete fixture '+file);
writeFileSync(join(evidence,'verification.json'),JSON.stringify({checks,complete:true,fixtures,build:JSON.parse(readFileSync(join(import.meta.dir,'artifacts/build.json'),'utf8'))},null,2));
console.log('All executable checks passed. Rendered acceptance and platform limits are recorded separately.');
