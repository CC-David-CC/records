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
  const originals=files[0]?.key !== undefined;
  const key = JSON.stringify([originals ? 'records.offer-originals/1' : 'records.offer/1',owner,recipient,label,revision,
    originals ? files.map(f=>f.key) : files.map(f=>[f.path,f.revision])]);
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(key)));
  digest[6] = (digest[6]&15)|128;
  digest[8] = (digest[8]&63)|128;
  const hex = Array.from(digest.slice(0,16), b=>b.toString(16).padStart(2,'0')).join('');
  return [hex.slice(0,8),hex.slice(8,12),hex.slice(12,16),hex.slice(16,20),hex.slice(20)].join('-');
}

export async function saveOriginalCopy(files, path, bytes, digest, signal) {
  let receipt;
  try {
    receipt=await files.write(path,bytes,null,{signal});
  } catch (error) {
    if (error.status!==409) throw error;
    // A previous attempt or another window may already have saved this copy.
    const existing=await files.version(path,{signal});
    if (existing.sha256!==digest) throw Error('A different file has that name. Choose another folder.');
    return;
  }
  if (receipt.sha256!==digest) throw Error('Files could not confirm the original. Check the saved copy.');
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
    if ((!state.path && !state.project) || !state.acceptedRevision || state.dirty) throw Error('Save your current Records project first.');
    return {...(state.project ? {project:state.project} : {path:state.path}),revision:state.acceptedRevision};
  }
  async function readOriginal(delivery,file,position) {
    const received=await request('read-project-original',{offer:delivery.id,manifestSHA256:delivery.manifestSHA256,position});
    if (received.name!==file.name || received.sha256!==file.sha256 || typeof received.data!=='string' ||
        received.data.length!==4*Math.ceil(file.size/3)) throw Error('The original differs from the accepted delivery.');
    const bytes=Uint8Array.from(atob(received.data),char=>char.charCodeAt(0));
    const hash=new Uint8Array(await crypto.subtle.digest('SHA-256',bytes));
    const checksum=Array.from(hash,b=>b.toString(16).padStart(2,'0')).join('');
    current();
    if (bytes.byteLength!==file.size || checksum!==file.sha256) throw Error('The original differs from the accepted delivery.');
    return bytes;
  }
  function open() {
    if (studio.element.querySelector('.records-exchange')) return;
    const panel=node('dialog');
    panel.className='records-exchange';
    panel.setAttribute('aria-label','Document exchange');
    panel.style.cssText='width:min(40rem,90vw);max-height:85dvh;overflow:auto;overflow-wrap:anywhere';
    const status=node('p'), body=node('section'), list=node('section'), selected=node('ul'), options=node('section');
    status.setAttribute('role','status');
    const recipient=node('input'), title=node('input');
    recipient.placeholder='user:…'; title.maxLength=160;
    const files=[];
    const catalog=!studio.inspect().path;
    let busy=false, closed=false, after=null, selectedRevision;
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
    function end(restoreFocus=true) {
      closed=true;panel.remove();
      if (restoreFocus!==false) launch.focus();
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
        const line=node('li',(f.name ?? f.path)+' ');
        line.append(button('Remove',()=>{files.splice(files.indexOf(f),1);renderSelection();}));
        selected.append(line);
      }
    }
    async function chooseOriginals(afterKey=null) {
      const project=saved();
      if (!project.project) throw Error('Open a saved Records project.');
      const result=await request('project-originals',{...project,after:afterKey});
      if (!afterKey) options.replaceChildren();
      else options.querySelector('[data-original-more]')?.remove();
      if (selectedRevision && selectedRevision!==project.revision) {
        files.length=0;
        renderSelection();
      }
      selectedRevision=project.revision;
      if (!result.originals.length && !afterKey) options.append(node('p','Attach a document, image or saved Accounting, Inventory or Point of Sale project, then save it.'));
      for (const original of result.originals) options.append(button('Select '+original.name,()=>run(async()=>{
        if (files.length===16) throw Error('A delivery can contain up to sixteen originals.');
        if (files.some(f=>f.key===original.key)) return;
        if (files.some(f=>f.name===original.name)) throw Error('Choose originals with distinct names.');
        files.push(original);
        renderSelection();
      })));
      if (result.after) {
        const more=button('More originals',()=>run(()=>chooseOriginals(result.after)));
        more.dataset.originalMore='';
        options.append(more);
      }
    }
    async function add() {
      if (files.length===16) throw Error('A delivery can contain up to sixteen files.');
      const picked=await pick({extensions:['.csv','.tsv','.txt','.pdf','.png','.jpg','.jpeg','.webp',
        '.accountingbook','.stockroom','.posregister']});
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
      if (catalog && selectedRevision!==project.revision) throw Error('Choose originals from the current saved revision.');
      await request(catalog ? 'offer-project-originals' : 'offer-documents',
        {requestId,recipient:address,label,...project,...(catalog ? {originals:files.map(f=>f.key)} : {files})});
      files.length=0;renderSelection();options.replaceChildren();title.value='';await refresh();
      status.textContent='Documents offered. The recipient can now accept a copy.';
    }
    function show(d) {
      const incoming=d.recipient===context.owner;
      const card=node('article');
      card.dataset.offer=d.id;
      const state=d.confirmedAt ? 'Acknowledged' : d.acceptedAt ? 'Accepted' : 'Offered';
      card.append(node('h3',d.label),node('p',state+' · '+(incoming?'From '+d.sender:'To '+d.recipient)));
      const offered=node('ul');
      for (const [index,f] of d.files.entries()) {
        const row=node('li',f.name+' ('+f.size+' bytes) ');
        if (incoming && d.acceptedAt && f.attachmentKey) {
          row.append(button('Save '+f.name+' to My files',()=>run(async()=>{
            const folder=await pick({foldersOnly:true});
            if (!folder) return;
            current();
            const path=(folder==='/' ? '' : folder.replace(/^\//,'')+'/')+f.name;
            const data=await readOriginal(d,f,index+1);
            await saveOriginalCopy(context.files,path,data,f.sha256,signal);
            current();
            status.textContent='Saved /'+path+' in My files.';
          })));
          row.append(button('Download '+f.name,()=>run(async()=>{
            const data=await readOriginal(d,f,index+1);
            const url=URL.createObjectURL(new Blob([data],{type:'application/octet-stream'}));
            const link=node('a');
            link.href=url;link.download=f.name;link.hidden=true;
            panel.append(link);link.click();link.remove();
            setTimeout(()=>URL.revokeObjectURL(url),60000);
            status.textContent='Downloaded '+f.name+'.';
          })));
          if (/\.(csv|tsv)$/i.test(f.name)) row.append(button('Import '+f.name,()=>run(async()=>{
            const data=await readOriginal(d,f,index+1);
            panel.close();
            try {
              await studio.importData(f.name,data);
              end(false);
            } catch (error) {
              if (!closed) panel.showModal();
              throw error;
            }
          })));
        }
        offered.append(row);
      }
      card.append(offered);
      if (incoming && !d.acceptedAt) {
        const selection={offer:d.id,manifestSHA256:d.manifestSHA256};
        if (d.files[0]?.attachmentKey) card.append(button('Accept documents',()=>run(async()=>{
          await request('accept-project-originals',selection);
          await refresh();status.textContent='Documents accepted. Import or download the originals to review them.';
        })));
        else card.append(button('Accept into My files',()=>run(async()=>{
          const picked=await pick({foldersOnly:true});
          if (!picked) return;
          await request('receive-documents',{...selection,folder:picked.replace(/^\//,'')});
          await refresh();status.textContent='Files accepted in My files. You can acknowledge them here with a saved Records project.';
        })));
      }
      if (incoming && d.acceptedAt && !d.confirmedAt) card.append(button('Acknowledge with saved project',()=>run(async()=>{
        const project=saved();
        await request(project.project ? 'acknowledge-project-documents' : 'acknowledge-documents',
          {offer:d.id,manifestSHA256:d.manifestSHA256,...project});
        await refresh();status.textContent='Your acknowledgement identifies the saved project revision.';
      })));
      const details=node('details');
      details.append(node('summary','Delivery receipt'),node('p','Delivery reference '+d.id),
        node('p','Manifest SHA-256 '+d.manifestSHA256));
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
      selected,button(catalog?'Choose saved originals':'Choose file',()=>run(catalog?chooseOriginals:add)),
      options,button('Offer documents',()=>run(send)));
    body.append(form,node('h2','Deliveries'),button('Refresh deliveries',()=>run(()=>refresh())),list,more);
    panel.append(node('h2','Document exchange'),node('p','Your account ID is '+context.owner),status,body,button('Close',end));
    studio.element.append(panel);panel.showModal();run(()=>refresh());
  }
}
