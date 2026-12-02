# PostgreSQL design for Records

The editable contract is one `.records` file with `format=records-base`, `version=1` and `doc.v=1`. The current editor emits this format through `webos/project.js`. Twelve opening projects in the Vale Homes, Branch & Bough and Hedgerow Honey story ZIPs use it. Their tables have text fields and grid views. Tests also need linked tables, select options, filtered views, comments and binary attachments to exercise the full design.

## Keys and independent facts

| Relation | Determinant and facts |
| --- | --- |
| Accepted snapshot | (Files owner subject, immutable item ID, accepted ordinal) identifies one base. A portable base ID may recur under different owners and on Save as. The Files revision supplies the digest, bytes, submitting actor and acceptance time. |
| Table | (snapshot, table ID) determines the name, primary field and next autonumber. (snapshot, position) determines the table ID for native array order. |
| Field and view | Fields and views are independent children of a table. Each has an ID and a separate ordinal unique in its table. The primary field refers to the same table. A select choice belongs to its field, with its own ID, label, color and order. |
| Row and cell | (table, row ID) determines the row’s manual sort value and metadata. The wire array position is separate from that value. (row, field) identifies a cell in that row’s table. Preserve missing, explicit null, and empty collections through reconstruction. |
| Link | The link field identifies its target table, optional inverse field and single/multiple rule. A link associates one source row with one target row. Reciprocal views share a membership fact but the two displayed orders can differ. Verify both directions and store per-side positions. Two independent link fields connecting the same tables remain distinct. |
| Selected choice and attachment | Each selected choice refers to an option of the same field. Ordered choices, linked rows, comments, edit history, and attached files are independent collections. A file can be referenced by several cells. Each attachment’s source and optional preview reference their own path. A path under the base resolves to a specific media type and exact bytes. Intern identical content in the existing Files content store. |
| View configuration | A view has independent field order, hidden fields, widths, summaries, sorts, groupings and form fields. Sort/group order belongs to that view. Preserve nested filter conjunctions and condition order, choice IDs, and optional view-only settings. A historical change record can name a field since deleted. |
| Addressed exchange | A sender signs a command for the immutable revision being offered and the intended recipient subject. The recipient explicitly accepts into its own Files under its own login. One receipt identifies which offered bytes and recipient revision were accepted. A reference such as WO-17 is business data and cannot confer access. A retry after acceptance returns the same receipt. |

## Integration and evidence

Use the existing Files admission, subject and current membership/grant checks. A recipient gets only the selected export or attachment. The sender's other rows and private notes stay in its own file. Documents that happen to have identical content still have independent ownership and project permissions. Diff the reconstructed native document against its submitted data, and verify each referenced blob by exact bytes.

The first signed test needs two landlords and a contractor with separate WebOS accounts. The contractor issues a Vale-addressed bill for WO-17. Fern also has a WO-17 and must receive a denial if it presents the Vale identifiers. Vale accepts the original export once, closes the app and signs in again. Repeat delivery after interrupting acknowledgement, and show that the same exported revision, saved receipt and one imported row survive. In a second workflow update a two-key CSV, preserve a row’s link and source attachment, reject duplicate keys and recover a stale edit into a separate file. The English story ZIPs and the existing CSV import controls supply the data. Authentication, delivery and acknowledgement must use the product interfaces.

## Attachment migration rehearsal

Migration 001 indexes the attachment files of an accepted native revision. The revision identifies its project snapshot. Within that snapshot the attachment ID and filename identify one file, its media type and the digest of its bytes. Its bytes are interned in the existing Files content store. Multiple records can reference the same file. The importer checks source sizes, MIME types, complete path membership and canonical encoding, and rebuilds the full attachment manifest from these relations. Direct runtime access to these tables and functions is closed. The Files path and session authorization must be checked by the eventual full native importer and opener.

The synthetic fixture in `tests/fixtures/linked-workshop.records` was exported by Chromium after two signed-in edits in the development desktop. It contains two linked tables, a text attachment and a 640 × 368 WebP image named `thumb.webp` with its separately generated preview. In an isolated restore with two disposable homes, install the migration as the schema owner. Run the test from the repository root with the same owner and the database connection selected through the environment.

```sh
psql -X -v ON_ERROR_STOP=1 -f server/migrations/001_attachment_files.sql
psql -X -v ON_ERROR_STOP=1 -v source_hex="$(od -An -v -tx1 tests/fixtures/linked-workshop.records | tr -d ' \n')" -f server/tests/attachment_files.psql
```

The test rolls back its seeded revisions. It checks repeated import, two owners with the same portable file and item ID, a later edition with two rows referencing the same image, and ten invalid revisions. The first private restore had zero pre-existing Files items with a `.records` suffix. Migration 001 has only run in private rehearsal. Subsequent migrations build the rest of the native project and connect personal Files.

## Native project, views and personal Files

Migration 002 stores table and row wire order independently from manual row order. Scalar cells have scoped row and field keys. A present JSON null has a cell row, an omitted field has none, and an empty link or multi-select has a cell and zero memberships. Choice selections reference options of that field. The two ends of a reciprocal relationship identify one membership and independently determine each end’s order. A one-way link references one row of its configured target table. Original files and generated previews remain distinct. A reusable attachment descriptor can appear in several cells. Comments and edit history are independent ordered lists. A historical field name may outlive its field. Scalar metadata remains on its owning entity. The importer validates the accepted UTF-8 JSON, rejects duplicate object keys and compares its entire relational reconstruction with the submitted project before commit.

