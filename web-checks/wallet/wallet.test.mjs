import test from 'node:test';
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { FakeChain, ADDRESS, ALICE, BOB, CAROL, DAVE, ERIN, OPEN_PRICE, CONTINUE_PRICE, hashOf } from '../chain/fixture.mjs';
import { createReader } from '../../dist/chain/index.mjs';
import { createWallet } from '../../dist/wallet/index.mjs';
import { IMD_ADDRESS, INTAKE_ADDRESS, TIMEOUT_SECONDS, ZERO_HASH, createInterface, decodeCall, encodeCall, bytesToHex, utf8Bytes, keccak256, toQuantity, retryParentBytes } from '../../dist/core/index.mjs';
const imd=createInterface('imd'), cm=createInterface('changeme');
const RAW=utf8Bytes('{ "result": { "jobId": "12345678-ABCD-1234-ABCD-123456789012" } }\n');
const PARENT='12345678-ABCD-1234-ABCD-123456789012';
const OVERRIDE='ABCD5678-abcd-1234-abcd-123456789012';
const BAL=100n*OPEN_PRICE;
const D=(OPEN_PRICE+4n)/5n;
const contribution=(p)=>(p+4n)/5n;

class RecordingProvider extends EventEmitter {
  constructor(chain) {super(); this.chain=chain;this.account=ALICE;this.chainId='0x1';this.calls=[];this.sent=[];this.receipts=new Map();this.before=null;}
  async request({method,params=[]}) {
    this.calls.push({method,params:structuredClone(params)});
    if(this.before) await this.before(method,params);
    if(method==='eth_chainId') return this.chainId;
    if(method==='eth_accounts'||method==='eth_requestAccounts')return this.account?[this.account]:[];
    if(method==='wallet_switchEthereumChain') {assert.deepEqual(params,[{chainId:'0x1'}]);this.chainId='0x1';this.emit('chainChanged','0x1');return null;}
    if(method==='eth_getTransactionReceipt') return this.receipts.get(params[0])?.receipt??null;
    if(method==='eth_getTransactionByHash') return this.receipts.get(params[0])?.tx??null;
    if(method==='eth_estimateGas') return '0x10000';
    if(method==='eth_call') {
      const tx=params[0], iface=tx.to===IMD_ADDRESS?imd:cm;
      if(tx.to===ADDRESS||tx.to===IMD_ADDRESS) {
        const call=iface.parseTransaction({data:tx.data});
        if(call.name==='approve')return imd.encodeFunctionResult('approve',[true]);
        if(call.name==='IMD')return cm.encodeFunctionResult('IMD',[IMD_ADDRESS]);
        if(call.name==='INTAKE')return cm.encodeFunctionResult('INTAKE',[INTAKE_ADDRESS]);
        if(call.name==='TIMEOUT')return cm.encodeFunctionResult('TIMEOUT',[TIMEOUT_SECONDS]);
        if(['add','retry','recoverProof','skip','save','markTimedOut'].includes(call.name))return '0x';
      }
    }
    if(method==='eth_sendTransaction') {
      const tx=params[0]; assert.equal(tx.from,this.account);assert.equal(tx.value,'0x0');
      this.sent.push(structuredClone(tx));
      const hash=hashOf('wallet tx '+this.sent.length);
      const token=tx.to===IMD_ADDRESS;
      const call=(token?imd:cm).parseTransaction({data:tx.data});
      const head=this.chain.mine(t=>{
        const key=tx.from+':'+ADDRESS, s=t.s, price=s.lsr?s.prices.cont:s.prices.open;
        if(token) {
          assert.equal(call.name,'approve'); assert.equal(call.args[0].toLowerCase(),ADDRESS);
          s.allowances[key]=call.args[1];
          t.emit(IMD_ADDRESS,imd,'Approval',[tx.from,ADDRESS,call.args[1]]);
          return;
        }
        let due=0n;
        if(call.name==='add') {
          const r=t.round(); const order=r.messages.length===4||call.args[1];
          due=contribution(price);
          if(order && price>r.contributed+due)due=price-r.contributed;
          const orderOriginal=t.order.bind(t);
          t.order=(n,parent,retry)=>orderOriginal(n,s.lsr?retryParentBytes(PARENT):parent,retry);
          t.add(tx.from,call.args[0],call.args[1]);
        } else if(call.name==='retry') {
          const r=t.round(), parent=call.args[0]==='0x'?r.originalParent:call.args[0];
          due=parent==='0x'?s.prices.open:s.prices.cont;
          // Fixture's order price depends on lsr; override only for this emitted order.
          const old=s.prices.open;s.prices.open=due;t.retry(call.args[0]);s.prices.open=old;
        } else if(call.name==='recoverProof') {
          due=price>t.round().contributed?price-t.round().contributed:0n;
          t.order(s.current,retryParentBytes(PARENT));
        } else if(call.name==='skip') t.skip();
        else throw new Error('unsupported test action');
        assert.ok(s.allowances[key]>=due);
        s.allowances[key]-=due;s.balances[tx.from]-=due;
      });
      const blockNumber=toQuantity(head.number),blockHash=head.hash;
      const logs=head.logs.map(l=>({...l,transactionHash:hash,blockNumber,blockHash}));
      this.receipts.set(hash,{receipt:{transactionHash:hash,from:tx.from,to:tx.to,status:'0x1',blockNumber,blockHash,logs},
        tx:{...tx,hash,input:tx.data,blockHash,blockNumber}});
      return hash;
    }
    return this.chain.request({method,params});
  }
}
async function setup({allowance=0n,previous=false,configure,connected=true}={}) {
  const chain=new FakeChain();
  if(previous) {
    chain.mine(t=>t.add(BOB,'first',true));
    chain.mine(t=>t.result(1n,keccak256(RAW),'ipfs://proof/result.json'));
  }
  chain.mine(t=>t.fund(ALICE,BAL,allowance));
  configure?.(chain);
  const provider=new RecordingProvider(chain);
  const deployment=chain.deployment();
  const reader=createReader({request:chain.request,deployment});
  const state={deployment};
  let proofCalls=0;
  const proofClient={load:async binding=>{proofCalls++;return {status:'verified',binding,bytes:RAW.slice(),hex:bytesToHex(RAW),jobId:PARENT};}};
  const wallet=createWallet({reader,proofClient,deployment,getState:()=>state,onState:update=>Object.assign(state,update),provider,receiptInterval:0});
  if(connected)assert.equal((await wallet.connect()).status,'connected');
  return {chain,provider,wallet,state,proofClient,proofCalls:()=>proofCalls};
}
const add=(push=false)=>({kind:'add',message:'hello!',push});
function assertApproval(tx,due) {assert.equal(tx.to,IMD_ADDRESS); assert.equal(tx.data,encodeCall('imd','approve',[ADDRESS,due]));}
function assertAdd(tx,push,proof='0x') {assert.equal(tx.to,ADDRESS);assert.equal(tx.data,encodeCall('changeme','add',['hello!',push,proof]));}

