# PP42 v0.0.1 · Protocol specification

PP42 defines how personal vaults authorize transactions, how the main pool executes trades and how users withdraw assets. Websites, wallets and bots can integrate directly through the public ABI. **Before and after graduation, only vaults registered with the same factory can trade in the main pool.** Users can sign each trade with their primary key or sign a limited authorization once and submit a 42-byte single-use ticket for each subsequent trade.

The PP42 v0.0.1 factory is deployed on X Layer mainnet (chain ID 196) at `0x03bac9E91020F0fF1831C7d59665D082d0689BA5`. See the [deployment record](../deployments/196.json) for the transaction and child contracts. A deployed factory can have no markets. Read `marketCount()` and `issuanceEnabled()` before attempting an order or issuance. Verify the factory selected by any website, signer or bot independently. No independent security audit has been completed for this release.

- For an optional, separately hosted market and vault service, see the [HTTP API](API.md) and [OpenAPI specification](openapi.json). The contracts require no HTTP service.
- For direct on-chain integration, use the [contract ABI](abi.json), [Solidity source](../contracts/Launchpad.sol) and [build manifest](verify-contract.json). Any compatible EVM client and a local ML-DSA-65 signer will work. No dedicated SDK is required.
- Token names, icons and social links use [separate profile signatures](PROFILES.md). These signatures grant no trading permissions.

### PP42 v0.0.1 signature and commitment domains

The protocol is called Phase Protocol 42 (PP42). Operators choose their launchpad names and issuers choose their token symbols. The labels below are case-sensitive. Use the exact UTF-8 bytes with no trailing spaces or newlines. Signers and bots should verify both the label and its Keccak-256 digest.

| Purpose | Label | Keccak-256 |
| --- | --- | --- |
| Deployment approval | `PP42/deploy/mainnet/v3` | `0xee9ef2e06fe17dd99c2fd23a28264a336306d044296353cfe0697edf98673d0d` |
| Vault primary signatures and preauthorizations | `PP42/personal/mainnet/v3` | `0x3357e0e913256aee1028e39802e331feac1322edb586d71645b8fda48643c1ef` |
| Ticket root commitment | `PP42/ticket/root/v3` | `0xa7dfa4c9e3fd569852536454ad01952bdf20e42468cf2d16772409f6ee1fc2df` |

The public release name `v0.0.1` does not enter any signature. Use the domain labels above, the governance domain `PP42/governance/7` and the [profile message format](PROFILES.md) exactly as specified. Do not rename signed fields or identifiers in existing backup files. Pin the factory, vault and session before creating ticket commitments. A vault checks each slot's root only on first use, so a successful session opening cannot confirm that every ticket will redeem.

**Every new token is subject to an opening tax. At issuance, the issuer may designate up to 12 exempt vaults. The list is then fixed.** Counting the issuance block as block 1, the rates for buyers without an active exemption are **99.99%, 74.9925%, 49.995%, 24.9975% and 0%**. The pool first deducts the 0.5% platform fee and the selected issuer tax from the gross amount. The opening tax applies to the remainder and goes to the platform treasury. Only regular fees apply to buys from block 5 onward, sells at any time and buys that successfully use an exemption. The opening rules also apply when the issuer tax is zero.

Operations 11 and 16 allow the issuer to commit to a Merkle root at issuance. A zero root means no exemptions. Anyone can inspect the root, activation events and fees on-chain. The opening tax requires a separate primary signature for operation 15. Ordinary primary orders and single-use tickets cannot authorize it. Clients without that explicit consent path should wait for the tax to expire and request a fresh quote.

## 1. Main pool and external markets

Each market's `CoinPool` tracks both token balances and main pool reserves. The factory's `marketAt(id)` returns the pool address. Graduation preserves this address. Once `graduated()` returns true, it stays true.

| Operation | Before graduation | After graduation |
| --- | --- | --- |
| Trade in the main pool | Via a PP42 vault using a primary signature or a ticket | Same vault requirement |
| Transfer tokens out of a vault | Primary signature, only to another vault registered with the same factory | Primary signature, to a nonzero address such as an ordinary wallet, subject to the rules below |
| ERC-20 transfers and approvals | `transfer`, `approve` and `transferFrom` disabled | Enabled, with the rules below for designated external pools during the protection period |
| Add or remove main pool liquidity | Disabled | Requires a vault primary signature. Internal LP shares can move only between registered vaults. |

Supply is fixed at 1 billion tokens with 18 decimals. Graduation occurs when the main pool's `cash` first reaches 80 OKB after fees. The threshold corresponds to 80 OKB and 200 million tokens, with the initial LP shares credited to the zero address. When a buy crosses the threshold, the pool prices the excess under the post-graduation constant-product rule, so actual balances may move past the threshold. Pricing and liquidity calculations use `cash()` and `inventory()`. **Sending tokens directly to the pool contract does not execute a trade or add usable liquidity.**

After graduation, holders can use a primary signature to transfer tokens to an ordinary wallet and access external markets. Vaults have no operation for granting ERC-20 allowances to third-party routers. To return tokens, use the personal vault as the recipient. A deposit does not increase the current session's ticket-based sell allowance. External pools have their own trades, fees and liquidity. Transferability does not guarantee an external market or a majority share of liquidity or volume for the main pool.