Migration 003 stores widths and summaries by field, and each view’s ranked sorts, groups, hidden fields, form fields and collapsed paths separately. Each color rule owns its filter. A predicate node belongs to one filter tree and one ordered path. A leaf can have a scalar operand, an ordered list such as selected options, or a date specification. A rule for one view never adds a condition to another view. Missing, empty and null view settings reconstruct separately. The migration also converts any previously captured view and checks it against its earlier representation before removing the nested settings.

Migrations 004 and 005 connect the personal project to the existing Files writer and reader. The writer checks the verified subject and Records preview enrollment, captures facts in the transaction that accepts the revision, and requires the accepted edition for later writes. Renaming an existing file into the app format validates its current edition. Open checks the caller’s private path and current edition. The Files service role can call the scoped opener. The gateway uses the shared Files serializer to apply the original wire formatting and verifies the original SHA-256 before returning bytes.

With migrations installed in a disposable restored database, a schema owner can run the portable normalized project tests from the repository root.

```sh
python3 -B server/tests/native_cases.py | psql -X -v ON_ERROR_STOP=1
```

The WebOS qualification runner adds the 12 opening projects directly from the three business-month ZIPs and reimports the edited browser export. The synthetic four-row project has four reciprocal memberships with different order at the two ends, a one-way self reference, a historical edit for a deleted field, repeated attachment uses and all seven view types. The separate private Files role test in `server/tests/personal_files.py` covers same-digest stale writes, independent homes, app enrollment removal, wrong paths, invalid renames and recovery into a separate file. The addressed-document and live signed-in checks are described in the [WebOS integration notes](../WEBOS.md#document-exchange-preview).

## Addressed documents

Migrations 006 through 008 use Storage migration 022 for explicitly selected CSV, TSV, PDF, PNG, JPEG and WebP revisions. The sender and the recipient each keep their own Records base. The receiving account accepts copies into My files and can import a CSV into a table using its normal keyed preview. The receiver explicitly acknowledges the reviewed edition of its saved project. The receipt identifies that edition and its SHA-256. The recipient’s other rows are never part of the receipt. Opening a file, performing a keyed import or saving a copy does not send an acknowledgement. The app checks its own immutable account ID from the current Files session and displays it so the other party can address the offer.

## Team projects

Migration 009 exposes the existing native snapshot’s base ID to the shared WebOS working-copy interface. The app registers its read and edit commands. Project ownership, business membership and grants use the existing platform relations. A submitted worker revision triggers the same native validation as a personal save and must match the platform’s accepted contribution. Read-only workers may edit their personal copy. Publishing those edits into the manager’s project requires a current edit grant and the exact base and local editions. The independent app uses its own `.records` bridge, manifest and build. The opt-in Desktop toolbar and Storage implementation are provided by the WebOS parent and its Storage gitlink. [Database tests](tests/team_projects.py)

## Generated editions

Migration 010 gives the existing normalized Records facts to the shared Files codec. The codec uses the existing loader for typed fields, views and attachment references. Its reader reconstructs the full accepted base. A deferred foreign key commits the native snapshot and accepted Files revision together. Prior Files revisions retain their exact wire bytes and immutable original attachments. New revisions contain the codec identity, accepted hash and generated size. Scalar metadata checks use strict JSON traversal so independent arrays remain in their declared child relations.

Storage migration 029 also uses a registered codec when a team member submits an earlier saved working copy. The worker’s proposal remains byte-identical in their Files. The manager’s new revision preserves the proposal’s facts and records the worker as actor. A submission receipt links the exact proposal, base and resulting accepted revision. Retrying after conversion returns that accepted revision even when the earlier upload used different JSON formatting. An addressed CSV, PDF or image keeps its original bytes and still requires explicit recipient acceptance and acknowledgement.
## App projects and originals

Migration 011 stores the app project name and accepted revision through Storage’s catalog. The Records base ID identifies the native content of that project and remains stable across saves. The existing Records codec reconstructs the accepted edition from its typed relations. A direct export uses the same generated bytes and checksum.

For an addressed exchange, the source revision and attachment key identify the original and its digest. A delivery identifies its recipient and independently orders a selection of those originals. Storage migration 034 represents those dependencies separately and reuses the existing byte store. Records migration 012 projects only full attachments linked to a real record in the accepted source snapshot. A generated preview has no authority to replace its original. Acceptance belongs to the addressed delivery, and the acknowledgement identifies the recipient’s own accepted project edition. Accepting inside Records adds a receipt and creates zero My Files locations. The explicit Files copy route can still copy the actual original bytes.

Storage migration 035 uses the same shared-document key, business membership and project grants for app catalog and named Files projects. The working-copy binding identifies the worker, shared project and base ordinal. The submitted and base revision pair identifies the accepted decision. A stale submission leaves the owner and worker editions available. [Addressed exchange tests](tests/document_exchange.py) · [Working copy tests](tests/team_projects.py)

## Account retirement

Migration 014 registers Records with the shared Storage cleanup worker and tags older named Files projects using their existing snapshot and revision keys. The worker keeps the exact snapshots referenced by Exchange or an authorized Team archive. Records deletes the dependent normalized facts of unreferenced snapshots and returns their attachment digests. Storage removes the digests whose bytes have no remaining references. An unexpected reference defers the affected item and preserves its facts until a retry can safely remove it.

An addressed recipient continues to see only the selected originals. A current Team reader can recover the shared edition, and revoking membership ends that access. The tests exercise both named Files and the project catalog, including an offer accepted after the sender retires and a repeated cleanup after a foreign key is cleared. [Retirement cases](tests/document_exchange.py)
