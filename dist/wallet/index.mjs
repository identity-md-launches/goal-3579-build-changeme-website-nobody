import {
  CHAIN_ID, CHAIN_ID_HEX, IMD_ADDRESS, ACTION_OPEN, ZERO_HASH, MAX_PROOF_BYTES, TIMEOUT_SECONDS,
  assertHex, normalizeAddress, parseQuantity, toQuantity, parseBlock, verifyDeployment,
  encodeCall, decodeResult, decodeLog, hashJson, keccak256, bytesToHex, deepFreeze,
  validateMessage, retryParentBytes, hasSubmitted, actionFor, quoteAction, roundState, recoveryState,
} from '../core/index.mjs';
import { createReader } from '../chain/index.mjs';
import { discoverProviders } from './discovery.mjs';
export { discoverProviders };

const emptyAccount = () => ({status:'disconnected', address:null, chainId:null, balance:null, allowance:null, block:null, error:null});
const emptyAction = () => ({status:'idle', kind:null, quote:null, approvalHash:null, transactionHash:null, error:null});
const json = value => JSON.parse(JSON.stringify(value, (_, v) => typeof v === 'bigint' ? v.toString() : v));
const digest = value => hashJson(json(value));
const fault = (code, message) => Object.assign(new Error(message), {walletCode:code});
const stale = () => fault('stale', 'The reviewed state changed. Refresh and review again.');
const notice = e => e?.code === 4001 ? {code:'rejected', message:'Wallet request rejected.'} :
  e?.walletCode ? {code:e.walletCode, message:e.message} : {code:'wallet-error', message:'Wallet or chain request failed. Check the wallet and refresh.'};
const check = (ok, code, message) => { if (!ok) throw fault(code, message); };
const wire = m => ({...m, chainId:Number(m.chainId), inceptionBlock:String(m.inceptionBlock)});
const txFor = q => ({from:q.account, to:q.to, data:q.calldata, value:'0x0'});
const approvalFor = (q, amount) => ({from:q.account, to:IMD_ADDRESS, data:encodeCall('imd','approve(address,uint256)',[q.address,amount]), value:'0x0'});
function cleanIntent(i) {
  if (i?.kind === 'add') {
    check(validateMessage(i.message).valid && typeof i.push === 'boolean','invalid-message','Invalid message or push flag.');
    return {kind:'add', message:i.message, push:i.push};
  }
  if (i?.kind === 'retry') { retryParentBytes(i.parent); return {kind:'retry',parent:i.parent ?? ''}; }
  check(['skip','recoverProof','save','markTimedOut','clearAllowance'].includes(i?.kind),'invalid-action','Unknown action.');
  return {kind:i.kind};
}

