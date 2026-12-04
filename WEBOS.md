# Records for WebOS

The source import contains src/records from https://github.com/HeyPuter/everything.git at 4942b165249ac1bec4109063cee242824877309e and the LICENSE at the root of that tree. The first commit preserves the imported subtree and dependency lock. public/legal contains the MIT license and the Lucide and Feather notices from the locked lucide package.

Use Node 24.22.3. Run `npm ci`, `npm test -- --maxWorkers=2`, then `npm run build`. Vite packages the upstream grid, forms, views, CSV importer, links and local attachment editor in dist. The standalone Puter entry is excluded. Each mounted WebOS window edits one base in memory. Open, Save, Save as and window close use the Desktop document host. A .records file carries the base schema, typed cells, view configuration, comments and referenced attachment bytes. My files owns the session lifetime and accepted write revisions. The WebOS assembly supplies binary-studio.mjs and workspace.css alongside webos/index.mjs.

## Repeat imports and regional views

WebOS **Import** opens a CSV or TSV from My files. Choose an existing table as the destination and select **Update by matching keys**. For a base with repeated asset codes across offices, select both **Office** and **Asset code**. Text keys use exact spelling after trimming leading and trailing whitespace. Single select keys match option names without regard to case. The preview shows additions, updates, unchanged rows, and rows blocked by blank keys, duplicate keys, or invalid values. Existing cells survive blank CSV values. Related records, attachments and calculated fields remain intact. A complete merge is one Undo step.

CSV columns with explicit ISO timestamp offsets are recognized as Date with time. Records stores the instant in UTC, and CSV exports the UTC value. Put amounts for different currencies in separately named fields such as **USD** and **JPY**. Import keeps a column containing several currency symbols as text. In a saved view, filter by **Office** and use its **Download CSV** command to export the filtered rows and visible columns. The editable `.records` project contains the full base with links and attachments.

## Moving a project between folders or devices

In **My files**, select a saved `.records` project and choose **Rename** or **Move**. **Download** exports the editable project, including its attachments. To keep an independent copy, open a different folder in My files, select **Upload**, choose the downloaded file, and open it in Records. In the signed-in ksu.codes check, both files reopened with the same native project, seven view types and three attachments. Each copy had its own accepted Files revision. The upload rejected a project with the wrong format identifier and one with a missing attachment.

## Signed-in storage and recovery

PostgreSQL holds the records, table schema, saved views, comments, links and attachment references for each accepted revision. Records opens saved projects from its own **Open** dialog. **Download** generates the editable `.records` document from those facts. An explicitly saved My Files project uses the same native codec. Earlier archived revisions and uploaded attachments retain their original bytes and checksums. [Database schema and source dependencies](server/DEPENDENCIES.md#app-projects-and-originals)

When another window or team member advances the revision, keep your draft open or use **Save as** to save it under a different name. Reopen the accepted revision before applying your changes. Team projects lets an entitled worker save a fresh working copy under a new name. An addressed receipt still points to the exact delivered or reviewed revision.

## Local inspection forms

A Records form adds rows to one table in the editable project. Select a table in a saved base and choose **Create view → Form**. Choose a title, field labels, help text and required fields. Select **Open form** to use it. A blank required field displays an error. A successful submission adds a row. Choose **Save** in the WebOS window to commit it to My files. If WebOS displays **Connection interrupted**, keep the tab open, reconnect and save the draft.

In Grid view, expand the saved row to add a comment. **Record actions** includes Duplicate record and Delete record. The app’s **Undo** can recover a deleted record with its comment while that editor remains open. In the signed-in inspection replay, a fresh login after a gateway restart reopened the recovered record, its comment and the required form.

## Physical phone replay

Use an enrolled account for the signed-in ksu.codes preview. The Anon step applies to the development desktop where the Records launcher is enabled for guests.

1. Open **Management → Records & Reporting → Records**, import a CSV from My files as a new table, link one row to a second table, and attach a small file to the linked row.
2. Import a revised CSV from My files into that same table. Select **Update by matching keys**, choose the key fields, and review the preview. Check that a duplicate key disables Import. Use a corrected CSV to apply a change, then test Undo and Redo.
3. Filter a view to one office, download its CSV, and check that the other office is absent and currency columns still have their own values. Save the `.records` project, close it, and reopen it from My files in a fresh sign-in. Check the view, linked record, and attachment.
4. Repeat a small edit and save as Anon. Reopen the temporary project in the same guest session. Start a fresh guest session and verify the temporary and signed-in projects are absent.

### Document exchange preview

In an enrolled WebOS account, attach the CSV, TSV, PDF or evidence images to a record, save the project and open **Document exchange**. Enter the recipient’s WebOS account ID and a title. Use **Choose saved originals**, select the attachments and choose **Offer documents**. The recipient checks the names under their own login and chooses **Accept documents**. Use the import button beside a CSV or TSV to open the normal Records preview, choose the destination table and key fields, and save. Download any original to check its bytes. **Acknowledge with saved project** confirms the recipient’s saved revision. Both accounts can open **Delivery receipt** to check the source digests and the acknowledged project. Existing Files exchanges remain available when working from a saved My Files project.

The ksu.codes preview was exercised in English with three separately signed-in fictional businesses. A contractor issued a $180 repair invoice. The intended landlord accepted the CSV, PDF and photograph, imported the CSV twice and retained one bill row. A second landlord with the same work-order number was denied the delivery. A fourth, unenrolled account was denied the launcher and the signed exchange command. The live PostgreSQL rows and file digests matched the browser receipt. Personal Files, addressed copies and acknowledgements are covered by this replay. The physical-device replay is pending. [App revision](https://github.com/CC-David-CC/records/commit/a8475a9d0572e4c2f3f0a57e354710272c7f0d22) · [Shared Files revision](https://github.com/CC-David-CC/storage/commit/f35eb10c4a0834f5e44835873e5403dc42bcadc8)

### Team projects preview

1. As an enrolled manager, open a saved project, select **Team projects**, choose the business and enter the worker’s WebOS account ID. For a new worker, first choose **Add worker to business**. Select **Read and keep a copy** or **Edit and submit changes**, then **Share saved project**. The copied base includes its attachments.
2. As the worker, open Records and select **Team projects**. Enter a working copy name and choose **Save working copy**. Choose that copy through **Open** inside Records to edit and save. With a read grant, the edit stays in your own copy. An edit grant enables **Submit saved changes**. The confirmation identifies the newly accepted shared revision. An assignment made from an existing My Files project still creates a My Files working copy.
3. If the manager has changed the project, your submission keeps your saved draft intact. Save a fresh working copy under a different name, compare the two, and apply the changes you want to submit to the fresh copy. A manager can use **Revoke project access** to end access to that project. The worker keeps previously delivered copies.

In the English ksu.codes replay, the manager and worker opened their own files after a gateway restart. The manager retained the next inspection date. The worker retained their unsent request for a photo and a separate copy of the manager’s update. The worker’s work-order permission in Property Management survived revocation of the Records grant. An independent PostgreSQL restore reproduced the seven file revisions across those three files. Narrow-screen Chromium covered the worker controls. Physical-device results are pending. [Deployed Records source](https://github.com/CC-David-CC/records/commit/0fcb5f7983091660787074663929cf0f1ad19d03) · [Shared working-copy implementation](https://github.com/CC-David-CC/storage/commit/647199361184a935279329f4aab7f61c045262de)
