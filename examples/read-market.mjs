// No network on import. The caller supplies a trusted RPC and independently
// confirmed factory address and founder fingerprint. Uses ethers 6.
import {Interface,ZeroAddress,ZeroHash,isHexString,getAddress,keccak256,toQuantity} from 'ethers'
import abi from '../docs/abi.json' with {type:'json'}
import manifest from '../docs/verify-contract.json' with {type:'json'}
export async function readMarket(provider,factory,founder,market,buy,amount,vault=ZeroAddress){
 const req=(method,...params)=>provider.request({method,params})
 if(BigInt(await req('eth_chainId'))!==196n || !isHexString(founder,32) || founder===ZeroHash ||
  !Number.isInteger(market)||market<1||typeof buy!=='boolean'||typeof amount!=='bigint'||amount<1n)throw Error('Invalid parameters or chain ID')
 const tag=toQuantity(await req('eth_blockNumber'))
 const check=(ok)=>{if(!ok)throw Error('On-chain verification mismatch')}
 const at=(to,key)=>{
  const iface=new Interface(abi[key])
  return async(fn,...args)=>{
   const raw=await req('eth_call',{to,data:iface.encodeFunctionData(fn,args)},tag)
   const out=iface.decodeFunctionResult(fn,raw)
   return out.length===1?out[0]:out
  }
 }
 factory=getAddress(factory)
 const match=async(addr,name)=>check(keccak256(await req('eth_getCode',addr,tag))===manifest.contracts[name].runtimeKeccak256)
 await match(factory,'Launchpad')
 const f=at(factory,'Launchpad')
 check(await f('issuanceAdmin')===founder.toLowerCase())
 const pool=await f('marketAt',market),governance=await f('governance')
 await match(governance,'Governance')
 const g=at(governance,'Governance'),p=at(pool,'CoinPool')
 check(pool!==ZeroAddress && await g('factory')===factory && await f('marketId',pool)===BigInt(market))
 const symbol=await p('symbol')
 check(await f('ticker',symbol)===pool&&await p('factory')===factory&&await p('platform')===governance)
 vault=getAddress(vault)
 const [received,gross,platformFee,issuerFee]=await p('feeQuoteFor',vault,buy,amount)
 const openingUntil=await p('openingUntil')
 const openingRoot=await p('openingRoot')
 const openingAllowed=await p('openingAllowed',vault) // Activated, never an unused eligibility lookup.
 const base=await p('openingTaxPpm')
 check(openingUntil>0n && openingUntil<=BigInt(tag)+5n && (!openingAllowed || openingRoot!==ZeroHash))
 check(base===(openingUntil>BigInt(tag)+1n?(openingUntil-BigInt(tag)-1n)*249975n:0n))
 const openingTaxPpm=buy&&!openingAllowed?base:0n
 const openingTax=(gross-gross*50n/10000n-issuerFee)*openingTaxPpm/1000000n
 check(platformFee===gross*50n/10000n+openingTax&&issuerFee===gross*await p('creatorTaxBps')/10000n)
 return {tag,vault,openingUntil,openingRoot,openingAllowed,requiresOpeningConsent:openingTaxPpm>0n,openingTaxPpm,openingTax,factory,governance,pool,symbol,buy,amount,received,gross,platformFee,issuerFee,
   mode:await f('marketMode',market),hidden:await g('hidden',market)}
}
