import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { FakeChain, ADDRESS, ALICE, OPEN_PRICE, hashOf } from '../chain/fixture.mjs';
import {
  createInterface, IMD_ADDRESS, INTAKE_ADDRESS, IPFS_ORIGIN, keccak256, retryParentBytes, TIMEOUT_SECONDS,
  toQuantity, utf8Bytes,
} from '../../dist/core/index.mjs';

export const CID = 'bafybeiaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
export const CID_TWO = 'bafybeiaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaae';
export const PARENT = '12345678-ABCD-1234-ABCD-123456789012';
export const PROOF = utf8Bytes(`{ "nested": { "jobId" : "${PARENT}" } }\n`);
export const PROOF_URI = `ipfs://${CID}/result.json`;
export const PROOF_PATH = `/ipfs/${CID}/result.json`;
const imd = createInterface('imd');
const changeme = createInterface('changeme');

export function fixture() {
  const chain = new FakeChain();
  chain.hooks.push(({ method, params }) => {
    if (method !== 'eth_call' || params[0].to !== ADDRESS) return;
    const call = changeme.parseTransaction({ data: params[0].data });
    const constants = { IMD: IMD_ADDRESS, INTAKE: INTAKE_ADDRESS, TIMEOUT: TIMEOUT_SECONDS };
    if (Object.hasOwn(constants, call.name)) return changeme.encodeFunctionResult(call.fragment, [constants[call.name]]);
  });
  chain.mine(t => t.fund(ALICE, 100n * OPEN_PRICE, 0n));
  const { manifest } = chain.deployment();
  const wire = { ...manifest, chainId: 1, inceptionBlock: String(manifest.inceptionBlock) };
  const sent = [], walletCalls = [], proofCalls = [], receipts = new Map();
  let walletAccount = ALICE;
  let configured = false;
  let corruptProof = false;
  let rpcDown = false;
  const site = new URL('../../dist/', import.meta.url);

  async function walletRequest({ method, params = [] }) {
    walletCalls.push(method);
    if (method === 'eth_accounts' || method === 'eth_requestAccounts') return [walletAccount];
    if (method === 'eth_estimateGas') return '0x10000';
    if (method === 'eth_getTransactionReceipt') return receipts.get(params[0]).receipt;
    if (method === 'eth_getTransactionByHash') return receipts.get(params[0]).mined;
    if (method !== 'eth_sendTransaction' && method !== 'eth_call') return chain.request({ method, params });
    const [tx] = params;
    if (!tx.from) return chain.request({ method, params });
    const token = tx.to === IMD_ADDRESS;
    const call = (token ? imd : changeme).parseTransaction({ data: tx.data });
    if (method === 'eth_call') return token ? imd.encodeFunctionResult('approve', [true]) : '0x';
    assert.equal(tx.from, walletAccount);
    assert.equal(tx.value, '0x0');
    sent.push(tx);
    const hash = hashOf('shell transaction ' + sent.length);
    const head = chain.mine(t => {
      const key = `${tx.from}:${ADDRESS}`;
      if (token) {
        assert.equal(call.name, 'approve');
        assert.equal(call.args[0].toLowerCase(), ADDRESS);
        t.s.allowances[key] = call.args[1];
        t.emit(IMD_ADDRESS, imd, 'Approval', [tx.from, ADDRESS, call.args[1]]);
        return;
      }
      assert.equal(tx.to, ADDRESS);
      let due = 0n;
      const round = t.round();
      if (call.name === 'add') {
        const price = t.s.lsr ? t.s.prices.cont : t.s.prices.open;
        due = (price + 4n) / 5n;
        if ((call.args[1] || round.messages.length === 4) && price > round.contributed + due) {
          due = price - round.contributed;
        }
        const order = t.order.bind(t);
        if (t.s.lsr) t.order = (n, _parent, retry) => order(n, retryParentBytes(PARENT), retry);
        t.add(tx.from, call.args[0], call.args[1]);
      } else if (call.name === 'retry') {
        const parent = call.args[0] === '0x' ? round.originalParent : call.args[0];
        due = parent === '0x' ? t.s.prices.open : t.s.prices.cont;
        t.retry(call.args[0]);
      } else if (call.name === 'skip') t.skip();
      else if (call.name === 'save') t.save(CID);
      else assert.fail('Unexpected fixture transaction ' + call.name);
      assert.ok(t.s.allowances[key] >= due);
      t.s.allowances[key] -= due;
      t.s.balances[tx.from] -= due;
    });
    const blockNumber = toQuantity(head.number), blockHash = head.hash;
    const logs = head.logs.map(log => ({ ...log, transactionHash: hash, blockNumber, blockHash }));
    const mined = { ...tx, hash, input: tx.data, blockNumber, blockHash };
    const receipt = { transactionHash: hash, from: tx.from, to: tx.to, status: '0x1', blockNumber, blockHash, logs };
    receipts.set(hash, { mined, receipt });
    return hash;
  }

  async function serve(req, res) {
    const path = req.url.replace(/^\/site\//, '/');
    const json = value => {
      res.setHeader('content-type', 'application/json');
      res.end(JSON.stringify(value));
    };
    if (path === '/deployment.json' && configured) return json(wire);
    if (path === '/rpc' && configured && !rpcDown && req.method === 'POST') {
      let body = '';
      for await (const chunk of req) body += chunk;
      const { id, method, params } = JSON.parse(body);
      try {
        const result = await chain.request({ method, params });
        return json({ jsonrpc: '2.0', id, result });
      } catch (error) {
        return json({ jsonrpc: '2.0', id, error: { code: error.code ?? -32000 } });
      }
    }
    if (path === PROOF_PATH && configured) {
      proofCalls.push(path);
      res.setHeader('content-type', 'application/json');
      res.setHeader('x-changeme-proof-source', IPFS_ORIGIN + path);
      return res.end(corruptProof ? '{}' : PROOF);
    }
    const asset = path === '/' ? 'index.html' : path.slice(1);
    if (req.method === 'GET' && /^(?:[a-z-]+\/)*[a-z0-9.-]+\.(?:html|css|mjs)$/.test(asset)) {
      const types = { html: 'text/html', css: 'text/css', mjs: 'text/javascript' };
      const bytes = await readFile(new URL(asset, site)).catch(() => null);
      if (bytes) {
        res.setHeader('content-type', types[asset.split('.').at(-1)]);
        res.setHeader('content-security-policy', "frame-ancestors 'none'");
        return res.end(bytes);
      }
    }
    res.statusCode = 404;
    res.end();
  }

  return {
    chain, serve, walletRequest, sent, walletCalls, proofCalls,
    configure() { configured = true; },
    setAccount(address) {
      walletAccount = address;
      chain.mine(t => t.fund(address, 100n * OPEN_PRICE, 0n));
    },
    setCorruptProof(value) { corruptProof = value; },
    setRpcDown(value) { rpcDown = value; },
    advance() { chain.advance(TIMEOUT_SECONDS); },
    accept(round, cid = CID) {
      chain.mine(t => t.result(round, keccak256(PROOF), PROOF_URI));
      if (cid) chain.mine(t => t.save(cid));
    },
  };
}
