// Reproduce the public v0.0.1 compiler output in memory. Only --chain enables public RPC reads.
import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {readFileSync} from 'node:fs'
import {Interface, getBytes, toBeHex, toQuantity, zeroPadValue, getAddress, getCreateAddress, id, isHexString, keccak256, ZeroAddress, ZeroHash, version as ethersVersion} from 'ethers'
import solc from 'solc'

const read = file => readFileSync(new URL(file, import.meta.url))
const sha256 = bytes => createHash('sha256').update(bytes).digest('hex')
const manifest = JSON.parse(read('docs/verify-contract.json'))
const deployment = JSON.parse(read('deployments/196.json'))
const source = read('contracts/Launchpad.sol')
const abiFile = read('docs/abi.json')
const abi = JSON.parse(abiFile)
const expected = {
  CoinPool: 'template',
  FixedTerms: 'template',
  Governance: 'exact',
  Launchpad: 'exact',
  PersonalVault: 'template',
  PoolBuilder: 'template',
  PublicTable: 'constructor-data'
}

for (const record of [manifest, deployment]) {
  assert.equal(record.protocol, 'PP42')
  assert.equal(record.release, 'v0.0.1')
  assert.equal(record.chainId, 196)
}
const details = ['factory', 'governance', 'poolBuilder', 'issuanceAdmin', 'runtimeKeccak256', 'deploymentTx', 'blockNumber', 'blockHash']
assert.deepEqual(Object.keys(deployment).sort(),
  ['protocol', 'release', 'chainId', 'status', ...details].sort(), 'Deployment record fields do not match the public schema')
{
  assert.equal(deployment.status, 'deployed', 'Invalid deployment status')
  const {factory, blockNumber} = deployment
  assert.ok(isHexString(factory, 20) && getAddress(factory) !== ZeroAddress, 'Invalid factory address')
  assert.equal(getAddress(deployment.poolBuilder),getCreateAddress({from:factory,nonce:1}),'PoolBuilder address mismatch')
  assert.equal(getAddress(deployment.governance),getCreateAddress({from:factory,nonce:2}),'Governance address mismatch')
  assert.equal(deployment.runtimeKeccak256,manifest.contracts.Launchpad.runtimeKeccak256,'Factory runtime hash mismatch')
  for (const field of ['deploymentTx', 'blockHash', 'issuanceAdmin']) {
    assert.ok(isHexString(deployment[field], 32) && deployment[field] !== ZeroHash, field + ' is not a valid nonzero 32-byte value')
  }
  assert.ok(Number.isSafeInteger(blockNumber) && blockNumber > 0, 'Invalid deployment block number')
  assert.equal(getAddress(manifest.factory), getAddress(factory), 'Factory addresses differ between the deployment record and the build manifest')
  console.log('PP42 v0.0.1 · Chain 196 · Deployment record format verified.')
}

assert.equal(ethersVersion, '6.16.0')
assert.equal(solc.version(), '0.8.30+commit.73712a01.Emscripten.clang')
assert.equal(manifest.solc, solc.version())
assert.equal(manifest.language, 'Solidity')
assert.equal(manifest.sourceName, 'Launchpad.sol')
assert.equal(manifest.sourceUrl, '/contracts/Launchpad.sol')
assert.equal(manifest.abiUrl, '/docs/abi.json')
assert.equal(sha256(source), manifest.sourceSha256, 'Source file SHA-256 mismatch')
assert.equal(sha256(abiFile), manifest.abiSha256, 'ABI file SHA-256 mismatch')
assert.equal(sha256(JSON.stringify(manifest.settings)), manifest.settingsSha256, 'Compiler settings SHA-256 mismatch')
assert.deepEqual(manifest.settings.optimizer, {enabled: true, runs: 1})
assert.equal(manifest.settings.viaIR, true)
assert.equal(manifest.settings.evmVersion, 'cancun')

console.log('Recompiling contracts with solc ' + solc.version() + '...')
const input = {
  language: manifest.language,
  sources: {[manifest.sourceName]: {content: source.toString('utf8')}},
  settings: manifest.settings
}
const output = JSON.parse(solc.compile(JSON.stringify(input)))
for (const item of output.errors ?? []) {
  if (item.severity === 'error') throw Error(item.formattedMessage)
}
const compiled = output.contracts[manifest.sourceName]
const names = Object.keys(compiled).filter(name => compiled[name].evm.bytecode.object).sort()
for (const records of [expected, abi, manifest.contracts]) {
  assert.deepEqual(Object.keys(records).sort(), names, 'Contract list mismatch')
}

