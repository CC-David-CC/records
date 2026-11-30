# Records for WebOS

Create connected tables, import CSV data, and link records across tables. Open **Office → Records** to work on a base. Attach documents directly to records and switch views to organize the same data.

Save a `.records` project in **My files** and reopen the base from Files. The project contains its schema, records, views, and attachments. The editor runs in the browser. Signed-in saves use WebOS Files and PostgreSQL.

On ksu.codes, Records is available to designated preview accounts. In **Document exchange**, send selected documents to another enrolled account. The recipient accepts copies into their own My files and can acknowledge the saved project they reviewed. Physical-phone qualification is pending. [WebOS release](https://github.com/CC-David-CC/WebOS/commit/985bfe40ff9ef026f2799c1a12e530c5f4e88888)

With Node 24.22.3, run `npm ci`, `npm test -- --maxWorkers=2`, and `npm run build` from a clean checkout. The JavaScript editor mounts in the WebOS Desktop document host. [Integration and review notes](WEBOS.md)

[Original HeyPuter source revision](https://github.com/HeyPuter/everything/tree/4942b165249ac1bec4109063cee242824877309e/src/records) · [MIT license](LICENSE) · [Third-party notices](public/legal)
