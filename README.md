# Records for WebOS

Create connected tables, import CSV data, and link records across tables. Open **Office → Records** to work on a base. Attach documents directly to records and switch views to organize the same data.

Save a `.records` project in **My files** and reopen the base from Files. The editor runs in the browser. Signed-in saves commit the schema, records, views and attachment references to PostgreSQL. My files generates an editable `.records` document when you open or download a revision. [Storage and recovery](WEBOS.md#signed-in-storage-and-recovery)

On ksu.codes, Records is available to designated preview accounts. In **Document exchange**, send selected documents to another enrolled account. The recipient accepts copies into their own My files and can acknowledge the saved project they reviewed. In **Team projects**, a manager can share a saved base with a business member. The worker saves an editable copy in their own Files. A worker with edit permission can submit that copy back to the manager. Physical-phone qualification is pending. [Team workflow](WEBOS.md#team-projects-preview) · [Deployed WebOS release](https://github.com/CC-David-CC/WebOS/commit/9f9e562613db1128bb80086fcba8488cf0e7e8bc)

With Node 24.22.3, run `npm ci`, `npm test -- --maxWorkers=2`, and `npm run build` from a clean checkout. The JavaScript editor mounts in the WebOS Desktop document host. [Integration and review notes](WEBOS.md)

[Original HeyPuter source revision](https://github.com/HeyPuter/everything/tree/4942b165249ac1bec4109063cee242824877309e/src/records) · [MIT license](LICENSE) · [Third-party notices](public/legal)
