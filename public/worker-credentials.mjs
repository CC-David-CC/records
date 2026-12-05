const title = 'Worker credentials';
const MAX_PDF_BYTES = 4 * 1024 * 1024;

function node(tag, text) {
  const element = document.createElement(tag);
  if (text != null) element.textContent = text;
  return element;
}

function field(label, input) {
  const element = node('label',label);
  element.className = 'staff-field';
  element.append(input);
  return element;
}

function control(type, maxLength) {
  const input = node(type === 'textarea' ? 'textarea' : 'input');
  if (type !== 'textarea') input.type = type;
  if (maxLength) input.maxLength = maxLength;
  input.required = true;
  return input;
}

function select(rows, label) {
  const element = node('select');
  element.required = true;
  element.add(new Option('Choose an option',''));
  rows.forEach((row,index) => element.add(new Option(label(row),String(index))));
  if (rows.length === 1) element.selectedIndex = 1;
  return element;
}

const filename = path => path.split('/').at(-1);
const hex = bytes => Array.from(bytes,byte => byte.toString(16).padStart(2,'0')).join('');

export function installWorkerCredentials(studio, context, signal, host) {
  const launch = node('button',title);
  launch.type = 'button';
  studio.element.querySelector('.binary-studio-tools').append(launch);
  launch.addEventListener('click',open,{signal});

  function open() {
    if (!context.valid() || signal.aborted || studio.element.querySelector('dialog[open]')) return;
    const dialog = node('dialog'), header = node('header'), top = node('div');
    const status = node('p'), close = node('button','Close'), body = node('section');
    status.setAttribute('role','status');
    dialog.className = 'binary-studio-staff';
    dialog.setAttribute('aria-label',title);
    close.type = 'button';
    const end = () => dialog.close();
    close.onclick = end;
    top.append(node('h2',title),close);
    header.append(top,status);
    dialog.append(header,body);
    studio.element.append(dialog);
    dialog.showModal();
    signal.addEventListener('abort',end,{once:true});
    dialog.addEventListener('close',() => {
      signal.removeEventListener('abort',end);
      dialog.remove();
      if (!signal.aborted) launch.focus();
    },{once:true});

    const requestKeys = new Map();
    const verified = new Set();
    let scopes;

    function current() {
      if (!dialog.open || signal.aborted || !context.valid()) throw new DOMException('Credentials closed.','AbortError');
    }
    async function request(resource, operation, fields = {}) {
      current();
      const result = await context.files.request(operation,{resource,...fields});
      current();
      return result;
    }
    function call(operation, fields) {
      return request('records','credential-' + operation,fields);
    }
    function target(operation, fields) {
      const key = JSON.stringify([operation,fields]);
      if (!requestKeys.has(key)) requestKeys.set(key,crypto.randomUUID());
      return requestKeys.get(key);
    }
    async function run(task) {
      if (body.inert || !dialog.open) return;
      status.textContent = '';
      body.inert = true;
      try { status.textContent = (await task()) ?? ''; }
      catch (error) {
        if (dialog.open && error.name !== 'AbortError') status.textContent = error.message;
      } finally { body.inert = false; }
    }
    function button(label, action) {
      const element = node('button',label);
      element.type = 'button';
      element.onclick = () => run(action);
      return element;
    }
    function form(label, controls, action) {
      const element = node('form');
      const submit = node('button',label);
      submit.type = 'submit';
      element.append(...controls,submit);
      element.onsubmit = event => { event.preventDefault(); void run(action); };
      return element;
    }
    function back() {
      return button('All credentials',() => directory());
    }

    async function directory(after = null) {
      const page = await call('list',{after});
      if (!after) scopes = page.scopes;
      body.replaceChildren(after ? back() : node('h3','Credential history'));
      if (scopes.length) body.append(button('Submit credential',() => submission()));
      if (!page.terms.length) body.append(node('p','No credential submissions.'));
      for (const row of page.terms) {
        const card = node('article');
        const state = row.approved === true ? 'Approved' : row.approved === false ? 'Rejected' : 'Awaiting review';
        card.append(node('h4',row.kind),node('p',row.name + ' · ' + row.businessName + ' · ' + row.scopeName),
          node('p',row.issued + ' to ' + row.expires + ' · ' + state),
          button('Open credential',() => details(row)));
        body.append(card);
      }
      if (page.next) body.append(button('Older credentials',() => directory(page.next)));
    }

    function submission(prior = null) {
      const site = select(scopes,item => item.businessName + ' · ' + item.scopeName);
      const kind = control('text',80), issuer = control('text',120);
      const issued = control('date'), expires = control('date'), upload = control('file');
      upload.accept = 'application/pdf,.pdf';
      upload.required = false;
      let fromFiles = null;
      const selected = node('p');
      if (prior) {
        site.value = String(scopes.findIndex(scope => scope.business === prior.business && scope.scope === prior.scope));
        site.disabled = true;
        kind.value = prior.kind;
        kind.readOnly = true;
        issuer.value = prior.issuer;
      }
      upload.addEventListener('change',() => {
        if (upload.files.length) {
          fromFiles = null;
          selected.textContent = upload.files[0].name;
        }
      });
      async function pick() {
        const chosen = await host.storage.pickWorkspaceFile({extensions:['.pdf'],signal});
        current();
        if (!chosen) return;
        const path = chosen.replace(/^\//,'');
        const file = await context.files.version(path,{signal});
        current();
        upload.value = '';
        fromFiles = {path,proof:file.acceptedRevision};
        selected.textContent = filename(path);
      }
      body.replaceChildren(back(),node('h3',prior ? 'Submit a renewal' : 'Submit a credential'));
      if (prior) body.append(node('p','Prior term · ' + prior.issued + ' to ' + prior.expires));
      body.append(form(prior ? 'Send renewal for review' : 'Send credential for review',[
        field('Business and scope',site),field('Credential type',kind),field('Issuing organization',issuer),
        field('Issue date',issued),field('Expiry date',expires),field('Credential PDF',upload),
        button('Choose PDF from My files',pick),selected],async () => {
        const location = scopes[site.value];
        if (!location) throw Error('Choose a business and scope.');
        if (issued.value > expires.value) throw Error('Expiry must be on or after the issue date.');
        const data = {business:location.business,scope:location.scope,kind:kind.value.trim().toLowerCase(),issuer:issuer.value.trim(),
          issued:issued.value,expires:expires.value,prior:prior?.id ?? null};
        const original = fromFiles ?? await uploadOriginal(upload.files[0]);
        if (!original.proof) throw Error('Files did not confirm the PDF revision.');
        const fields = {...data,...original};
        const row = await call('submit',{...fields,target:target('submit',fields)});
        await details(row);
        return 'Credential sent to the appointed reviewer.';
      }));
    }

    async function uploadOriginal(file) {
      if (!file || !/\.pdf$/i.test(file.name) || !file.size || file.size > MAX_PDF_BYTES) throw Error('Choose a PDF up to 4 MiB.');
      const bytes = new Uint8Array(await file.arrayBuffer());
      const digest = hex(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes)));
      current();
      const path = 'Documents/Credential ' + target('upload',{digest}) + '.pdf';
      let receipt;
      try { receipt = await context.files.write(path,bytes,null,{signal}); }
      catch (error) {
        current();
        receipt = await context.files.version(path,{signal}).catch(() => null);
        if (receipt?.sha256 !== digest) throw error;
      }
      current();
      if (receipt.sha256 !== digest || !receipt.acceptedRevision) throw Error('Files could not verify the PDF.');
      return {path,proof:receipt.acceptedRevision};
    }

    async function original(row) {
      const copy = await call('original',{credential:row.id});
      const bytes = Uint8Array.from(atob(copy.data),character => character.charCodeAt(0));
      const digest = hex(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes)));
      current();
      if (digest !== row.sha256 || copy.sha256 !== digest) throw Error('The PDF differs from the submitted original.');
      verified.add(row.id);
      const url = URL.createObjectURL(new Blob([bytes],{type:'application/pdf'}));
      const link = node('a');
      link.href = url;
      link.download = copy.name;
      dialog.append(link);
      link.click();
      link.remove();
      setTimeout(() => URL.revokeObjectURL(url),3000);
      return 'Original PDF verified and downloaded.';
    }

    async function contracts() {
      const books = [];
      let after = null;
      do {
        const page = await request('contracts','project-list',{after});
        books.push(...page.projects);
        after = page.next;
      } while (after);
      return books;
    }

    async function details(row) {
      body.replaceChildren(back(),node('h3',row.kind),node('p',row.name + ' · ' + row.businessName + ' · ' + row.scopeName),
        node('p','Issued by ' + row.issuer),node('p','Issue date ' + row.issued),node('p','Expiry date ' + row.expires),
        button('Download original PDF',() => original(row)));
      if (row.prior) body.append(node('p','Renews a prior approved term.'));
      if (row.approved !== null) {
        body.append(node('p',(row.approved ? 'Approved by ' : 'Rejected by ') + row.reviewer),node('p',row.note));
        if (row.agreement) body.append(node('p','Vendor agreement ' + row.agreement + ' · ' + row.agreementRevision));
      } else body.append(node('p','Awaiting review'));
      if (row.mine && row.approved && scopes.some(scope => scope.business === row.business && scope.scope === row.scope)) {
        body.append(button('Renew this credential',() => submission(row)));
      }
      if (!row.review || row.approved !== null) return;
      const note = control('textarea',500);
      const outcome = select([{value:true,label:'Approve'},{value:false,label:'Reject'}],option => option.label);
      let selected = null;
      const agreement = node('div');
      const actions = [field('Decision',outcome),field('Review note',note)];
      if (row.requiresAgreement) actions.push(button('Choose vendor agreement',async () => {
        const books = await contracts();
        if (!books.length) throw Error('Save the vendor agreement in Contracts first.');
        const choice = select(books,book => book.title);
        agreement.replaceChildren(field('Saved Contracts project',choice),button('Find active agreements',async () => {
          const book = books[choice.value];
          if (!book) throw Error('Choose a Contracts project.');
          const rows = await call('contracts',{credential:row.id,book:book.id,bookRevision:book.acceptedRevision});
          selected = null;
          if (!rows.length) {
            agreement.append(node('p','No active vendor agreements overlap these dates.'));
            return;
          }
          const item = select(rows,record => [record.title,record.contact,record.starts,record.ends].filter(Boolean).join(' · '));
          agreement.replaceChildren(field('Active vendor agreement',item),button('Use agreement',() => {
            const record = rows[item.value];
            if (!record) throw Error('Choose an active vendor agreement.');
            selected = {book:book.id,bookRevision:book.acceptedRevision,agreement:record.id};
            agreement.replaceChildren(node('p','Vendor agreement · ' + record.title));
          }));
        }));
      }),agreement);
      body.append(form('Sign decision',actions,async () => {
        if (!verified.has(row.id)) throw Error('Download the submitted PDF before signing.');
        const approved = outcome.value === '0';
        if (approved && row.requiresAgreement && !selected) throw Error('Choose the vendor agreement before approving.');
        const fields = {credential:row.id,proof:row.proof,approved,note:note.value.trim(),
          ...(approved && selected ? selected : {book:null,bookRevision:null,agreement:null})};
        const saved = await call('decide',{...fields,target:target('decide',fields)});
        await details(saved);
        return 'Credential decision signed.';
      }));
    }

    void run(directory);
  }
}