for (const name of names) {
  const {evm, abi: compiledAbi} = compiled[name]
  const record = manifest.contracts[name]
  assert.equal(record.abiKey, name)
  assert.equal(record.runtimeKind, expected[name])
  assert.deepEqual(compiledAbi, abi[name], name + ' ABI mismatch')
  assert.equal(keccak256('0x' + evm.bytecode.object), record.bytecodeKeccak256, name + ' creation bytecode mismatch')
  assert.equal(keccak256('0x' + evm.deployedBytecode.object), record.runtimeKeccak256, name + ' runtime bytecode mismatch')
  assert.deepEqual(evm.deployedBytecode.immutableReferences, record.immutableReferences, name + ' immutable reference mismatch')
  console.log('PASS  ' + name + '  ' + record.runtimeKind)
}
const docs = read('docs/PROTOCOL.md').toString('utf8')
for (const domain of ['PP42/deploy/mainnet/v3','PP42/personal/mainnet/v3','PP42/ticket/root/v3']) {
  const digest = id(domain)
  const deploymentOnly = domain === 'PP42/deploy/mainnet/v3'
  assert.ok(source.includes('keccak256("' + domain + '")'), 'Missing domain in Solidity source — ' + domain)
  assert.ok(docs.includes(domain) && docs.includes(digest), 'Missing or inconsistent signing domain in documentation — ' + domain)
  assert.ok(compiled.Launchpad.evm.bytecode.object.includes(digest.slice(2)), 'Missing domain hash in factory creation bytecode — ' + domain)
  assert.equal(compiled.PersonalVault.evm.deployedBytecode.object.includes(digest.slice(2)), !deploymentOnly, 'Vault domain hash mismatch — ' + domain)
  console.log('PASS  ' + domain + '  ' + digest)
}
console.log('Launchpad runtime Keccak-256  ' + manifest.contracts.Launchpad.runtimeKeccak256)
console.log('All 7 contracts match the build manifest.')
if (process.argv.includes('--chain')) await verifyChain()
else console.log('Offline check only. Use --chain for read-only verification against X Layer.')

