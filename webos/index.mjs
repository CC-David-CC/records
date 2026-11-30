import {mountBinaryStudio} from './binary-studio.mjs';
import manifest from './app.json' with {type:'json'};

export function mount(host) {
  const studio = mountBinaryStudio(host, {
    name:manifest.name, extension:manifest.extension, openExtensions:[manifest.extension],
    imports:['.csv','.tsv'], browserSession:true,
  });
  if (host.session().public.kind === 'registered') {
    const controller = new AbortController();
    const dispose = studio.dispose;
    studio.dispose = () => {controller.abort();dispose();};
    studio.ready.then(async () => {
      const context = await host.storage.workspaceFileContext();
      if (!context.valid() || controller.signal.aborted) return;
      const {installExchange} = await import('./native/document-exchange.mjs');
      const {installTeamProjects} = await import('./team-projects.mjs');
      await Promise.all([installExchange(studio,host,context,controller.signal),
        installTeamProjects(studio,context,controller.signal,manifest)]);
    }).catch(error => {
      if (!controller.signal.aborted && ![403,404].includes(error.status)) console.warn('Records account controls unavailable.',error.message);
    });
  }
  return studio;
}
