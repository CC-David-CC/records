# Records for WebOS

The source import contains src/records from https://github.com/HeyPuter/everything.git at 4942b165249ac1bec4109063cee242824877309e and the LICENSE at the root of that tree. The first commit preserves the imported subtree and dependency lock. public/legal contains the MIT license and the Lucide and Feather notices from the locked lucide package.

Use Node 24.22.3. Run `npm ci`, `npm test -- --maxWorkers=2`, then `npm run build`. Vite packages the upstream grid, forms, views, CSV importer, links and local attachment editor in dist. The standalone Puter entry is excluded. Each mounted WebOS window edits one base in memory. Open, Save, Save as and window close use the Desktop document host. A .records file carries the base schema, typed cells, view configuration, comments and referenced attachment bytes. My files owns the session lifetime and accepted write revisions. The WebOS assembly supplies binary-studio.mjs and workspace.css alongside webos/index.mjs.

## Repeat imports and regional views

WebOS **Import** opens a CSV or TSV from My files. Choose an existing table as the destination and select **Update by matching keys**. For a base with repeated asset codes across offices, select both **Office** and **Asset code**. Text keys use exact spelling after trimming leading and trailing whitespace. Single select keys match option names without regard to case. The preview shows additions, updates, unchanged rows, and rows blocked by blank keys, duplicate keys, or invalid values. Existing cells survive blank CSV values. Related records, attachments and calculated fields remain intact. A complete merge is one Undo step.

CSV columns with explicit ISO timestamp offsets are recognized as Date with time. Records stores the instant in UTC, and CSV exports the UTC value. Put amounts for different currencies in separately named fields such as **USD** and **JPY**. Import keeps a column containing several currency symbols as text. In a saved view, filter by **Office** and use its **Download CSV** command to export the filtered rows and visible columns. The editable `.records` project contains the full base with links and attachments.

## Physical phone replay

Use an enrolled account for the signed-in ksu.codes preview. The Anon step applies to the development desktop where the Records launcher is enabled for guests.

1. Open **Office → Records**, import a CSV from My files as a new table, link one row to a second table, and attach a small file to the linked row.
2. Import a revised CSV from My files into that same table. Select **Update by matching keys**, choose the key fields, and review the preview. Check that a duplicate key disables Import. Use a corrected CSV to apply a change, then test Undo and Redo.
3. Filter a view to one office, download its CSV, and check that the other office is absent and currency columns still have their own values. Save the `.records` project, close it, and reopen it from My files in a fresh sign-in. Check the view, linked record, and attachment.
4. Repeat a small edit and save as Anon. Reopen the temporary project in the same guest session. Start a fresh guest session and verify the temporary and signed-in projects are absent.

### Document exchange preview

In an enrolled WebOS account, save a Records project and open **Document exchange**. Enter the recipient’s WebOS account ID and a title. Choose each CSV, TSV, PDF or evidence image from My files and select **Offer documents**. Only the chosen file revisions are offered. The recipient opens Document exchange under their own login, checks the filenames, and chooses **Accept into My files**. If a name already exists, select an empty folder and retry. For CSV data use the normal Records import preview, choose the destination table and key fields, and save. **Acknowledge with saved project** confirms the recipient’s saved revision. Both accounts can open **Delivery receipt** to check the source digests, received file revisions and the acknowledged project.

The ksu.codes preview was exercised in English with three separately signed-in fictional businesses. A contractor issued a $180 repair invoice. The intended landlord accepted the CSV, PDF and photograph, imported the CSV twice and retained one bill row. A second landlord with the same work-order number was denied the delivery. A fourth, unenrolled account was denied the launcher and the signed exchange command. The live PostgreSQL rows and file digests matched the browser receipt. Personal Files, addressed copies and acknowledgements are covered by this replay. Shared team editing and physical-device qualification remain open. [App revision](https://github.com/CC-David-CC/records/commit/a8475a9d0572e4c2f3f0a57e354710272c7f0d22) · [Shared Files revision](https://github.com/CC-David-CC/storage/commit/f35eb10c4a0834f5e44835873e5403dc42bcadc8)
