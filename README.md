# Records for WebOS

Create connected tables, import CSV data, and link records across tables. Open **Management → Records & Reporting → Records** to work on a base. Attach documents directly to records and switch views to organize the same data.

Sign in and use **New**, **Open** and **Save** inside Records. Saves commit the schema, records, views and attachment references to PostgreSQL. **Download** exports an editable `.records` backup. **Import Records backup** opens that format, and **Open from My files** opens an existing workspace file. [Storage and recovery](WEBOS.md#signed-in-storage-and-recovery)

On ksu.codes, Records is available to designated preview accounts. In **Document exchange**, send selected originals from a saved project to an enrolled account. The recipient can accept the offer, import a CSV, download other originals and acknowledge their reviewed project. In **Team projects**, an assigned worker can open their working copy from Records. An edit grant lets them submit the saved change to the manager. [Exchange workflow](WEBOS.md#document-exchange-preview) · [Team workflow](WEBOS.md#team-projects-preview)

## Try a spreadsheet in Records

Choose **Import** to review a CSV or TSV from My files. Check the columns
and sample rows. Choose a new table or select an existing one and decide
whether to add rows or match by a key. Only **Import** inside the preview
applies the rows. Cancel leaves the base unchanged. An empty file now
explains why there is nothing to import. Finish or cancel the review before
saving or transferring files.

In a narrow window, **More** reveals backups, file tools, team projects and
available business tools. Press Escape in the expanded toolbar to collapse
it. If a save reports a newer revision, use **Save as** with a different name
to keep a separate copy. Open both projects to check the result.

## Browser coverage on December 13, 2026

| Chromium 141 renderer | CSS viewport widths | Rehearsal result |
| --- | --- | --- |
| Intel UHD Graphics 620 via Mesa | 390 and 1366 | Passed |
| SwiftShader software rendering | 390, 820 and 1366 | Passed |

The packaged launcher and native editor handled invalid input, cancellation,
CSV creation, edits, search, reopening, TSV append and recovery from a save
conflict in all five runs. The 390-pixel toolbar shrank from 292 to 52 pixels
high, leaving both sample rows visible. The editor worked in software for
these tasks. The test measured Chromium's WebGL renderer. It did not measure
acceleration of individual canvas operations.

The desktop prompts and project service ran in memory with a simulated
signed-in account. Touch was emulated and cell editing used a keyboard.
Some preview controls are smaller than 44 CSS pixels. Physical phone use,
assistive technology, live project persistence, concurrent users and
delegated commands still need independent testing.

With Node 24.22.3, run `npm ci`, `npm test -- --maxWorkers=2`, and `npm run build` from a clean checkout. The JavaScript editor mounts in the WebOS Desktop document host. [Integration and review notes](WEBOS.md)

[Original HeyPuter source revision](https://github.com/HeyPuter/everything/tree/4942b165249ac1bec4109063cee242824877309e/src/records) · [MIT license](LICENSE) · [Third-party notices](public/legal)
