# Records for WebOS

The source import contains src/records from https://github.com/HeyPuter/everything.git at 4942b165249ac1bec4109063cee242824877309e and the LICENSE at the root of that tree. The first commit preserves the imported subtree and dependency lock. public/legal contains the MIT license and the Lucide and Feather notices from the locked lucide package.

Use Node 24.22.3. Run `npm ci`, `npm test -- --maxWorkers=2`, then `npm run build`. Vite packages the upstream grid, forms, views, CSV importer, links and local attachment editor in dist. The standalone Puter entry is excluded. Each mounted WebOS window edits one base in memory. Open, Save, Save as and window close use the Desktop document host. A .records file carries the base schema, typed cells, view configuration, comments and referenced attachment bytes. My files owns the session lifetime and accepted write revisions. The WebOS assembly supplies binary-studio.mjs and workspace.css alongside webos/index.mjs.