// Read a single recent block from both public endpoints. No account or private configuration.
async function verifyChain() {
  const {factory, governance, poolBuilder, issuanceAdmin, deploymentTx} = deployment
  const urls = ['https://rpc.xlayer.tech', 'https://xlayerrpc.okx.com']
  const registrationTx = '0x9a0ec4594e36e67e494945dc9389169f5bdea8f393076a6e6b8ec05347e5e516'
  const setupTx = '0x69a39f57577d69d6e5d74c07dd74028d9c23cf0da02a05087b18c8497c5fbb5b'
  const iface = Object.fromEntries(Object.entries(abi).map(([name, entries]) => [name, new Interface(entries)]))
  const sleep = ms => new Promise(resolve => setTimeout(resolve, ms))
  const clients = urls.map(url => async (method, ...params) => {
    assert.ok(['eth_chainId','eth_blockNumber','eth_getBlockByNumber','eth_getTransactionReceipt','eth_getCode','eth_call'].includes(method))
    for (let attempt = 0; attempt < 4; attempt++) {
      await sleep(attempt ? 800 * attempt : 95)
      const response = await fetch(url, {
        method:'POST', redirect:'error', signal:AbortSignal.timeout(15000),
        headers:{'content-type':'application/json'},
        body:JSON.stringify({jsonrpc:'2.0', id:1, method, params})
      })
      const reply = await response.json().catch(() => null)
      if (response.ok && reply?.id === 1 && !reply.error && reply.result != null) return reply.result
    }
    throw Error(url + ' did not return a usable ' + method + ' result')
  })
  const height = Math.min(...await Promise.all(clients.map(async rpc => {
    assert.equal(BigInt(await rpc('eth_chainId')), 196n)
    return Number(await rpc('eth_blockNumber'))
  }))) - 3
  assert.ok(Number.isSafeInteger(height) && height >= 79967923)
  const tag = toQuantity(height)
  async function check(rpc) {
    async function receipt(hash, n) {
      const r = await rpc('eth_getTransactionReceipt', hash)
      assert.equal(r.transactionHash, hash)
      assert.equal(Number(r.status), 1)
      assert.equal(Number(r.blockNumber), n)
      const block = await rpc('eth_getBlockByNumber', r.blockNumber, false)
      assert.equal(block.hash, r.blockHash)
      assert.equal(block.transactions[Number(r.transactionIndex)], hash)
      return r
    }
    function event(r, address, name, type) {
      const selector = iface[type].getEvent(name).topicHash
      const matches = r.logs.filter(log => getAddress(log.address) === address && log.topics[0] === selector)
      assert.equal(matches.length, 1, 'Unexpected event count for ' + name)
      return iface[type].parseLog(matches[0]).args
    }
    const readAt = (addr, type) => async (fn, ...args) => {
      const data = iface[type].encodeFunctionData(fn, args)
      const result = await rpc('eth_call', {to:addr, data}, tag)
      return iface[type].decodeFunctionResult(fn, result)[0]
    }
    const checkCode = async (addr, name, words = {}) => {
      // Compiler node IDs below belong to this pinned source and compiler only.
      const refs = compiled[name].evm.deployedBytecode.immutableReferences
      assert.deepEqual(Object.keys(refs).sort(), Object.keys(words).sort())
      const expected = getBytes('0x' + compiled[name].evm.deployedBytecode.object)
      for (const [key, offsets] of Object.entries(refs)) {
        for (const {start,length} of offsets) {
          expected.set(getBytes(zeroPadValue(words[key], length)), start)
        }
      }
      assert.equal(keccak256(await rpc('eth_getCode', addr, tag)), keccak256(expected), name + ' runtime mismatch')
    }
    const block = await rpc('eth_getBlockByNumber', tag, false)
    assert.equal(Number(block.number), height)
    const deploy = await receipt(deploymentTx, deployment.blockNumber)
    assert.equal(deploy.blockHash, deployment.blockHash)
    assert.equal(event(deploy, factory, 'DeploymentApproved', 'Launchpad')[0], issuanceAdmin)
    const created = await receipt(registrationTx, 79967538)
    const [owner, vault, number] = event(created, factory, 'Created', 'Launchpad')
    assert.equal(owner, issuanceAdmin)
    assert.equal(number, 1n)
    const setup = await receipt(setupTx, 79967923)
    const [signer, nonce, action] = event(setup, governance, 'Authorized', 'Governance')
    assert.deepEqual([signer, nonce, action], [issuanceAdmin, 0n, 0n])
    const initial = [issuanceAdmin, ...event(setup, governance, 'Configured', 'Governance')]
    await checkCode(factory, 'Launchpad')
    await checkCode(governance, 'Governance')
    await checkCode(poolBuilder, 'PoolBuilder', {4071:factory})
    await checkCode(vault, 'PersonalVault', {2003:owner, 2005:toBeHex(number), 2008:factory})
    const f = readAt(factory, 'Launchpad')
    const g = readAt(governance, 'Governance')
    const v = readAt(vault, 'PersonalVault')
    assert.equal(await f('issuanceAdmin'), owner)
    assert.equal(await f('poolBuilder'), poolBuilder)
    assert.equal(await f('governance'), governance)
    assert.equal(await f('vaultOf', owner), vault)
    assert.equal(await f('vaultAt', number), vault)
    assert.equal(await f('vaultId', vault), number)
    assert.equal(await f('predictVault', owner), vault)
    assert.equal(await v('owner'), owner)
    assert.equal(await v('factory'), factory)
    assert.equal(await v('number'), number)
    assert.equal(await g('factory'), factory)
    assert.equal(await g('configured'), true)
    const current = []
    for (let i = 0; i < 3; i++) current.push(await g('governors', i))
    for (const keys of [initial, current]) {
      assert.equal(new Set(keys).size, 3)
      assert.ok(!keys.includes(ZeroHash))
    }
    const epoch = await g('epoch')
    assert.ok(epoch >= 1n)
    if (epoch === 1n) assert.deepEqual(current, initial)
    const state = {
      height, blockHash:block.hash, factory, governance, poolBuilder, vault,
      initial, current, epoch:String(epoch), issuanceEnabled:await f('issuanceEnabled'),
      markets:String(await f('marketCount')), registeredVaults:String(await f('vaultCount'))
    }
    assert.equal((await rpc('eth_getBlockByNumber', tag, false)).hash, block.hash, 'Block changed during verification')
    return state
  }
  const [a, b] = await Promise.all(clients.map(check))
  assert.deepEqual(a, b, 'The RPC snapshots differ')
  console.log(JSON.stringify(a, null, 2))
  console.log('PASS  Two endpoints agree on the receipts, deployed code and governance state. Key custody was not tested.')
}
