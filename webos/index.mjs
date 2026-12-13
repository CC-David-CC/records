import {createAppProjectStore, mountBinaryStudio} from './binary-studio.mjs';
import {installBusinessBooks} from './business-books.mjs';
import manifest from './app.json' with {type:'json'};

const projectStore = createAppProjectStore({resource:manifest.id,name:manifest.name,maxBytes:32*1024*1024});

// Account tools arrive asynchronously. Keep their original listeners, command
// guards and tab order, including actions installed after the studio is ready.
function arrangeTools(studio, signal) {
  const root = studio.element;
  const doc = root.ownerDocument;
  const bar = root.querySelector('.binary-studio-tools');
  const primary = new Set(['New', 'Open', 'Import', 'Save', 'Save as']);
  const actions = [...bar.querySelectorAll('button')].filter(button => primary.has(button.textContent));
  for (const button of actions) button.classList.add('records-primary');
  const more = doc.createElement('button');
  more.type = 'button';
  more.className = 'records-more';
  more.textContent = 'More';
  more.title = 'More tools for files, teams and business';
  more.setAttribute('aria-label', 'More tools');
  const style = doc.createElement('style');
  style.textContent = `
    .binary-studio.records-workspace { container: records / inline-size; }
    .records-workspace .binary-studio-tools > .records-more { display: none; }
    @container records (max-width: 62rem) {
      .records-workspace .binary-studio-tools {
        padding: 4px; gap: 4px; max-height: min(32rem, 60vh); overflow-y: auto;
      }
      .records-workspace .binary-studio-tools > button {
        min-width: 44px; min-height: 44px; flex: 1 0 auto; padding-inline: 4px; font-size: .875rem;
      }
      .records-workspace .binary-studio-tools > .records-more { display: block; }
      .records-workspace .records-more::after { content: ' ▾'; }
      .records-workspace .records-more[aria-expanded=true]::after { content: ' ▴'; }
      .records-workspace .binary-studio-tools:not(.records-expanded) > button:not(.records-primary, .records-more) {
        display: none;
      }
    }
  `;
  root.classList.add('records-workspace');
  root.append(style);
  bar.prepend(...actions, more);
  function expand(open) {
    bar.classList.toggle('records-expanded', open);
    more.setAttribute('aria-expanded', String(open));
    if (!open) bar.scrollTop = 0;
  }
  expand(false);
  more.addEventListener('click', () => expand(!bar.classList.contains('records-expanded')), {signal});
  bar.addEventListener('keydown', event => {
    if (event.key !== 'Escape' || !bar.classList.contains('records-expanded')) return;
    event.preventDefault();
    event.stopPropagation();
    expand(false);
    more.focus();
  }, {signal});
  bar.addEventListener('click', event => {
    const action = event.target.closest('button');
    if (action && action !== more) expand(false);
  }, {signal});
}

export function mount(host) {
  const studio = mountBinaryStudio(host, {
    name:manifest.name, extension:manifest.extension, openExtensions:[manifest.extension],
    imports:['.csv','.tsv'], projectImportLabel:'Import Records backup', browserSession:true, projectStore,
  });
  if (host.session().public.kind === 'registered') {
    const controller = new AbortController();
    arrangeTools(studio, controller.signal);
    const dispose = studio.dispose;
    studio.dispose = () => {controller.abort();dispose();};
    studio.ready.then(async () => {
      const context = await host.storage.workspaceFileContext();
      if (!context.valid() || controller.signal.aborted) return;
      const {installMarketTrades} = await import('./market-trades.mjs');
      installMarketTrades(studio,context,controller.signal,manifest.id);
      const {installProcurementTenders} = await import('./procurement-tenders.mjs');
      installProcurementTenders(studio,context,controller.signal,manifest.id);
      const {installConcessionRoyalties} = await import('./concession-royalties.mjs');
      installConcessionRoyalties(studio,context,controller.signal,manifest.id);
      const {installBeneficiaryCustody} = await import('./beneficiary-custody.mjs');
      installBeneficiaryCustody(studio,context,controller.signal,manifest.id);
      const {installOutsideExchange} = await import('./outside-exchange.mjs');
      installOutsideExchange(studio,context,controller.signal,manifest.id);
      const {installRestrictedGrants} = await import('./restricted-grants.mjs');
      installRestrictedGrants(studio,context,controller.signal,manifest.id);
      const {installCommunityPrograms} = await import('./community-programs.mjs');
      installCommunityPrograms(studio,context,controller.signal,host);
      const {installWorkerCredentials} = await import('./native/worker-credentials.mjs');
      installWorkerCredentials(studio,context,controller.signal,host);
      const {installExchange} = await import('./native/document-exchange.mjs');
      const {installTeamProjects} = await import('./team-projects.mjs');
      await Promise.all([installExchange(studio,host,context,controller.signal),
        installTeamProjects(studio,context,controller.signal,manifest)]);
    }).catch(error => {
      if (!controller.signal.aborted && ![403,404].includes(error.status)) console.warn('Records account controls unavailable.',error.message);
    });
  }
  return installBusinessBooks(studio,host,'records');
}