### 1.1 External pool protection and issuer tax

**Operations 2, 11 and 16 use a 30-day protection period.** For operations 12 and 13, issuers can sign a duration in whole seconds from 0 to 31,536,000, subject to the issuance policy. Zero disables protection. The duration, tax rate and protected addresses are fixed at issuance. Neither the platform nor the issuer can extend protection. Vault ticket authorizations have independent limits.

The issuance transaction emits `ProtectionConfigured(duration)`. If the duration is positive, graduation emits `ProtectionStarted(until)` and sets `protectionUntil` to the graduation block's `block.timestamp` plus `protectionDuration`. Protection expires automatically at that second, without another transaction or administrative action. With a zero duration, no protected addresses are registered and the expiry remains zero. Main pool trades and LP operations are independent of these external transfer rules.

| Token transfer after graduation | Zero issuer tax | Nonzero issuer tax |
| --- | --- | --- |
| Ordinary wallet to wallet, or between a personal vault and an ordinary wallet | No tax | No tax |
| A designated pool sends or receives tokens during protection | Nonzero transfers blocked | The issuer's vault receives the issuer tax in tokens, deducted from the gross transfer |
| Transfer to or from a designated pool after expiry, or any other external pool at any time | Unrestricted by this rule | No external pool tax |

The token contract checks the actual sender and recipient of each token movement via `transfer`, `transferFrom` and vault `send`. If either endpoint is a designated pool, the same rules apply to swaps, liquidity additions and removals, and direct transfers. Creating an empty pool or calling `approve` alone does not trigger them. A transfer between two designated pools is taxed once. In a multi-transfer transaction each transfer is evaluated separately. The external pool tax equals `floor(amount × creatorTaxBps / 10000)`. A nonzero tax emits `ExternalTaxPaid(from,to,recipient,gross,tax)`. The main pool platform fee does not apply externally. DEX fees are separate.

