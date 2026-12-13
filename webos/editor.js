import '../src/styles/tokens.css';
import '../src/styles/base.css';
import '../src/styles/components.css';
import '../src/styles/shell.css';
import '../src/styles/views.css';
import {App, avatar} from '../src/ui/app.js';
import {BasePage} from '../src/ui/basepage.js';
import {installTooltips} from '../src/ui/tooltip.js';
import {applyTheme,useWindowPreferences} from '../src/ui/prefs.js';
import {Store} from '../src/data/store.js';
import {memoryBackend,memoryKv} from '../src/data/backend.js';
import {memoryJournal} from '../src/data/journal.js';
import {importFileDialog,addTableFromPlan} from '../src/ui/importer.js';
import {decodeProject,encodeProject} from './project.js';

useWindowPreferences();
applyTheme();
installTooltips();
const root = document.getElementById('app');
let page, username, cleanVersion, request;
async function openBase(project) {
  const backend = memoryBackend();
  const store = new Store({backend,kv:memoryKv(),journal:memoryJournal(),user:username});
  await store.init();
  if (project) for (const [path,blob] of project.blobs) await backend.write(path,blob);
  const doc = project?.doc;
  const id = await store.createBase(doc ? {doc,id:doc.id,name:doc.name,color:doc.color,icon:doc.icon,records:project.records} : {});
  const app = new App(root,{store,env:'webos', user:{username}});
  app.accountButton = () => Object.assign(avatar(username),{title:username});
  app.isDirty = () => page?.base?.version !== cleanVersion;
  app.navigate = () => { request = 'open'; };
  const candidate = new BasePage(app,id);
  app.page = candidate;
  await candidate.load();
  await page?.destroy();
  page = candidate;
  cleanVersion = page.base.version;
  root.replaceChildren(page.el);
  root.removeAttribute('aria-busy');
  page.renderStatus();
  page.base.on('change',() => page.renderStatus());
}

window.webosProject = {
  workspace_ready:() => true,
  async startSession(identity) { username = identity.displayName; await openBase(null); },
  project_identity:() => page.base.id,
  project_dirty:() => page.base.version !== cleanVersion,
  async new_project() { await openBase(null); },
  async open_project(name,bytes) { await openBase(decodeProject(bytes)); return true; },
  async import_project(bytes) {
    await openBase(decodeProject(bytes));
    cleanVersion = null;
    page.renderStatus();
  },
  async project_snapshot() {
    const revision = String(page.base.version);
    return {bytes:await encodeProject(page.base,page.store), revision};
  },
  project_saved(revision) {
    cleanVersion = Number(revision);
    page.renderStatus();
    return cleanVersion === page.base.version;
  },
  async import_file(name, bytes) {
    const editorPage = page;
    // The desktop releases the iframe for review before waiting for a result.
    let finish, checkSession;
    const outcome = new Promise(resolve => { finish = resolve; });
    const dialog = await importFileDialog({
      onReadError(message) { throw Error(message); },
      onClose(result) { finish(result === true); },
      file: new File([bytes], name), mode: 'table', base: editorPage.base, targets: editorPage.base.tableList(),
      onDone: (imported) => {
        checkSession?.();
        if (page !== editorPage) throw new Error('The open project changed.');
        if (imported.table) {
          editorPage.applyTableImport(imported);
          editorPage.go(imported.table.id);
        } else {
          editorPage.go(addTableFromPlan(editorPage.base, imported.plan));
        }
      },
    });
    return {
      reviewImport(check) { checkSession = check; return outcome; },
      cancelImport() { dialog.close(); },
    };
  },
  take_file_request() { const next = request; request = null; return next; },
};
