function node(tag, text) {
  const result = document.createElement(tag);
  if (text !== undefined) result.textContent = text;
  return result;
}

function button(label, action) {
  const control = node('button',label);
  control.type = 'button';
  control.onclick = action;
  return control;
}

function labeled(label, input) {
  const element = node('label', label+' ');
  element.append(input);
  return element;
}

// The same signed-in sender can repeat an interrupted offer after reopening
// the app. The selected file revisions and recipient define that action.
export async function offerRequestId(owner, recipient, label, revision, files) {
  const key = JSON.stringify(['records.offer/1',owner,recipient,label,revision,files.map(f=>[f.path,f.revision])]);
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(key)));
  digest[6] = (digest[6]&15)|128;
  digest[8] = (digest[8]&63)|128;
  const hex = Array.from(digest.slice(0,16), b=>b.toString(16).padStart(2,'0')).join('');
  return [hex.slice(0,8),hex.slice(8,12),hex.slice(12,16),hex.slice(16,20),hex.slice(20)].join('-');
}

export async function installExchange(studio, host, context, signal) {
  function current() {
    if (signal.aborted || !context.valid()) throw new DOMException('This account session ended.','AbortError');
  }
  async function request(operation, fields={}) {
    current();
    const result=await context.files.request(operation,{resource:'records',...fields});
    current();
    return result;
  }
  await request('deliveries',{after:null});
  const launch=button('Document exchange',open);
  studio.element.querySelector('.binary-studio-tools').append(launch);
  function saved() {
    const state=studio.inspect();
    if (!state.path || !state.acceptedRevision || state.dirty) throw Error('Save your current Records project first.');
    return {path:state.path,revision:state.acceptedRevision};
  }
  function open() {
    if (studio.element.querySelector('.records-exchange')) return;
    const panel=node('dialog');
    panel.className='records-exchange';
    panel.setAttribute('aria-label','Document exchange');
    panel.style.cssText='width:min(40rem,90vw);max-height:85dvh;overflow:auto;overflow-wrap:anywhere';
    const status=node('p'), body=node('section'), list=node('section'), selected=node('ul');
    status.setAttribute('role','status');
    const recipient=node('input'), title=node('input');
    recipient.placeholder='user:…'; title.maxLength=160;
    const files=[];
    let busy=false, closed=false, after=null;
    async function run(action) {
      if (busy || closed) return;
      busy=true; body.inert=true;
      status.textContent='';
      try {current(); await action();}
      catch (error) {
        if (!closed && error.name!=='AbortError') {
          status.textContent=error.status===409 ? 'The revision changed or a destination name is in use. Refresh the delivery and choose an empty destination if needed.'
            : error.message || 'The operation failed. Refresh to check its receipt.';
        }
      } finally {busy=false;body.inert=false;}
    }
    function end() {
      closed=true;panel.remove();launch.focus();
      signal.removeEventListener('abort',end);
    }
    panel.addEventListener('cancel',event=>{event.preventDefault();end();});
    signal.addEventListener('abort',end,{once:true});
    async function pick(options) {
      // Let the Desktop picker own focus while the app dialog is hidden.
      panel.close();
      try {return await host.storage.pickWorkspaceFile({...options,signal});}
      finally {if (!closed && panel.isConnected) panel.showModal();}
    }
    function renderSelection() {
      selected.replaceChildren();
      for (const f of files) {
        const line=node('li',f.path+' ');
        line.append(button('Remove',()=>{files.splice(files.indexOf(f),1);renderSelection();}));
        selected.append(line);
      }
    }
    async function add() {
      if (files.length===16) throw Error('A delivery can contain up to sixteen files.');
      const picked=await pick({extensions:['.csv','.tsv','.pdf','.png','.jpg','.jpeg','.webp']});
      if (!picked) return;
      const path=picked.replace(/^\//,'');
      if (files.some(f=>f.path===path)) return;
      if (files.some(f=>f.path.split('/').at(-1)===path.split('/').at(-1))) throw Error('Choose files with distinct names.');
      const version=await context.files.version(path,{signal});
      current();
      if (!version.acceptedRevision) throw Error('Choose a saved account file.');
      files.push({path,revision:version.acceptedRevision});
      renderSelection();
    }
    async function send() {
      const project=saved(), address=recipient.value.trim(), label=title.value.trim();
      if (!files.length || !label || !/^user:[a-f0-9-]{36}$/.test(address)) throw Error('Enter the recipient account ID and title, then choose documents.');
      const requestId=await offerRequestId(context.owner,address,label,project.revision,files);
      await request('offer-documents',{requestId,recipient:address,label,...project,files});
      files.length=0;renderSelection();title.value='';await refresh();
      status.textContent='Documents offered. The recipient can now accept a copy.';
    }
    function show(d) {
      const incoming=d.recipient===context.owner;
      const card=node('article');
      card.dataset.offer=d.id;
      const state=d.confirmedAt ? 'Acknowledged' : d.acceptedAt ? 'Accepted' : 'Offered';
      card.append(node('h3',d.label),node('p',state+' · '+(incoming?'From '+d.sender:'To '+d.recipient)));
      const offered=node('ul');
      for (const f of d.files) offered.append(node('li',f.name+' ('+f.size+' bytes)'));
      card.append(offered);
      if (incoming && !d.acceptedAt) card.append(button('Accept into My files',()=>run(async()=>{
        const picked=await pick({foldersOnly:true});
        if (!picked) return;
        await request('receive-documents',{offer:d.id,manifestSHA256:d.manifestSHA256,folder:picked.replace(/^\//,'')});
        await refresh();status.textContent='Files accepted. Import the CSV or TSV in Records, save your project, then acknowledge it here.';
      })));
      if (incoming && d.acceptedAt && !d.confirmedAt) card.append(button('Acknowledge with saved project',()=>run(async()=>{
        await request('acknowledge-documents',{offer:d.id,manifestSHA256:d.manifestSHA256,...saved()});
        await refresh();status.textContent='Your acknowledgement identifies the saved project revision.';
      })));
      const details=node('details');
      details.append(node('summary','Delivery receipt'),node('p','Manifest SHA-256 '+d.manifestSHA256));
      for (const f of d.files) details.append(node('p',f.name+' · offered '+f.sourceRevision+' · SHA-256 '+f.sha256));
      for (const f of d.acceptedFiles) details.append(node('p',f.name+' · accepted '+f.acceptedRevision));
      if (d.confirmedAt) details.append(node('p','Acknowledged '+d.confirmedAt+' · project '+d.reviewRevision+' · SHA-256 '+d.reviewSHA256));
      card.append(details);list.append(card);
    }
    const more=button('More deliveries',()=>run(()=>refresh(true)));
    async function refresh(append=false) {
      const result=await request('deliveries',{after:append?after:null});
      if (closed) return;
      if (!append) list.replaceChildren();
      result.deliveries.forEach(show);
      if (!list.children.length) list.append(node('p','No deliveries yet.'));
      after=result.after;more.hidden=!after;
    }
    const form=node('fieldset');
    form.append(node('legend','Offer documents'),labeled('Recipient account ID',recipient),labeled('Delivery title',title),
      selected,button('Choose file',()=>run(add)),button('Offer documents',()=>run(send)));
    body.append(form,node('h2','Deliveries'),button('Refresh deliveries',()=>run(()=>refresh())),list,more);
    panel.append(node('h2','Document exchange'),node('p','Your account ID is '+context.owner),status,body,button('Close',end));
    studio.element.append(panel);panel.showModal();run(()=>refresh());
  }
}
