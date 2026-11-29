import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {readdir, readFile, writeFile} from 'node:fs/promises';
import {join} from 'node:path';

const root = new URL('../',import.meta.url);
process.chdir(root.pathname);
const git = (...args) => execFileSync('git',args,{encoding:'utf8'}).trim();
if (git('status','--porcelain')) throw Error('Commit the app sources before packaging.');
const sha = bytes => createHash('sha256').update(bytes).digest('hex');
const files = [];
async function inventory(folder) {
  for (const item of await readdir(join('dist',folder),{withFileTypes:true})) {
    const path = join(folder,item.name);
    if (item.isDirectory()) await inventory(path);
    else if (item.isFile()) {
      const bytes = await readFile(join('dist',path));
      files.push({path,bytes:bytes.length,sha256:sha(bytes)});
    } else throw Error('Unexpected package entry ' + path);
  }
}
await inventory('');
const {id} = JSON.parse(await readFile('webos/app.json'));
await writeFile('dist/component-build.json',JSON.stringify({component:id,sourceCommit:git('rev-parse','HEAD'),
  sourceTree:git('rev-parse','HEAD^{tree}'),lockSHA256:sha(await readFile('package-lock.json')),files},null,2));