On X Layer, PP42 v0.0.1 covers only pairs of the issued token and [WOKB](https://web3.okx.com/onchainos/dev-docs/xlayer/developer/build-on-xlayer/contracts) on [Uniswap V2](https://developers.uniswap.org/docs/protocols/v2/deployments) and the four [Uniswap V3](https://developers.uniswap.org/docs/protocols/v3/deployments/v3-xlayer-deployments) fee tiers `100 / 500 / 3000 / 10000`. Addresses are precomputed using the CREATE2 rules in `XLayerPairs.pair`. A listed address does not establish that a pool exists or has liquidity. Other DEXs, quote assets and fee tiers are outside the scope of this rule.

At the same block, read `graduated()` and `protectionInfo()`, call `poolRestricted(account)` for both endpoints to check whether a nonzero transfer would be blocked, and query `externalTaxBps(from,to)` for the applicable rate. The static list lookup `protectedPool(account)` can still return true after expiry. See the [API field definitions](API.md). The execution block determines the actual result.

Withdraw to an ordinary wallet first, then use a compatible external DEX. Withdrawal forms should warn users before sending tokens to a designated pool. Direct transfers do not earn LP shares. Tokens with a nonzero issuer tax have fee-on-transfer behavior on covered routes during protection. [Standard Uniswap V3 routers do not support these tokens](https://developers.uniswap.org/docs/protocols/v3/concepts/unsupported-tokens). [Some V2 swap paths do](https://developers.uniswap.org/docs/protocols/v2/guides/troubleshooting). Never present estimated net amounts as a guarantee that a trade or liquidity deposit will succeed.

## 2. Verify the factory, pools and vaults

1. Pin the factory address and issuance administrator's public key fingerprint using a trusted independent deployment record. Use the [build manifest](verify-contract.json) to check the compilation output. Verify the instance details in the [deployment record](../deployments/196.json) separately on-chain. Never select the factory from token descriptions, URL parameters or quote responses.
2. Fetch the contract source and ABI and check their SHA-256 hashes against the manifest. Use the exact solc version in the manifest. Put the source under `Launchpad.sol` in the Standard JSON `sources` object and compile with the unchanged `settings`. Compute Keccak-256 separately for creation and runtime bytecode and match each contract by name against the manifest.
3. Confirm that `eth_chainId` is 196 and pin a block height. At that height, compare the Keccak-256 hash of the factory's `eth_getCode` result with `Launchpad.runtimeKeccak256`, then check `issuanceAdmin()`. The `issuanceEnabled()` switch controls issuance of new markets.
4. Confirm that `marketAt(id)` and `ticker(symbol)` return the same nonzero address and that `pool.factory()` points to the expected factory. Check `poolBuilder().registry()`, the pool's `creator()`, `platform()` and `creatorTaxBps()`. For `runtimeKind=template`, verify every immutable value before zeroing the byte ranges in `immutableReferences` and comparing the template hash. The deployed code of `PublicTable` is a single zero byte followed by the session commitment table. Check each instance separately.
5. The vault's `owner` is the Keccak-256 hash of the raw 1,952-byte ML-DSA-65 public key. Check `vaultOf(owner)`, `predictVault(owner)`, `vaultAt(number)` and the reverse mapping `vaultId(vault)`. Then read `factory()`, `owner()` and `number()` on the vault. A code match confirms the implementation only. Verify deployment identity and permissions separately.

### Verify the factory deployment receipt

Use [the deployment record](../deployments/196.json) to check this transaction on X Layer mainnet.

1. Call `eth_getTransactionReceipt` with `deploymentTx`. Confirm success (`status = 0x1`) and match the transaction hash, block number and block hash to the record.
2. The outer transaction called the deployer at `0xba5ed099633d3b313e4d5f7bdc1305d3c28ba5ed`. The deployer created the factory during execution, so the top-level receipt has `contractAddress = null`. The transaction’s `to` address identifies the deployer.
3. Filter the receipt logs by the recorded `factory` address. Decode `DeploymentApproved` using the [Launchpad ABI](abi.json) and check that `admin` matches `issuanceAdmin` in the record.
4. Complete the runtime code and ownership checks above. Verify that the factory returns the recorded `poolBuilder()` and `governance()` addresses and that `PoolBuilder.registry()` and `Governance.factory()` both return the same factory.

### Read-only example

This example reads a main pool using ethers 6 and an EIP-1193 provider. Pass the parsed ABI file as `abi` and the verified `factory`, `issuanceAdmin` and factory `runtimeKeccak256` as fields of `trusted`. Supply an issued market ID from the registry. The default ID of 2 is illustrative. The example never requests account access, signatures or broadcasts.

```js
import {getAddress, Interface, keccak256, parseEther, ZeroAddress} from 'ethers'

export async function preview(provider, abi, trusted, id = 2, vault = ZeroAddress) {
  const rpc = (method, ...params) => provider.request({method, params})
  if (BigInt(await rpc('eth_chainId')) !== 196n) throw Error('Chain ID mismatch')
  const tag = await rpc('eth_blockNumber')
  const factory = getAddress(trusted.factory)
  const code = await rpc('eth_getCode', factory, tag)
  if (code === '0x' || keccak256(code) !== trusted.runtimeKeccak256) throw Error('Factory code mismatch')
  const at = (to, definition) => {
    const codec = new Interface(definition)
    return async (name, ...args) => {
      const data = codec.encodeFunctionData(name, args)
      const raw = await rpc('eth_call', {to, data}, tag)
      return codec.decodeFunctionResult(name, raw)
    }
  }
  const registry = at(factory, abi.Launchpad)
  const [admin] = await registry('issuanceAdmin')
  if (admin !== trusted.issuanceAdmin.toLowerCase()) throw Error('Administrator fingerprint mismatch')
  const [pool] = await registry('marketAt', id)
  if (pool === ZeroAddress) throw Error('Pool has not been issued')
  const coin = at(pool, abi.CoinPool)
  const [symbol] = await coin('symbol')
  if ((await coin('factory'))[0] !== factory || (await registry('ticker', symbol))[0] !== pool)
    throw Error('Pool registration mismatch')
  const input = parseEther('0.01')
  const [received, grossOKB, platformFee, creatorFee] = await coin('feeQuoteFor', getAddress(vault), true, input)
  const [ppm] = await coin('openingTaxPpm')
  const [allowed] = await coin('openingAllowed', getAddress(vault))
  if (ppm > 0n && !allowed) throw Error('Wait for zero opening tax and refresh the quote before a regular buy')
  const minimum = received * 9950n / 10000n
  if (minimum === 0n) throw Error('Minimum output is below one base unit')
  return {tag, pool, symbol, input, received, minimum, grossOKB, platformFee, creatorFee}
}
```

Amounts are integers in the smallest unit. For `feeQuote(buy, amount)`, the input is OKB on buys and tokens on sells. The regular platform fee is 50 basis points (0.5%). At issuance the issuer tax is fixed at zero or 100 to 1,000 basis points (1% to 10%). Both charges are paid in OKB. Each is rounded down separately using `grossOKB × rate in basis points ÷ 10000`. The net amount buys tokens or is paid out in OKB on a sale. Ordinary ERC-20 transfers incur neither main pool charge. Network fees are separate.

## 3. Vault registration and per-transaction primary signatures

For a new vault, call `create(owner)` on the factory to create an empty vault, or `register(owner, openData)` to register and authorize in one transaction. For the latter, use `predictVault(owner)` to determine the signing target. Supply the complete calldata for the vault's `submit` as `openData`. The initial nonce must be 0, the operation must be Open or OpenFlex and `walletOnly=true` is required. For existing vaults, reread the nonce before each primary signature. Confirm the chain, factory, vault, action, amount, recipient and deadline block.

PP42 v0.0.1 uses the three PP42 domains listed above. Here, `H` denotes Keccak-256 and domain strings use UTF-8. Encode `args` for the chosen operation using standard ABI encoding, then construct the digest as follows.

```text
DOMAIN = H("PP42/personal/mainnet/v3")
digest = H(abi.encode(
  bytes32 DOMAIN, uint256 chainId, address vault, bytes32 owner,
  uint256 nonce, uint64 deadline, uint8 op, bytes32 H(args)
))
```

Sign the 32-byte digest directly with ML-DSA-65 on the local device. Pass the public key and 3,309-byte signature to the vault's `submit(nonce, deadline, op, args, pk, sig)`. The deadline is a block number. The wallet submitting the outer transaction separately confirms the chain, destination, calldata, attached value and network fee. Set `msg.value` to zero for `submit` except for the payable buy operations 8, 14 and 15, which require the exact buy amount.

In this table, `M` expands to two consecutive arguments, `uint32 market, address pool`, which must match the verified registry entry. Express amounts, shares and price limits in base units.

| op | Operation | ABI field order for `args` |
| --- | --- | --- |
| 0 | Open, authorize fixed presets | `Rules, bytes table, address payout` |
| 1 | Cancel the current session | Empty byte string `0x` |
| 2 | Issue with the default 30-day protection period | `string symbol, uint16 taxBps` |
| 3 | Trade, buy from vault balance | `M, bool buy=true, uint256 amount, uint256 minimum` |
| 3 | Trade, sell with a primary signature | `M, bool buy=false, uint256 amount, uint256 minimum, address payout` |
| 4 | Add liquidity to the main pool | `M, uint256 value, uint256 maxCoins, uint256 minShares` |
| 5 | Remove liquidity from the main pool | `M, uint256 shares, uint256 minCash, uint256 minCoins` |
| 6 | Transfer tokens or internal LP shares | `M, address to, uint256 amount, bool shares` |
| 7 | Withdraw OKB and close the remaining authorization | `address to, uint256 amount` |
| 8 | WalletBuy, pay for each buy from the outer wallet | `M, uint256 amount, uint256 minimum`, attach `amount` |
| 9 | OpenFlex, authorize variable buy amounts | `Rules, bytes table, address payer, uint128 minBuy, uint128 maxBuy` |
| 11 | LaunchOfficial, launch the first market and enable public issuance | `string symbol, uint16 taxBps, bytes32 openingRoot` |
| 12 | IssueTimed, specify the external pool protection period | `string symbol, uint16 taxBps, uint32 protectionDuration` |
| 13 | IssueMode, use an additional registered mode | `string symbol, uint16 taxBps, uint32 protectionDuration, uint32 modeId, address policy, bytes32 codeHash` |
| 14 | OpeningBuy, time-limited buy with proof of exemption | `M, uint256 amount, uint256 minimum, bytes32 openingHash, bytes32 salt, uint8 index, bytes32[4] siblings`, attach `amount` |
| 15 | AcceptOpeningTaxBuy, explicitly accept the opening tax for a nonexempt buy | `M, uint256 amount, uint256 minimum`, attach `amount` |
| 16 | IssueWithOpening, submit an exemption commitment in standard mode | `string symbol, uint16 taxBps, bytes32 openingRoot, address expectedPool` |

To launch with a 30-day protection period, a client using operation 12 for standard issuance or operation 13 for an additional mode signs `2592000` seconds. The duration can be set only when preparing the issuance signature. Changing any parameter requires a fresh signature. Operation 2 uses the contract's built-in 30-day duration. Token profile signatures cannot change contract parameters. Check the factory's `Issued` event and the new pool's `ProtectionConfigured` event in the same receipt, then read `creatorTaxBps` and `protectionInfo`.

The [HTTP quote endpoint](API.md#quotes) only returns estimates. It never submits a trade. For `mode=direct` and `requiresOpeningConsent=false`, the quote name `fullBuy` corresponds to vault operation 8 and `fullSell` to operation 3 with `buy=false`.

When `requiresOpeningConsent=true`, the response is a preview. The fields `op`, `minimum` and `bps` are null. Do not use operation 8 for that buy. Wait for the opening tax to reach zero and request a new quote, or explicitly accept the tax with a separate primary signature for operation 15. A first exempt buy uses a proof and operation 14 as described in [opening fees](#opening-fees-for-each-new-pool).

The vault holds purchased tokens. Each successful main pool sale sends its net OKB to the owner-approved address in the same transaction as the trade. After graduation, use operation 6 with `shares=false` to withdraw tokens to an ordinary wallet. Use operation 7 to withdraw OKB. Sales with a primary signature, outbound token transfers and liquidity additions reduce the current session's ticket-based sell allowance accordingly.

### Wallet settlement on sales

The primary key signs the exact sale recipient. For operation 3, the argument length is 192 bytes on a sale and 160 bytes on a buy. For fixed sessions, append the address to operation 0. For operation 9, the signed `payer` is also the recipient. The table offsets for operations 0 and 9 are 544 and 608 bytes respectively. Use standard ABI encoding. The 42-byte record does not change.

The contract rejects the zero address and the signing vault itself. Clients should default to the user's connected wallet and show the full checksummed destination before authorization. For a ticket sale, read `saleRecipient()` with the active epoch. Changing connected accounts cannot redirect funds. To change the session destination, close or expire the session and sign another one. A separately signed sale does not change the session recipient.

After the pool computes regular fees, the vault forwards the exact net output and emits `SalePaid(uint32 indexed market, address indexed recipient, uint256 amount)`. Both externally owned accounts and contract wallets that accept native OKB can receive funds. The amount excludes the wallet's gas expense. It never includes other vault balances, issuer revenue or LP proceeds. A sale does not invoke withdrawal or cancel the session. Failure to receive OKB reverts the entire individual sale, including its token movement, charges and ticket consumption. In a factory batch a reverted item may emit `Skipped` while other items settle. A price or allowance miss can consume a ticket without settlement.

The owner must control the wallet independently. A signed address is a payment instruction. It does not prove who holds the wallet keys or change the wallet's signing algorithm. Funds received by an ordinary wallet follow its own security model.

### Withdrawing OKB without a website

A personal vault can pay out its own OKB balance even when issuance is closed. The owner needs access to their local signing key, a working X Layer RPC and a wallet to pay gas. Keep a recoverable backup and its password separately. The protocol requires no administrator approval for this operation. This repository provides the contract interface and signing specification. It does not include a standalone withdrawal application.

1. Verify the vault and owner as in section 2. Read the vault's native balance and `nonce()` at the same block. Choose a deadline block.
2. Use operation 7 with `args = abi.encode(address recipient, uint256 amount)`, where the amount is positive, in wei and no greater than the vault balance. The recipient must be nonzero, different from the vault and able to accept OKB.
3. Review the amount, address and deadline before signing the vault digest above with the owner's ML-DSA-65 key. A ticket cannot sign a withdrawal. An offline signer still needs a client to prepare the request and broadcast the signed calldata.
4. Send the signed `submit` call to the personal vault with zero attached OKB. Check receipt success and the vault's `Withdrawn` event for the expected recipient and amount. A successful withdrawal closes any remaining ticket authorization. Token transfers use operation 6 and follow the graduation rules in section 1.

The public release name alone cannot identify a vault. Verify its factory address and code before signing. Keep private keys, backup files and passwords off RPC and HTTP services.

## 4. Limited preauthorization and 42-byte tickets

The `Rules` ABI tuple has the following field order.

```text
(uint128 budget, uint128 cap, uint32 first, uint16 count, uint16 limit,
 uint64 until, uint128[4] amounts, uint128[4] minima, bool walletOnly)
```

- `budget` caps total purchases in the session. `cap` limits cumulative purchases per pool. Both must be positive and `cap <= budget`. Selling does not replenish the buy budget.
- A session covers up to 64 consecutive markets starting at `first`, allows at most 256 redemptions and sets `until` no later than 3,600 blocks after the opening of the session. The range may include future market IDs. Verify the pool, symbol and tax rate before trading.
- Each market has four slots, two buy presets followed by two sell presets. Each slot allows up to 16 redemptions. The slot formula is `slot = 4 × (market − first) + preset`, with a zero-based `preset`.
- The standard fixed `amounts` are 0.00001 and 0.00002 OKB, then 350 and 700 tokens. The corresponding `minima` are 340 and 680 tokens, then 0.0000075 and 0.000015 OKB. For variable buys, the first two minima are 20 and 40 tokens. Convert all values to base units with 18 decimals. Verify the actual on-chain parameters before using an existing session.
- OpenFlex requires `walletOnly=true`, a nonzero payer address and `0 < minBuy <= amount <= maxBuy <= cap` per buy. The minimum output at execution is the greater of `minOut` and `ceil(amount × minima[0] / amounts[0])`. Ticket-based sales are limited to the remaining `sellable(epoch, market)` from ticket purchases in this session and cannot exceed the actual balance.

### Construct, release and submit tickets

Generate an independent random 32-byte seed locally for each slot. Apply H 16 times in succession to obtain the slot root. Concatenate the following 32-byte commitments in slot order to form `table`, whose length is `count × 4 × 32` bytes. Use the next session number for `epoch`, equal to the current value plus one.

```text
ROOT_DOMAIN = H("PP42/ticket/root/v3")
commitment = H(abi.encode(
  bytes32 ROOT_DOMAIN, uint256 chainId, address factory, address vault,
  uint32 epoch, uint16 slot, bytes32 root
))
```

After verifying `active()`, `session()`, payer, limits and slot state, read `i = used(epoch, slot)`. When `0 <= i < 16`, apply H to the slot seed `15 − i` times in succession to obtain the value to release. Pack the following four fields in big-endian order for a total of 42 bytes.

| Vault number | Session epoch | Slot index | Released value |
| --- | --- | --- | --- |
| 4 bytes | 4 bytes | 2 bytes | 32 bytes |

For fixed presets, call `redeem(record)` on the vault. Standard ABI calldata is 132 bytes. For `walletOnly` buys, attach the exact preset amount. For variable buys, the designated payer calls `redeemFlex(record, minOut)` with the selected OKB amount. This uses 164 bytes of calldata. Both lengths exclude the outer transaction envelope. The 42-byte figure covers just the ticket.

Process each slot sequentially. Confirm the previous redemption before releasing another ticket for that slot. Fixed-preset tickets have no restriction on who can submit them. Keep unused tickets and responses awaiting submission confidential. Keep seeds, private keys, backups, passphrases and complete session material out of websites, HTTP services, remote bots and logs.

## 5. Confirm trades and handle retries

1. Refresh the quote and simulate against the latest state before submitting. On a network timeout, keep the original transaction hash. Check the transaction, block, calldata and receipt before considering another submission. Never retry automatically.
2. Check receipt status, emitting contracts, vault, market, amount and minimum output. Expect `Signed` for primary signatures and `Consumed` with the correct session and slot for ticket redemptions. A fill must also have `Swap` and `FeesPaid` from the main pool. Verify actual output and fees. For each filled sale, also match the vault’s `SalePaid` market, approved recipient and exact net amount to the pool’s `Swap.received`. In a batch, reconcile each call separately in log order. Transaction success alone does not establish settlement.
3. If `Consumed.filled=false`, the ticket was consumed without a fill. When a buy with attached funds cannot fill, the call reverts and the ticket may remain valid. After a revert or uncertain outcome, recheck `used`, `cursor`, `remaining` and balances before deciding whether to retry.
4. Successful cancellation, a successful OKB withdrawal or exhaustion of the redemption count closes the authorization. It expires once the block number exceeds `until`. Disconnecting the wallet, closing the page or clearing local data leaves the on-chain authorization in place.

## 6. Issuance and governance

### Deployment and initialization

The deployment device verifies the code locally and generates ML-DSA-65 approval for deployment. The constructor signature covers the Keccak-256 hash of the `PP42/deploy/mainnet/v3` domain, the chain ID, the actual caller of the constructor, the predicted factory address, the initialization code hash, the initial issuer's fingerprint and the deadline block. The [deployment record](../deployments/196.json) identifies the approved instance. The account paying for deployment gains no management authority from paying gas.

- The factory creates the pool builder and governance contracts at CREATE nonces 1 and 2, respectively. Verify the bindings in both directions, the code, the initial issuer's fingerprint and all three governors. The governance address also maintains a separate platform fee ledger.
- The fingerprint of initial issuer A is fixed in `issuanceAdmin()`. Only the original deployer A's ML-DSA-65 primary key can approve platform fee withdrawals. A appoints B and C once before the first launch. All three fingerprints must be distinct. The factory cannot verify that each new key has a usable backup. Each holder should independently restore and verify their key before appointment.
- A's personal vault uses operation 11 to create the first market and enable public issuance in the same transaction. The final argument is a fixed-length exemption root. A zero root means the pool grants no exemptions and the tax schedule still applies. Only Governance can change the issuance switch afterward. Legacy operation 10 is disabled. Replacing A's governance seat does not transfer the initial issuer's vault, issuer tax or right to withdraw platform fees.
- Read `configured()` and `governors(0)`, `governors(1)`, `governors(2)` on Governance at the same block. At initialization, check the `Configured(b,c)` event against the intended public fingerprints. Only A signs the initialization. This event cannot establish that B and C can each restore or use their keys. Historical launch fingerprints and issuance switch logs cannot establish current membership. Check the governance contract's `Authorized` or `Executed` event alongside the corresponding factory events in the same receipt.

Governance actions 1 through 6 require both a completed configuration and at least one issued market. A configured factory with zero markets is waiting for the first launch. To verify readiness before issuance, each signer should independently restore their backup locally and compare the full public fingerprint with their assigned seat.

### Opening fees for each new pool

Each market starts counting at its own issuance block. Operations 2, 12 and 13 do not set an exemption list. A may choose the root for the first official token using operation 11. For later public launches, operation 16 lets issuers choose a root in standard mode with the default 30-day external pool protection period. The issuer, the platform and vaults with active exemptions in other pools receive no automatic exemption. The main pool opening tax and the post-graduation issuer tax on designated external pools are calculated separately.

#### Submit an exemption list through an integration

1. At a single block height, check the factory, `issuanceEnabled()`, standard mode status, `poolBuilder()` and `marketCount()`. Verify `vaultId(vault) != 0` with this factory for each participant. Use personal vault contract addresses in the list. Predict the new pool with ethers 6 using `getCreateAddress({from: builder, nonce: count + 1n})`, where count is the current market count as a bigint.
2. Compute the root for this pool using the rules below. The full arguments for operation 16 are `abi.encode(string symbol, uint16 taxBps, bytes32 root, address expectedPool)`. The issuer signs with the vault's primary key as described in section 3 and submits to their own PersonalVault with zero attached value. If another issuance executes first and the actual pool address differs, the entire transaction reverts. Read the market count again, recalculate the pool address, root and proofs, then sign again.
3. Verify the issuing vault, pool address, symbol and ID in the factory's `Issued` event. Check the pool's issuer tax, `openingUntil` and root. For a nonzero root, also check the pool's `OpeningCommitted` event and `openingHash`. The only valid commitment is the one supplied at issuance. Entries cannot be added, removed or replaced afterward. The REST quote service does not need the list.
4. The contract verifies submitted proofs against the root. The root alone cannot establish the number of participants or whether they received their proofs. Before a trade, clients should tell buyers whether an exemption root is present, the current rates, where fees go and the expected output.

#### Merkle commitment to eligibility

1. Operation 11 uses `abi.encode(string symbol, uint16 taxBps, bytes32 root)` for its arguments. Operation 16 uses the encoding above. For a nonzero root, the new pool emits `OpeningCommitted(root)` and stores `openingRoot` and `openingHash = keccak256(args)`. A zero root leaves both values at zero and emits no commitment event. In both cases the pool's `openingUntil` is the issuance height plus 5.
2. The tree has 16 positions. Only indices 0 through 11 are eligible, allowing up to 12 exempt vaults. Use an independent random 32-byte salt locally for each member and assign positions randomly. Fill empty positions with independent random values. The root cannot establish the exact membership count or prove that every position is valid. Trade counts and amounts remain subject to user authorization, balances and slippage limits.
3. Each leaf is `keccak256(abi.encode(uint256(196), address(pool), address(vault), bytes32(salt), uint256(index)))`. At each level, compute `keccak256(abi.encode(bytes32(left), bytes32(right)))` in left-to-right order. Do not sort the hashes. A proof contains four siblings from the leaf upward. Read the four least significant bits of the index from lowest to highest. A zero bit puts the current node on the left and a one bit puts it on the right.
4. Use operation 14 for the first exempt buy. Its arguments occupy 11 static ABI words, or 352 bytes. The vault's ML-DSA-65 identity must sign the market, pool, amount, minimum output, issuance terms and proof. Only vaults registered with this factory can use this path. On first successful activation, the pool records `openingAllowed(vault)=true` and emits `OpeningReserved(vault)`. A reverted buy also reverts the activation. Subsequent ordinary buys by this vault in the same window pay only regular fees. Each use of operation 14 still needs its own signature and corresponding proof.
5. A value of `openingAllowed=false` means the vault has not successfully activated an exemption. It does not establish that the vault was omitted from the commitment. `feeQuoteFor` quotes an ordinary trade based on current activation status. For the first operation 14 buy, calculate the expected output separately using only regular deductions. An ordinary buy never converts automatically to operation 15. Vaults without a submitted proof can simply wait until block 5.
6. The launch input and events do not list unused member addresses, salts or proofs. Proof transactions, participating vaults and actual charges can be verified historically. Even failed submissions can leave public inputs. Registered vault addresses are themselves public. A Merkle proof does not conceal outer payments, address lookups, network requests or relationships between transactions. Never upload a complete local proof file to the quote API.

Let N be the issuance block for the pool. The contract uses `block.number` at execution. Preconfirmation, signing and submission times do not determine the tax.

| Execution block | Opening tax on buys without active exemption | openingTaxPpm() | Ordinary buys allowed for | Operation 14 for eligible vaults |
| --- | --- | --- | --- | --- |
| N | 99.99% | 999900 | Activated vaults | Available |
| N+1 | 74.9925% | 749925 | Activated vaults | Available |
| N+2 | 49.995% | 499950 | Activated vaults | Available |
| N+3 | 24.9975% | 249975 | Activated vaults | Available |
| N+4 | 0% | 0 | All vaults | Available |
| N+5 onward | 0% | 0 | All vaults | Expired |

Operation 14 expires at `openingUntil=N+5`. The flag `openingActive()` indicates whether the operation is still within its window. Block 5 remains inside that window with a zero opening tax. External pool protection after graduation follows its own schedule.

Calculate all amounts in wei. For a gross buy amount g, the base platform fee is `floor(g × 50 / 10000)` and the issuer tax is `floor(g × creatorTaxBps / 10000)`. Round each down separately, then subtract both from g to get the remainder r. Only buys explicitly accepting the applicable opening tax incur the additional `floor(r × openingTaxPpm / 1000000)`. The net amount after all three charges determines how many tokens the buyer receives. For a 1 OKB buy in the issuance block with zero issuer tax and no exemption, the regular platform fee is 0.005 OKB, the opening tax is 0.9949005 OKB and **only 0.0000995 OKB goes into the pricing curve**.

Use `feeQuoteFor(vault,buy,amount)` at a consistent block height. The older `feeQuote` and `quote` functions use the caller's address. A quote for the default zero address cannot represent an exempt vault. Both the returned `platformFee` and the platform amount in `FeesPaid` already include the opening tax. The separate `OpeningTaxPaid(vault,tax)` event itemizes that same amount. Do not add it twice during reconciliation. Check total platform revenue against `Governance.Credited`.

Operation 15 requires a separate ML-DSA-65 primary signature. It executes only for a vault without an active exemption, with a positive opening tax and a buy of at least 10,000 wei. The signature binds the input amount and minimum output. The execution block sets the actual rate. The signature does not lock in the quoted block. Clients should display the maximum rate, estimated tax and minimum output. Never automatically convert an ordinary trade into operation 15. Ordinary primary signatures and tickets cannot authorize the opening tax. Failed calls may still cost gas. Prefer waiting until the tax reaches zero. Operation 14 must match the issuance terms and exemption list and never converts into an ordinary buy after expiry.

Other buyers can still trade between initial orders. This mechanism guarantees neither execution order nor a fill for every order. A single transaction can create market #1 and enable public issuance. Every subsequent market uses its own issuance height and list root.

### Main pool fees

Each main pool fill emits `CoinPool.FeesPaid`. A nonzero platform fee also emits `Governance.Credited`. The issuer's personal vault receives any issuer tax directly. Calculate the withdrawable amount as `totalFees()` minus `totalWithdrawn()`. Use the ledger even if the native asset balance differs. Original deployer A can withdraw up to this amount in OKB using governance action 2. Check `Withdrawn` for the recipient and amount and confirm the transaction receipt. The platform cannot withdraw user assets. Existing main pools have no fee adjustment function. If A permanently loses the key and recovery material, platform fees become inaccessible. Replacing the first governance seat leaves this signing authority unchanged.

### Governance authorization

Governance and personal vault signatures use separate domains, targets and nonces. The public key is the raw 1,952-byte key. After the governor signs the following 32-byte digest, any gas-paying wallet can relay the complete `authorize(seq, deadline, action, args, pk, sig)` call. The deadline is the last valid block.

```text
signer = H(pk)
seq = Governance.nonces(signer)
digest = H(abi.encode(
  bytes32 H("PP42/governance/7"), uint256 196, address governance,
  bytes32 signer, uint256 seq, uint64 deadline, uint8 action, bytes32 H(args)
))
```

| Governance action | ABI-encoded arguments | Authority |
| --- | --- | --- |
| 0 Initialize | bytes32 B, bytes32 C | Initial issuer A, once |
| 1 Pause new issuance | Empty | Any current governor |
| 2 Withdraw platform fees | address to, uint256 weiAmount | Original deployer A alone |
| 3 Propose | uint8 kind, bytes data | Any governor |
| 4 Approve | uint256 proposalId | A different governor |
| 5 Veto | uint256 proposalId | Any current governor except the subject of their own key replacement |
| 6 Create a fixed-rate policy | string label, uint16 rateBps | Any governor. Creation leaves the policy inactive. |

One governor submits a proposal and another must approve it within 7 days. The `instant(kind)` flag identifies upgrade proposals of kinds 1, 2, 5 and 6. The second approval and execution occur in one transaction. Check the `Seconded` and `Executed` events and matching proposal IDs at the same governance address. If changed execution conditions cause a revert, the second approval reverts too. Verify the target code, parameters and effects before signing. Proposals are public from their first on-chain submission. There is no privacy or ordering guarantee.

Other proposals require a separate `execute(id)` call. The earliest execution time, eta, is calculated from the on-chain Unix timestamp in seconds at the second approval. The execution window lasts 7 days from eta. Anyone can pay to execute an approved non-instant proposal, with no ability to change approved arguments. The contract checks each ML-DSA-65 signature independently.

| kind | data | Execution condition |
| --- | --- | --- |
| 0 Resume issuance | Empty | Separate call immediately after two approvals |
| 1 Register mode | address policy, bytes32 codeHash | Same transaction as the second approval |
| 2 Enable or disable mode | uint32 modeId, bool enabled | Same transaction as the second approval |
| 3 Disabled | None | No authority to replace the platform fee signer |
| 4 Replace governor | uint8 seat, bytes32 fingerprint | Separate call 7 days after two approvals |
| 5 Register successor factory | address factory, bytes32 codeHash | Same transaction as the second approval |
| 6 Register or disable project gateway | address gateway, bytes32 codeHash | Same transaction as the second approval |
| 7 Hide or restore market listing | uint32 marketId, bool hidden | Separate call immediately after two approvals |

Read `proposals(id)`, `obsolete(id)`, `epoch()` and the current time first. Replacing a governor invalidates all pending proposals from the old epoch. A change to the issuance switch, mode status, factory or gateway pointer, or market visibility invalidates older proposals for that setting. Distinguish outcomes through `Executed` and `Cancelled`. Hidden markets remain queryable and tradable.

### Issuance modes, core versions and project integrations

Mode 1 is standard issuance. Extension modes 2 through 32 are registered sequentially. Entries cannot be overwritten and disabling a mode does not free its ID. Read `modeCount()`, `modes(id)` and the module code at the same block and check the hash. Operation 13 explicitly signs the mode ID, address, code hash and issuance terms. A mode implements `name()` and the read-only `allowed(address issuer,string symbol,uint16 taxBps,uint32 duration)`. It can only allow or reject the issuance. The factory queries the policy via STATICCALL and continues to use its built-in PoolBuilder to create pools of the same structure. Extension policies have no role in trades for existing pools. A code hash fixes only the target code. Never describe behavior dependent on an upgradeable proxy or unverified external state as immutable. The built-in FixedTerms policy can fix a tax rate. Verify its immutable values.

Use `marketId(pool)` for the pool's ID and `marketMode(id)` for its issuance mode. Check `Issued` and `ModeUsed` at creation. Disabling an issuance mode leaves existing holdings, tax rates, withdrawals and main pool authorizations unchanged. Issuance mode and issuer tax selection are separate choices.

Changes to signature verification, vault logic, the main pool curve or platform fees require a separate new factory. Governance only records `successor()` and `successorHash()`. There is no proxy override, automatic upgrade, automatic migration or cross-version authorization sharing. A new factory requires independent review, deployment, verification and user confirmation. Each factory retains its own issuance switch. Integrators should preserve access to every vault where a user holds funds.

Bots can integrate directly under sections 2 through 5, with authority granted by users. Project partners have a separate registry, `serviceGateway()` and `serviceHash()`, both initially zero. It takes no part in trade settlement and grants no ability to register users, sign on their behalf, withdraw or debit funds. Future activation requires separate implementation and verification of the service contract, project admission, fee rules and payment handling, followed by governance registration and client release. Clearing the registry cannot revoke permissions granted by a separate service contract. PP42 v0.0.1 does not automatically charge a protocol fee for reading the source or public ABI, independent third-party deployments or external DEX activity.
