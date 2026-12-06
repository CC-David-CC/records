import {createAppProjectStore, mountBinaryStudio} from './binary-studio.mjs';
import {installBusinessBooks} from './business-books.mjs';
import manifest from './app.json' with {type:'json'};

const projectStore = createAppProjectStore({resource:manifest.id,name:manifest.name,maxBytes:32*1024*1024});

export function mount(host) {
  const studio = mountBinaryStudio(host, {
    name:manifest.name, extension:manifest.extension, openExtensions:[manifest.extension],
    imports:['.csv','.tsv'], projectImportLabel:'Import Records backup', browserSession:true, projectStore,
  });
  if (host.session().public.kind === 'registered') {
    const controller = new AbortController();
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
