import {afterEach,expect,test,vi} from 'vitest';
import {webcrypto} from 'node:crypto';
import {installExchange,offerRequestId,saveOriginalCopy} from '../webos/document-exchange.mjs';

afterEach(()=>vi.unstubAllGlobals());

test('saving an accepted original creates a file and recovers an identical copy after a retry',async()=>{
  const bytes=new Uint8Array([37,80,68,70]),digest='ab'.repeat(32);
  const signal=new AbortController().signal;
  const conflict=Object.assign(new Error('File exists'),{status:409});
  const files={
    write:vi.fn().mockResolvedValueOnce({sha256:digest}).mockRejectedValue(conflict),
    version:vi.fn().mockResolvedValueOnce({sha256:digest}).mockResolvedValueOnce({sha256:'cd'.repeat(32)}),
  };
  const save=()=>saveOriginalCopy(files,'Documents/Repair.pdf',bytes,digest,signal);
  await save();
  await save();
  await expect(save()).rejects.toThrow('A different file has that name');
  expect(files.write.mock.calls).toEqual(Array(3).fill(['Documents/Repair.pdf',bytes,null,{signal}]));
  expect(files.version).toHaveBeenCalledTimes(2);
});

test('a fresh window repeats an identical offer, while a changed revision or recipient identifies a new offer',async()=>{
  vi.stubGlobal('crypto',webcrypto);
  const issue=(to,rev,files)=>offerRequestId('sender',to,'Invoice',rev,files);
  const files=[{path:'Bills/May.csv',revision:'first.2'},{path:'Scan.pdf',revision:'second.1'}];
  const id=await issue('recipient','book.7',files);
  expect(await issue('recipient','book.7',structuredClone(files))).toBe(id);
  expect(await issue('different recipient','book.7',files)).not.toBe(id);
  expect(await issue('recipient','book.8',files)).not.toBe(id);
  expect(await issue('recipient','book.7',[{...files[0],revision:'first.3'},files[1]])).not.toBe(id);
});

test('the exchange appears only after the signed Files capability succeeds in the current session',async()=>{
  const element=document.createElement('section');
  element.innerHTML='<div class="binary-studio-tools"></div>';
  const controller=new AbortController();
  const request=vi.fn().mockRejectedValueOnce(Object.assign(new Error('Unavailable'),{status:403}))
    .mockResolvedValue({deliveries:[],after:null});
  const context={valid:()=>true,files:{request}};
  await expect(installExchange({element},{},context,controller.signal)).rejects.toMatchObject({status:403});
  expect(element.querySelector('button')).toBeNull();
  await installExchange({element},{},context,controller.signal);
  expect(element.querySelector('button').textContent).toBe('Document exchange');
  controller.abort();
  await expect(installExchange({element},{},context,controller.signal)).rejects.toMatchObject({name:'AbortError'});
  expect(request).toHaveBeenCalledTimes(2);
});