test('connection explicit; switching requires explicit method',async()=>{
  const {wallet,provider}=await setup({connected:false});
  assert.deepEqual(provider.calls,[]);
  provider.chainId='0x89';
  assert.equal((await wallet.connect()).status,'wrong-chain');
  assert.equal(provider.calls.filter(c=>c.method==='eth_requestAccounts').length,1);
  assert.equal((await wallet.switchChain()).status,'connected');
  wallet.destroy();assert.equal(provider.listenerCount('chainChanged'),0);
});
test('ordinary add: review, exact approval and receipt before simulation and submission',async()=>{
  const {wallet,provider,state}=await setup();
  const q=await wallet.prepare(add());
  assert.equal(q.due,D);assert.equal(q.ordersBuild,false);assert.equal(provider.sent.length,0);
  assert.ok(Object.isFrozen(q));assert.equal((await wallet.execute(q.id)).status,'confirmed');
  assert.equal(provider.sent.length,2);assertApproval(provider.sent[0],D);assertAdd(provider.sent[1],false);
  const calls=provider.calls;const first=calls.findIndex(c=>c.method==='eth_sendTransaction');
  const second=calls.findIndex((c,i)=>i>first&&c.method==='eth_sendTransaction');
  assert.ok(calls.slice(first+1,second).some(c=>c.method==='eth_getTransactionReceipt'));
  assert.ok(calls.slice(first+1,second).some(c=>c.method==='eth_call'&&c.params[0].data===q.calldata));
  assert.equal(state.account.allowance,0n);assert.notEqual(state.action.approvalHash,state.action.transactionHash);
});
test('fifth add pays actual shortfall with increased current price',async()=>{
  const {wallet,provider}=await setup({configure:c=>{
    c.mine(t=>{for(const a of [BOB,CAROL,DAVE,ERIN])t.add(a,'wish');});
    c.mine(t=>{t.s.prices.open=OPEN_PRICE*2n;});
  }});
  const q=await wallet.prepare(add());
  assert.equal(q.due,OPEN_PRICE*2n-4n*D);assert.equal(q.ordersBuild,true);
  assert.equal((await wallet.execute(q.id)).status,'confirmed');
  assertApproval(provider.sent[0],q.due);assertAdd(provider.sent[1],false);
});
test('push uses actual contribution and reduces existing excess to exact total',async()=>{
  const {wallet,provider}=await setup({allowance:BAL,configure:c=>c.mine(t=>t.add(BOB,'wish'))});
  const q=await wallet.prepare(add(true));assert.equal(q.due,OPEN_PRICE-D);
  assert.equal((await wallet.execute(q.id)).status,'confirmed');
  assertApproval(provider.sent[0],q.due);assertAdd(provider.sent[1],true);
});
test('continuation attaches raw bytes, nonordering continuation attaches none',async()=>{
  for(const push of [false,true]) {
    const {wallet,provider,proofCalls}=await setup({previous:true});
    const q=await wallet.prepare(add(push));
    assert.equal(q.due,push?CONTINUE_PRICE:contribution(CONTINUE_PRICE));
    assert.equal(q.requiresProof,push);
    assert.equal((await wallet.execute(q.id)).status,'confirmed');
    assertAdd(provider.sent[1],push,push?bytesToHex(RAW):'0x');
    assert.equal(proofCalls()>0,push);
  }
});
test('retry full price, empty original open and temporary override exact bytes',async()=>{
  for(const parent of ['',OVERRIDE]) {
    const {wallet,provider,chain}=await setup({configure:c=>{
      c.mine(t=>t.add(BOB,'wish',true));c.mine(t=>t.failure(1n,2n,ZERO_HASH));
    }});
    const q=await wallet.prepare({kind:'retry',parent});
    assert.equal(q.due,parent?CONTINUE_PRICE:OPEN_PRICE);
    assert.equal((await wallet.execute(q.id)).status,'confirmed');assertApproval(provider.sent[0],q.due);
    assert.equal(provider.sent[1].data,encodeCall('changeme','retry',[retryParentBytes(parent)]));
    assert.equal(chain.head.state.rounds[1].originalParent,'0x');
  }
});
test('empty retry uses original continuation price without substituting parent bytes',async()=>{
  const {wallet,provider}=await setup({previous:true,configure:c=>{
    c.mine(t=>t.add(BOB,'wish',true));c.mine(t=>t.failure(2n,2n,ZERO_HASH));
  }});
  const q=await wallet.prepare({kind:'retry',parent:''});assert.equal(q.due,CONTINUE_PRICE);
  assert.equal((await wallet.execute(q.id)).status,'confirmed');
  assert.equal(provider.sent[1].data,encodeCall('changeme','retry',['0x']));
});
test('skip only after canonical deadline, zero approval even with surplus',async()=>{
  const {wallet,provider,chain}=await setup({allowance:BAL,configure:c=>{
    c.mine(t=>t.add(BOB,'wish',true));c.mine(t=>t.failure(1n,2n,ZERO_HASH));
  }});
  await assert.rejects(wallet.prepare({kind:'skip'}));
  chain.advance(TIMEOUT_SECONDS);
  const q=await wallet.prepare({kind:'skip'});assert.equal(q.due,0n);
  assert.equal((await wallet.execute(q.id)).status,'confirmed');
  assert.equal(provider.sent.length,1);assert.equal(provider.sent[0].data,encodeCall('changeme','skip'));
});
test('recoverProof eligible contributor, exact raw bytes, zero or positive shortfall',async()=>{
  for(const zero of [false,true]) {
    const {wallet,provider,chain}=await setup({previous:true,allowance:zero?BAL:0n,configure:c=>{
      c.mine(t=>t.add(ALICE,'wish'));
      if(zero)c.mine(t=>{t.s.prices.cont=1n;});
    }});
    await assert.rejects(wallet.prepare({kind:'recoverProof'}));
    chain.advance(TIMEOUT_SECONDS);
    const q=await wallet.prepare({kind:'recoverProof'});
    assert.equal(q.due,zero?0n:CONTINUE_PRICE-contribution(CONTINUE_PRICE));
    assert.equal((await wallet.execute(q.id)).status,'confirmed');
    assert.equal(provider.sent.length,zero?1:2);
    assert.equal(provider.sent.at(-1).data,encodeCall('changeme','recoverProof',[bytesToHex(RAW)]));
  }
});
test('matching allowance reused; explicit clear is zero approval only',async()=>{
  const {wallet,provider,chain}=await setup({allowance:D});
  const q=await wallet.prepare(add());assert.equal((await wallet.execute(q.id)).status,'confirmed');
  assert.equal(provider.sent.length,1);assertAdd(provider.sent[0],false);
  chain.mine(t=>t.fund(ALICE,BAL,BAL));
  const clear=await wallet.prepare({kind:'clearAllowance'});
  assert.equal((await wallet.execute(clear.id)).status,'confirmed');assertApproval(provider.sent[1],0n);
});
test('price change, unknown review ID, and changed chain invalidate before approval',async()=>{
  for(const mode of ['price','id','chain']) {
    const {wallet,provider,chain}=await setup();
    const q=await wallet.prepare(add());
    if(mode==='price')chain.mine(t=>{t.s.prices.open-=1n;});
    if(mode==='chain'){provider.chainId='0x89';provider.emit('chainChanged','0x89');}
    assert.notEqual((await wallet.execute(mode==='id'?ZERO_HASH:q.id)).status,'confirmed');
    assert.equal(provider.sent.length,0);
  }
});
test('approval rejected or round changes during approval: no main transaction',async()=>{
  for(const mode of ['reject','round','account']) {
    const {wallet,provider,chain}=await setup();
    const q=await wallet.prepare(add(true));
    provider.before=async(method)=>{
      if(mode==='reject'&&method==='eth_sendTransaction')throw Object.assign(new Error('reject'),{code:4001});
      if(mode==='round'&&method==='eth_getTransactionReceipt') {provider.before=null;chain.mine(t=>t.add(BOB,'wish'));}
      if(mode==='account'&&method==='eth_getTransactionReceipt') {provider.before=null;provider.account=BOB;provider.emit('accountsChanged',[BOB]);}
    };
    assert.notEqual((await wallet.execute(q.id)).status,'confirmed');
    assert.equal(provider.sent.length,mode==='reject'?0:1);
  }
});
test('wrong proof bytes and unverified deployment prevent any transaction',async()=>{
  const {wallet,provider,proofClient,state}=await setup({previous:true});
  const load=proofClient.load;proofClient.load=async b=>({...await load(b),bytes:utf8Bytes('bad')});
  await assert.rejects(wallet.prepare(add(true)));assert.equal(provider.sent.length,0);
  state.deployment={status:'read-only'};
  await assert.rejects(wallet.prepare(add()));assert.equal(provider.sent.length,0);
});