// provider is an explicitly selected EIP-1193 instance (including a caller-supplied
// mobile/Coinbase connector). No SDK, external script, signing or implicit connection.
export function createWallet({reader, proofClient, deployment, getState, onState = () => {}, provider,
  target = globalThis.window, receiptInterval = 1500, receiptAttempts = 120} = {}) {
  const discovery = discoverProviders(target);
  let selected = provider, active = null, account = emptyAccount(), action = emptyAction();
  let generation = 0, busy = false, destroyed = false, review = null, listeners = [];
  const emitAccount = a => { account = deepFreeze(a); if (!destroyed) onState({account}); return account; };
  const emitAction = a => { action = deepFreeze({...action,...a}); if (!destroyed) onState({action}); return action; };
  function guard(g) { if (destroyed || g !== generation) throw stale(); }
  function invalidate() {
    generation++; review = null;
    if (!['idle','confirmed','error','cancelled'].includes(action.status)) emitAction({status:'stale', error:notice(stale())});
  }
  function detach() { for (const [p,n,f] of listeners) p.removeListener?.(n,f); listeners = []; active = null; }
  function rpcFor(p) { return (method,params=[]) => p.request({method,params}); }
  async function identity(rpc, g) {
    const chainId = parseQuantity(await rpc('eth_chainId'));
    const accounts = await rpc('eth_accounts');
    guard(g);
    check(Array.isArray(accounts),'invalid-account','Invalid wallet account response.');
    const address=accounts.length ? normalizeAddress(accounts[0]) : null;
    check(address!=='0x'+'00'.repeat(20),'invalid-account','Wallet returned the zero address.');
    return {chainId,address};
  }
  async function refreshIdentity(p,g) {
    const id = await identity(rpcFor(p),g);
    return emitAccount({...emptyAccount(),...id,status:!id.address?'disconnected':id.chainId===CHAIN_ID?'connected':'wrong-chain'});
  }
  function attach(p) {
    active = p;
    const change = () => {
      invalidate();
      emitAccount({...emptyAccount(),status:'connecting'});
      const g = generation;
      refreshIdentity(p,g).catch(e => { if (g===generation) emitAccount({...emptyAccount(),status:'error',error:notice(e)}); });
    };
    const disconnected = () => { invalidate(); detach(); emitAccount(emptyAccount()); };
    for (const [n,f] of [['accountsChanged',change],['chainChanged',change],['disconnect',disconnected]]) {
      if (typeof p.on === 'function') { p.on(n,f); listeners.push([p,n,f]); }
    }
  }
  function begin() {
    check(!destroyed && !busy,'busy','Another wallet operation is active.');
    busy = true; return generation;
  }
  function finishError(e) {
    const error = notice(e);
    review = null;
    return emitAction({status:error.code==='stale'?'stale':error.code==='rejected'?'cancelled':'error',error});
  }
  async function ensureIdentity(rpc,g,expected) {
    const id = await identity(rpc,g);
    if (id.chainId !== CHAIN_ID || id.address !== expected) throw stale();
  }
  function currentDeployment() {
    const live = getState ? getState()?.deployment : deployment;
    check(live?.status==='verified' && live.manifest?.chainId===CHAIN_ID,'read-only','Deployment is not verified.');
    return live;
  }
  async function verify(rpc,g) {
    const d = currentDeployment();
    const result = await verifyDeployment({manifest:wire(d.manifest),request:({method,params})=>rpc(method,params)});
    guard(g);
    check(result.status==='verified','read-only','Wallet RPC could not verify Changeme.');
    if (digest(currentDeployment().manifest)!==digest(result.manifest)) throw stale();
    return result;
  }
  async function canonical(rpc,block,g) {
    const b = parseBlock(await rpc('eth_getBlockByNumber',[toQuantity(block.number),false]));
    guard(g);
    if (b.number!==block.number || b.hash!==block.hash) throw stale();
  }
  async function simulation(rpc,tx,approval=false) {
    const result = await rpc('eth_call',[tx,'latest']);
    if (approval) check(decodeResult('imd','approve(address,uint256)',result)[0]===true,'simulation','Token approval simulation failed.');
    else if(tx.data.startsWith(encodeCall('changeme','save').slice(0,10))) decodeResult('changeme','save',result);
    else check(assertHex(result)==='0x','simulation','Unexpected contract simulation result.');
    const gas = parseQuantity(await rpc('eth_estimateGas',[tx]));
    check(gas>0n,'simulation','Invalid gas estimate.');
    return gas;
  }
  async function inspect(intent,rpc,g,expected) {
    await ensureIdentity(rpc,g,expected);
    const d = await verify(rpc,g);
    // The history reader may intentionally lag by confirmations. Writes must use
    // the wallet's current head, not a confirmed but stale history snapshot.
    const liveReader=createReader({deployment:d,request:({method,params})=>rpc(method,params),confirmations:0n});
    let s,f;
    try {
      s=await liveReader.readSnapshot();
      f=await liveReader.readAccount(expected,{block:s.block});
    } finally { liveReader.destroy(); }
    guard(g);
    if (s.address!==d.manifest.address || s.chainId!==CHAIN_ID || f.address!==expected ||
        f.block.hash!==s.block.hash || f.block.number!==s.block.number || s.block.number<d.verifiedAt.number) throw stale();
    await canonical(rpc,s.block,g);
    const phase = roundState(s.round,s.block.timestamp);
    const {kind} = intent;
    const input = {kind, lastSuccessfulRound:s.lastSuccessfulRound, originalParent:s.round.originalParent,
      retryParent:intent.parent ?? '', push:intent.push ?? false, contributed:s.round.contributed,count:s.round.count};
    let a, calldata, to = s.address, proofHash=null, orderedParent='0x';
    if (kind==='clearAllowance') {
      a={action:null,price:0n,due:0n,ordersBuild:false,requiresProof:false};
      to=IMD_ADDRESS; calldata=approvalFor({account:expected,address:s.address},0n).data;
    } else {
      if (kind==='add') check(phase.phase==='collecting' && !hasSubmitted(s.messages,expected),'ineligible','Round locked or wallet already submitted.');
      if (kind==='retry') check(phase.canRetry,'ineligible','Round is not failed.');
      if (kind==='skip') check(phase.canSkip,'ineligible','Skip deadline has not passed.');
      if (kind==='markTimedOut') check(phase.canRetry && !s.failure.answered && s.round.orderedAt!==0n && s.round.failedAt===s.round.orderedAt+TIMEOUT_SECONDS,'ineligible','No unrecorded timeout.');
      if (kind==='recoverProof') check(recoveryState({proofRecoveryAt:s.proofRecoveryAt,round:s.round,messages:s.messages,account:expected,timestamp:s.block.timestamp}).canRecover,'ineligible','Proof recovery is not eligible.');
      const key=actionFor(input);
      a=quoteAction({...input,price:key===null?0n:key===ACTION_OPEN?s.prices.open:s.prices.continue});
      let proof='0x';
      if (a.requiresProof) {
        const binding=s.lastSuccess;
        check(binding && binding.round===s.lastSuccessfulRound && binding.address===s.address && binding.chainId===CHAIN_ID &&
          binding.resultHash!==ZERO_HASH,'proof','Accepted proof binding missing.');
        const p=await proofClient.load(binding);
        guard(g);
        check(p.status==='verified' && digest(p.binding)===digest(binding) && p.bytes instanceof Uint8Array &&
          p.bytes.length<=MAX_PROOF_BYTES, TIMEOUT_SECONDS,'proof','Authenticated proof unavailable.');
        proof=bytesToHex(p.bytes);
        proofHash=keccak256(proof);
        orderedParent=retryParentBytes(p.jobId);
        check(orderedParent!=='0x','proof','Proof job ID missing.');
        check(proof===assertHex(p.hex) && proofHash===binding.resultHash,'proof','Proof bytes do not match accepted hash.');
      }
      if(kind==='retry') orderedParent=retryParentBytes(intent.parent)==='0x'?s.round.originalParent:retryParentBytes(intent.parent);
      const args=kind==='add'?[intent.message,intent.push,proof]:kind==='retry'?[retryParentBytes(intent.parent)]:kind==='recoverProof'?[proof]:[];
      calldata=encodeCall('changeme',kind,args);
    }
    check(f.balance>=a.due,'balance','Insufficient IMD balance.');
    const q={intent,chainId:CHAIN_ID,address:s.address,account:expected,block:s.block,round:s.currentRound,
      requestId:s.round.requestId,lastSuccessHash:s.lastSuccess?.resultHash??ZERO_HASH,proofHash,
      action:a.action,price:a.price,contributed:s.round.contributed,due:a.due,balance:f.balance,allowance:f.allowance,to,calldata,
      ordersBuild:a.ordersBuild,requiresProof:a.requiresProof,orderedParent,
      messageSlot:kind==='add'?s.round.count+1n:null, lastSuccessfulRound:s.lastSuccessfulRound};
    // Include the complete round and proof binding, not just the amount or request ID.
    const fingerprint=digest({manifest:d.manifest,round:s.round,messages:s.messages,lastSuccess:s.lastSuccess,
      proofRecoveryAt:s.proofRecoveryAt,failure:s.failure,lastVersionRound:s.lastVersionRound});
    await ensureIdentity(rpc,g,expected);
    if(digest(currentDeployment().manifest)!==digest(d.manifest)) throw stale();
    const latest=parseBlock(await rpc('eth_getBlockByNumber',['latest',false]));
    guard(g);
    if(latest.number!==s.block.number || latest.hash!==s.block.hash) throw stale();
    emitAccount({...emptyAccount(),status:'connected',address:expected,chainId:CHAIN_ID,balance:f.balance,allowance:f.allowance,block:f.block});
    return {q,fingerprint};
  }
  async function freshFunds(rpc,g,address) {
    await ensureIdentity(rpc,g,address);
    const d=await verify(rpc,g);
    const r=createReader({deployment:d,request:({method,params})=>rpc(method,params),confirmations:0n});
    try { return await r.readAccount(address); } finally { r.destroy(); }
  }
  function needsApproval(q) { return q.due>0n && q.allowance!==q.due; }
  async function compare(original,rpc,g,allowance=original.q.allowance) {
    await canonical(rpc,original.q.block,g);
    let fresh;
    try { fresh=await inspect(original.q.intent,rpc,g,original.q.account); }
    catch(e) {
      if(['ineligible','balance','proof','stale'].includes(e?.walletCode) || e instanceof RangeError) throw stale();
      throw e;
    }
    const comparable = q => { const {block,gasEstimate,approvalGasEstimate,mainGasEstimate,gasEstimateIncomplete,id,...rest}=q; return rest; };
    if (fresh.q.block.number<original.q.block.number || fresh.fingerprint!==original.fingerprint ||
      digest(comparable(fresh.q))!==digest(comparable({...original.q,allowance}))) throw stale();
    return fresh;
  }
  async function send(rpc,g,tx,field,q,block) {
    await ensureIdentity(rpc,g,tx.from);
    if(currentDeployment().manifest.address!==q.address) throw stale();
    const head=parseBlock(await rpc('eth_getBlockByNumber',['latest',false]));
    if(head.number!==block.number || head.hash!==block.hash) throw stale();
    guard(g);
    const hash=assertHex(await rpc('eth_sendTransaction',[tx]),32);
    // Preserve submitted hashes even if an account/chain event arrived in the prompt.
    emitAction({[field]:hash});
    guard(g);
    return hash;
  }
  async function receipt(rpc,g,hash,tx) {
    for(let i=0;i<receiptAttempts;i++) {
      guard(g);
      const r=await rpc('eth_getTransactionReceipt',[hash]);
      guard(g);
      if (r) {
        check(assertHex(r.transactionHash,32)===hash && normalizeAddress(r.from)===tx.from &&
          normalizeAddress(r.to)===tx.to && parseQuantity(r.status)===1n,'receipt','Transaction did not succeed.');
        const block={number:parseQuantity(r.blockNumber),hash:assertHex(r.blockHash,32)};
        await canonical(rpc,block,g);
        const mined=await rpc('eth_getTransactionByHash',[hash]);
        check(mined && assertHex(mined.hash,32)===hash && normalizeAddress(mined.from)===tx.from &&
          normalizeAddress(mined.to)===tx.to && assertHex(mined.input)===tx.data &&
          parseQuantity(mined.blockNumber)===block.number &&
          parseQuantity(mined.value)===0n && assertHex(mined.blockHash,32)===block.hash,'receipt','Mined transaction differs from reviewed transaction.');
        await canonical(rpc,block,g);
        return r;
      }
      if(i+1<receiptAttempts) await new Promise(resolve=>setTimeout(resolve,receiptInterval));
    }
    throw fault('receipt-unknown','Receipt not confirmed. Check the submitted hash before trying again.');
  }
  function reconcile(r,q) {
    const events=[];
    for(const log of r.logs??[]) {
      if(normalizeAddress(log.address)!==q.to) continue;
      check(!log.removed && assertHex(log.transactionHash,32)===assertHex(r.transactionHash,32) &&
        assertHex(log.blockHash,32)===assertHex(r.blockHash,32),'receipt','Receipt log binding failed.');
      try { events.push(decodeLog(q.intent.kind==='clearAllowance'?'imd':'changeme',log)); } catch { /* unrelated event */ }
    }
    const match=(name,predicate)=>events.some(e=>e.name===name && predicate(e.args));
    const k=q.intent.kind;
    let ok;
    if(k==='clearAllowance') ok=match('Approval',a=>normalizeAddress(a[0])===q.account && normalizeAddress(a[1])===q.address && a[2]===0n);
    else if(k==='add') ok=match('MessageAdded',a=>a[0]===q.round && a[1]===q.messageSlot && normalizeAddress(a[2])===q.account && a[3]===q.intent.message &&
      a[4]===q.price/5n+(q.price%5n?1n:0n));
    else if(k==='skip') ok=match('BuildSkipped',a=>a[0]===q.round);
    else if(k==='save') ok=match('Saved',a=>a[0]===q.lastSuccessfulRound);
    else if(k==='markTimedOut') ok=match('BuildFailed',a=>a[0]===q.round && a[1]===q.requestId);
    else ok=true;
    if(q.ordersBuild) ok=ok && match('BuildOrdered',a=>a[0]===q.round && a[1]!==ZERO_HASH && a[2]===q.price && a[3]===q.orderedParent);
    check(ok,'receipt','Receipt does not establish the reviewed outcome. Inspect the submitted hash.');
  }
  return {
    providers:()=>discovery.list().map(({id,name})=>({id,name})),
    selectProvider(id) {
      check(!busy && !active,'busy','Disconnect before selecting another wallet.');
      const choice=discovery.list().find(p=>p.id===id);
      check(choice,'wallet-unavailable','Wallet choice unavailable.');
      selected=choice.provider;
    },
    async connect() {
      const g=begin();
      try {
        if(active) return account;
        const choices=discovery.list();
        const p=selected??(choices.length===1?choices[0].provider:null);
        check(p,'wallet-unavailable',choices.length>1?'Select a wallet first.':'Open this site in a supported wallet browser or install a wallet.');
        emitAccount({...emptyAccount(),status:'connecting'});
        await rpcFor(p)('eth_requestAccounts');
        guard(g); detach(); attach(p);
        return await refreshIdentity(p,g);
      } catch(e) {
        if(g===generation) return emitAccount({...emptyAccount(),status:e?.code===4001?'rejected':'unavailable',error:notice(e)});
        return account;
      } finally {busy=false;}
    },
    async switchChain() {
      begin();
      try {
        check(active,'wallet-unavailable','Connect a wallet first.');
        const p=active; invalidate();
        await rpcFor(p)('wallet_switchEthereumChain',[{chainId:CHAIN_ID_HEX}]);
        check(active===p && !destroyed,'stale','Wallet disconnected.');
        return await refreshIdentity(p,generation);
      } catch(e) {return emitAccount({...account,error:notice(e)});}
      finally {busy=false;}
    },
    disconnect() { invalidate(); detach(); emitAccount(emptyAccount()); },
    async prepare(input) {
      const g=begin(); review=null;
      emitAction({...emptyAction(),mainGasEstimate:null,status:'preparing'});
      try {
        check(active && account.status==='connected','wallet-unavailable','Connect a mainnet wallet first.');
        const intent=cleanIntent(input), rpc=rpcFor(active);
        const candidate=await inspect(intent,rpc,g,account.address);
        const q=candidate.q;
        // Main call cannot succeed via eth_call until its allowance exists. Simulate
        // the exact approval now, and require main simulation after its receipt.
        q.approvalGasEstimate=needsApproval(q)?await simulation(rpc,approvalFor(q,q.due),true):0n;
        q.mainGasEstimate=q.allowance>=q.due?await simulation(rpc,txFor(q),intent.kind==='clearAllowance'):null;
        q.gasEstimate=q.approvalGasEstimate+(q.mainGasEstimate??0n);
        q.gasEstimateIncomplete=q.mainGasEstimate===null;
        await compare(candidate,rpc,g);
        guard(g);
        q.id=digest({...q,fingerprint:candidate.fingerprint});
        review=deepFreeze(candidate);
        emitAction({status:'review',kind:intent.kind,quote:q});
        return q;
      } catch(e) {finishError(e); throw e;} finally {busy=false;}
    },
    async execute(id) {
      const g=begin();
      try {
        check(review && review.q.id===id && action.status==='review','stale','Review the action before confirming.');
        const original=review,q=original.q; review=null;
        const rpc=rpcFor(active);
        await compare(original,rpc,g);
        let allowance=q.allowance;
        if(needsApproval(q)) {
          const tx=approvalFor(q,q.due);
          emitAction({status:'approving'});
          await simulation(rpc,tx,true);
          const fresh=await compare(original,rpc,g);
          const h=await send(rpc,g,tx,'approvalHash',q,fresh.q.block);
          emitAction({status:'approval-pending'});
          const r=await receipt(rpc,g,h,tx);
          // Check the precise Approval event as well as the post-receipt allowance.
          check((r.logs??[]).some(log=>{
            if(normalizeAddress(log.address)!==IMD_ADDRESS || log.removed ||
              log.transactionHash!==r.transactionHash || log.blockHash!==r.blockHash) return false;
            try {
              const e=decodeLog('imd',log);
              return e.name==='Approval' && normalizeAddress(e.args[0])===q.account &&
                normalizeAddress(e.args[1])===q.address && e.args[2]===q.due;
            } catch { return false; }
          }),'receipt','Exact approval event missing.');
          allowance=q.due;
        }
        await compare(original,rpc,g,allowance);
        emitAction({status:'simulating'});
        const tx=txFor(q);
        const mainGasEstimate=await simulation(rpc,tx,q.intent.kind==='clearAllowance');
        emitAction({mainGasEstimate});
        const fresh=await compare(original,rpc,g,allowance);
        emitAction({status:'awaiting-signature'});
        const h=await send(rpc,g,tx,'transactionHash',q,fresh.q.block);
        emitAction({status:'pending'});
        const r=await receipt(rpc,g,h,tx);
        reconcile(r,q);
        const funds=await freshFunds(rpc,g,q.account);
        guard(g);
        await canonical(rpc,funds.block,g);
        check(funds.block.number>=parseQuantity(r.blockNumber),'receipt','Account read predates receipt.');
        if(q.intent.kind==='clearAllowance') check(funds.allowance===0n,'receipt','Allowance is no longer zero.');
        emitAccount({...account,balance:funds.balance,allowance:funds.allowance,block:funds.block});
        return emitAction({status:'confirmed',error:null});
      } catch(e) {
        // Surface leftover allowance if safe to read, but never automatically revoke.
        if(active && g===generation && account.address && action.quote) {
          try {
            const funds=await freshFunds(rpcFor(active),g,account.address);
            guard(g);
            emitAccount({...account,balance:funds.balance,allowance:funds.allowance,block:funds.block});
          } catch { /* retain explicit error; next refresh must read funds */ }
        }
        return finishError(e);
      } finally {busy=false;}
    },
    cancel() {
      invalidate();
      emitAction({status:'cancelled',error:action.transactionHash||action.approvalHash?
        {code:'submitted',message:'A submitted transaction cannot be cancelled here. Inspect its hash and refresh.'}:null});
    },
    destroy() {destroyed=true; invalidate(); detach(); discovery.destroy();},
  };
}