test('discovery uses explicit EIP-6963 selection and injected Coinbase fallback',async()=>{
  const chain=new FakeChain(), first=new RecordingProvider(chain), coinbase=new RecordingProvider(chain);
  const target=new EventTarget();
  target.ethereum={providers:[first,coinbase]};coinbase.isCoinbaseWallet=true;
  target.addEventListener('eip6963:requestProvider',()=>{
    const event=new Event('eip6963:announceProvider');
    Object.defineProperty(event,'detail',{value:{info:{name:'Mobile injected'},provider:first}});
    target.dispatchEvent(event);
  });
  const wallet=createWallet({target});
  assert.deepEqual(first.calls,[]);assert.deepEqual(coinbase.calls,[]);
  const list=wallet.providers();assert.equal(list.length,2);
  assert.equal((await wallet.connect()).status,'unavailable');
  wallet.selectProvider(list.find(p=>p.name==='Coinbase Wallet').id);
  assert.equal((await wallet.connect()).address,ALICE);
  assert.equal(first.calls.length,0);
  assert.equal(coinbase.calls.filter(c=>c.method==='eth_requestAccounts').length,1);
  wallet.disconnect();assert.equal(coinbase.listenerCount('accountsChanged'),0);
  wallet.destroy();
});
test('unrelated new block is allowed; reorg and balance/allowance changes are stale',async()=>{
  for(const mode of ['advance','reorg','balance','allowance']) {
    const {wallet,provider,chain}=await setup();
    const q=await wallet.prepare(add());
    if(mode==='advance')chain.advance(12n);
    if(mode==='reorg'){chain.reorg(q.block.number-1n);chain.mine(t=>t.fund(ALICE,BAL,0n));}
    if(mode==='balance')chain.mine(t=>t.fund(ALICE,BAL-1n,0n));
    if(mode==='allowance')chain.mine(t=>t.fund(ALICE,BAL,1n));
    const result=await wallet.execute(q.id);
    assert.equal(result.status,mode==='advance'?'confirmed':'stale');
    assert.equal(provider.sent.length,mode==='advance'?2:0);
  }
});
test('main simulation failure and wallet rejection after approval retain allowance and hash',async()=>{
  for(const mode of ['simulation','reject','receipt']) {
    const {wallet,provider,state}=await setup();
    const q=await wallet.prepare(add());
    assert.equal(q.gasEstimateIncomplete,true);
    provider.before=async(method,params)=>{
      if(mode==='simulation'&&method==='eth_call'&&params[0].data===q.calldata)throw new Error('reverted');
      if(mode==='reject'&&method==='eth_sendTransaction'&&params[0].to===ADDRESS)throw Object.assign(new Error('reject'),{code:4001});
      if(mode==='receipt'&&method==='eth_getTransactionReceipt')provider.receipts.get(params[0]).receipt.status='0x0';
    };
    const result=await wallet.execute(q.id);
    assert.equal(result.status,mode==='reject'?'cancelled':'error');
    assert.equal(provider.sent.length,1);
    assert.ok(result.approvalHash);assert.equal(result.transactionHash,null);assert.equal(state.account.allowance,D);
  }
});
test('read-only and insufficient balance fail closed; no connector on import',async()=>{
  const {wallet,provider,chain}=await setup();
  chain.mine(t=>t.fund(ALICE,0n,0n));
  await assert.rejects(wallet.prepare(add()),/Insufficient/);
  assert.equal(provider.sent.length,0);
});
test('timed-out pending order: one day retry, two days skip; late success invalidates reviewed retry',async()=>{
  const {wallet,provider,chain}=await setup({configure:c=>c.mine(t=>t.add(BOB,'wish',true))});
  await assert.rejects(wallet.prepare({kind:'retry',parent:''}));
  chain.advance(TIMEOUT_SECONDS);
  await assert.rejects(wallet.prepare({kind:'skip'}));
  const q=await wallet.prepare({kind:'retry',parent:''});
  chain.mine(t=>t.result(1n,keccak256(RAW),'ipfs://proof/result.json'));
  assert.equal((await wallet.execute(q.id)).status,'stale');
  assert.equal(provider.sent.length,0);
});
test('price below already contributed still charges new message due',async()=>{
  const {wallet,provider}=await setup({configure:c=>{
    c.mine(t=>t.add(BOB,'wish'));c.mine(t=>{t.s.prices.open=1n;});
  }});
  const q=await wallet.prepare(add(true));assert.equal(q.due,1n);
  assert.equal((await wallet.execute(q.id)).status,'confirmed');assertApproval(provider.sent[0],1n);
});
