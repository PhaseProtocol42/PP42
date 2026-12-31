# PP42 v0.0.1 · HTTP API

This [OpenAPI 3.1 specification](openapi.json) defines a separate HTTP service for market data, quotes, vault balances and optional token profiles. The PP42 v0.0.1 contracts are [deployed on X Layer mainnet](../deployments/196.json). This repository includes no hosted service URL or HTTP server. Direct contract access does not depend on this API. The read-only endpoints require neither an API key nor a connected wallet.

The HTTP quote service never chooses a payout wallet. For a direct sale, the owner signs the wallet as the final argument of operation 3. For a ticket sale, read the active vault’s `saleRecipient()` at the same block as the session. Confirm the exact net output using `SalePaid` in the receipt. See [wallet settlement](PROTOCOL.md#wallet-settlement-on-sales).

PP42 personal vaults execute all main pool trades, both before and after graduation. The API excludes quotes and holdings from external pools. For direct contract integration, see the [protocol and verification guide](PROTOCOL.md), [contract ABIs](abi.json) and [build manifest](verify-contract.json).

## Example queries

The examples assume a compatible server at `http://127.0.0.1:51245` and a market with ID 2. Replace the base URL and ID with values from your environment. Check `/status` before loading a market. If `total` is zero, the factory has no issued markets.

```sh
base=http://127.0.0.1:51245/api/v1
curl "$base/status"
curl "$base/markets?count=3"
curl "$base/markets/2"
curl "$base/quote?market=2&side=buy&amount=0.01&mode=direct"
```

Check `status.network` first. A value of `local` identifies an isolated test environment. **Local results do not reflect mainnet state, even if `chainId` is 196. Never send funds to sample addresses.** For mainnet data, require `network=xlayer`, chain ID 196 and the factory in the deployment record. Independently verify its on-chain code before signing.

This Node.js example reads the issuer's vault address from the market details and looks up its position in that market.

```js
const base = 'http://127.0.0.1:51245/api/v1'
async function get(path) {
  const response = await fetch(base + path)
  const data = await response.json()
  if (!response.ok) throw Error(data.error)
  return data
}
const market = await get('/markets/2')
const vault = await get('/vaults/' + market.creator + '?market=' + market.id)
console.log(market.network, market.symbol, vault.balanceOKB, vault.position.balance)
```

## Read-only endpoints for on-chain data

All paths start with `/api/v1`. Use GET without a request body and supply each parameter at most once. The API returns UTF-8 JSON and allows cross-origin GET requests. Every successful response includes `protocol`, `network`, `chainId`, `factory`, `height`, `okbUsd`, `priceTime` and `priceSource`. Each request reads from a single block. Consecutive requests may use different blocks.

| Path | Parameters and results |
| --- | --- |
| `/status` | `readOnly` indicates read-only chain access. `independentLocalEvm` identifies the local environment. `issuanceEnabled` indicates whether issuance is open. `total` counts all markets registered by the factory. |
| `/markets` | `count` accepts 1 to 12 and defaults to 10. `end` is the first market ID on the page, inclusive. Omit it or pass 0 to start with the latest market. The `list` is sorted by descending ID. Pass the previous response's `next` as `end` for the next page. Stop when `next` is 0. |
| `/markets/{id}` | Market IDs are integers from 1 to 4294967295. Returns the symbol, pool address, recorded OKB reserves (`cash`), token inventory used for pricing (`inventory`), graduation status (`graduated`), issuer's vault (`creator`) and fee rates. |
| `/quote` | Requires `market`, `side` and `amount`. Optional parameters are `vault`, `mode` and `bps`. See [Quotes](#quotes). |
| `/vaults/{address}` | Supply a registered vault contract address to get its ID and `balanceOKB`. Pass `market` to retrieve token holdings in `position.balance` and liquidity shares in `position.lp`. Otherwise, `position` is `null`. |

Amounts and quantities are decimal strings. Inputs must be positive, with at most 18 digits before and 18 digits after the decimal point. Scientific notation is invalid. Use a decimal library or convert amounts to integers with 18 decimal places of precision.

Every market list entry and market detail response includes `modeId` and `hidden`. The first permanently records the issuance mode. The second is a display preference for market discovery clients. Hidden markets remain on the full list and retain their trading permissions. In market details, `platform` is the Governance contract address that receives platform fees. Bots can read the chain directly. These endpoints do not sign messages, place orders, register projects or handle commercial billing.

### Opening tax and exemptions by main pool

**Every new PP42 v0.0.1 market follows the same opening tax schedule, starting in its own issuance block N.** The opening tax, also known as the anti-sniping tax, decreases over the first four blocks. Only regular fees apply from the fifth block onward. Issuers cannot disable or change the schedule. Neither early trades nor graduation affect it. The maximum opening tax is **99.99% of the amount remaining after the regular platform fee and issuer tax**. The entire opening tax goes to the platform treasury identified by `platform` in the market details.

**At issuance, an issuer using operation 11 or 16 can commit to a list of up to 12 exempt vaults for that market.** The list is fixed at issuance. Without a root, every vault buying in the market follows the table below, including the issuer's vault and vaults with exemptions in other pools. A vault with a valid proof for this pool can submit it with a separately signed buy using operation 14 and a primary signature. The first successful proof-based buy is exempt and activates the exemption for that vault in that pool. Subsequent buys by the activated vault in that pool and all sells in every pool pay only regular fees. The platform fee is 0.5% of the gross trade amount. The issuer tax rate is fixed at issuance. Balance, authorization and slippage requirements still apply.

The official first launch uses operation 11. Other issuers can call `PersonalVault.submit` with operation 16 using the [published ABI](abi.json) to bind the symbol, issuer tax, commitment root and expected pool address in their signature. If concurrent issuance changes the actual pool address, the transaction reverts. Check the factory and new pool state, regenerate the proofs and sign again. The ordinary issuance path sets no exemptions. The HTTP quote endpoint does not create proofs or submit operations 14, 15 or 16.

| Execution block | Opening tax on the balance after regular fees | `openingTaxPpm` | Buy by a vault without an active exemption or proof |
| --- | ---: | ---: | --- |
| N (issuance) | 99.99% | 999900 | Separate primary signature for operation 15 |
| N+1 | 74.9925% | 749925 | Separate primary signature for operation 15 |
| N+2 | 49.995% | 499950 | Separate primary signature for operation 15 |
| N+3 | 24.9975% | 249975 | Separate primary signature for operation 15 |
| N+4 (fifth block) | 0% | 0 | Ordinary buys resume. Operation 15 expires. |
| N+5 onward | 0% | 0 | Ordinary buys. Proof-based buys using operation 14 have also expired. |

Each market list entry, market detail response, quote and market-specific vault `position` includes the following fields.

| Field | Meaning |
| --- | --- |
| `openingRoot` | A 32-byte Merkle commitment root prefixed with 0x. A zero root means no exemptions. The opening tax still applies. |
| `openingUntil` | N+5, the exclusive end of this market's five-block window. Operation 14 expires at this height, even for eligible vaults. |
| `openingActive` | `true` when `height < openingUntil`. It remains true in the fifth block, when the tax is already zero. |
| `openingTaxUntil` | N+4, the first block with zero opening tax. Operation 15 expires at this height. |
| `openingTaxPpm` | Integer rate in parts per million. Market lists and details show the base rate for buys without an active exemption. Vault positions show the rate for ordinary buys by that vault. Quotes show the applicable rate for the specific trade at the quoted height. |

The `position.openingAllowed` field in `GET /api/v1/vaults/{address}?market={id}` and `openingAllowed` in `/quote` indicate whether that vault has activated its exemption in this pool. Without a root, the value is always `false`. If a root exists, `false` does not reveal whether the vault holds an unused proof. Only the commitment root is published at issuance. The API does not return the list, actual number of eligible vaults, proofs or salts. Check the root against the `OpeningCommitted` event. The first successful trade using a proof emits `OpeningReserved`, making the vault and transaction data public. A proof grants no authority to sign, debit funds or use another party's assets.

For a multi-market display, fetch the list at one reference block. Then use the latest `height` and each market's own `openingTaxUntil` to estimate the base rate in ppm with `max(0, openingTaxUntil - height) × 249975`. Refresh the quote and verify the pool address before ordering. The API checks the on-chain timing, rate and fees at a single height. Execution may occur in a later block.

If the market list is empty, a client can poll the factory’s market count until the first issuance. Pause polling when the page is hidden and back off on read failures. Bots should avoid forwarding every user query to a single public RPC endpoint.

### Protection period after graduation

Only `GET /api/v1/markets/{id}` returns these three top-level fields. They come from `CoinPool.protectionInfo()` at the same block. The market list omits them.

| Field | Type | Meaning |
| --- | --- | --- |
| `protectionDuration` | Integer | Duration in seconds, fixed at issuance. Range 0 to 31,536,000. The default is 2,592,000 seconds (30 days). Zero disables protection. |
| `protectionUntil` | Integer | Expiry as a Unix timestamp in seconds. Zero before graduation. |
| `protectionActive` | Boolean | Whether protection applies in the queried block. Returns `false` before graduation, when disabled or after expiry. |

Operations 12 and 13 support a signed duration from 0 to 365 days, subject to the issuance policy. Operations 2, 11 and 16 fix the duration at 30 days. The duration cannot change after issuance. The period starts at the graduation block's timestamp and expires according to on-chain time.

When `protectionActive=true`, the following rules apply to any nonzero token transfer where the sender or recipient is a designated external pool. This includes transfers caused by trades, adding liquidity or removing liquidity.

| Issuer tax rate | Transfers to and from designated external pools |
| --- | --- |
| `creatorTaxBps=0` | The contract rejects the nonzero transfer. |
| `creatorTaxBps>0` | The contract deducts tokens from the transfer at the issuer tax rate and sends them to the issuer's vault, `creator`. Each transfer incurs the tax only once, even if both addresses are designated external pools. |

Calculate the tax in the token's smallest unit by rounding down `amount × creatorTaxBps ÷ 10000`. For example, `creatorTaxBps=200` means 2%. During protection, a transfer of 1,000 tokens to a designated external pool delivers 980 tokens to the pool and 20 to the issuer's vault. PP42 charges no platform fee on external transfers. Ordinary wallet-to-wallet transfers are tax-free. At expiry, both the restrictions and the external transfer tax end. The protection period does not affect PP42 main pool trading rules or fees.

For a specific address, use the [CoinPool ABI](abi.json) to make these read-only calls to `pool` at the `height` returned in the market details. These are contract methods outside the HTTP API.

| Method | Interpretation |
| --- | --- |
| `protectedPool(address)` | Checks whether the address belongs to the designated external pool list fixed at issuance. The list persists after expiry. |
| `poolRestricted(address)` | Returns `true` only while protection prohibits nonzero transfers involving the address. Tokens with an issuer tax return `false` even when a transfer is taxable. |
| `externalTaxBps(address from, address to)` | Returns the external tax rate for this transfer in basis points. Even if the rate is zero, check `poolRestricted` for both addresses. |

### Quotes

For `side=buy`, specify `amount` in OKB and receive a quote in tokens. For `side=sell`, specify `amount` in tokens and receive a quote in OKB.

If you supply `vault`, use a registered PP42 vault address. If omitted, the API returns the zero address and assumes no active exemption. Quotes use `feeQuoteFor(vault,buy,amount)` at a single block. The API does not accept or verify unused exemption proofs.

When a positive opening tax applies, the minimum buy amount is 10,000 wei. All modes return a tax preview only. The response sets `requiresOpeningConsent=true` and returns `null` for `op`, `minimum` and `bps`. Neither an ordinary primary signature nor a single-use ticket can authorize the buy. The contract requires a separate primary signature for operation 15 explicitly accepting the tax. For an ordinary buy, wait until the block height reaches `openingTaxUntil` and request a fresh quote. The execution block determines the actual rate.

| Mode | Quote | Minimum output |
| --- | --- | --- |
| `direct` (default) | `fullBuy` or `fullSell` with a primary signature per order | `bps` accepts 0 to 9999 and defaults to 50 (0.5%). |
| `flex` | Buys only, using `flexBuy` rules | The higher of the slippage floor and the minimum implied by the authorized ratio. |
| `fixed` | Buy with 0.00001 or 0.00002 OKB, or sell 350 or 700 tokens | Uses the standard minimum for the fixed tier. Omit `bps` from the request. The response sets `bps` to `null`. |

`/quote` covers only the PP42 main pool. The expected output after fees is `expected`. Ordinary quotes give the minimum output in `minimum`. The fields `grossOKB`, `platformFee` and `creatorFee` report the gross amount, regular platform fee and issuer tax in OKB, respectively. The rates `platformFeeBps` and `creatorTaxBps` are in basis points. Quotes exclude external transfer taxes and network fees. The endpoint does not check holdings, authorizations, the payer or ticket availability. Requesting a quote does not lock a price or submit a trade.

The API lists the opening tax separately as `openingTax`. The platform treasury receives it. Calculate in integer wei. Round down the regular platform fee and issuer tax separately and subtract both from the gross amount. Multiply the remainder by `openingTaxPpm`, divide by 1,000,000 and round down to obtain the opening tax. After all three deductions, `netOKB` is the amount entering the pool on a buy or the seller's proceeds on a sell.

**The third return value of the on-chain `feeQuoteFor` call and the event field `FeesPaid.platformFee` already include the opening tax.** Each corresponds to `platformFee + openingTax` in the API. Do not add `OpeningTaxPaid.tax` again when reconciling fees.

For example, a vault without an active exemption uses operation 15 to buy with 1 OKB in the issuance block. With a 2% issuer tax, the regular platform fee is 0.005 OKB and the issuer tax is 0.02 OKB. Of the remaining 0.975 OKB, the opening tax takes 0.9749025 OKB. **Only 0.0000975 OKB enters the pool.**

The following illustrative response shows selected fields for a 0.01 OKB buy in a local sample market. Actual values depend on the pool state.

```json
{
  "network": "local",
  "id": 2,
  "symbol": "SHIBO",
  "expected": "30758.788203513094377872",
  "minimum": "30604.994262495528905982",
  "platformFee": "0.00005",
  "creatorFee": "0.0",
  "bps": 50
}
```

### Market data and environment

`fdv` is the fully diluted valuation in OKB. `priceOKB` is the reference price per token. The API uses `okbUsd` to calculate `fdvUsd` and `priceUsd`. USD reference prices have no effect on contract quotes.

| `priceSource` | Meaning |
| --- | --- |
| `sample` | An isolated test server may use a fixed sample price. `priceTime` is `null`. |
| `operator` | The operator supplies a positive decimal USD reference price and a Unix timestamp in seconds. |
| `coingecko` | The server updates the price when an independent market data feed is configured. |
| `unavailable` | The exchange rate is missing, malformed, timestamped in the future or more than 300 seconds old. The rate, timestamp and USD valuations are all `null`. |

A configured `xlayer` environment uses the factory address and issuance administrator's fingerprint pinned at release, along with the server's HTTPS node. Every read verifies chain ID 196, the factory runtime code and the administrator's fingerprint. Reads stop if deployment configuration is incomplete or verification fails. Clients cannot supply an RPC endpoint, factory, calldata or block, or use the API to sign or broadcast.

## Off-chain token profiles

`GET /api/v1/profiles/{pool}` returns the issuer's public profile. `POST /api/v1/profiles/{pool}` accepts only public profile data bound to the factory and pool, the issuer's public key and a dedicated profile signature. Initial publication returns 201. An identical retry returns 200. An existing, different profile returns 409. A disabled profile service returns 503. The profile service has separate rate limits. See [Token profiles](PROFILES.md).

**Never send private keys, passwords, backups, single-use tickets or transaction signatures in URLs, request bodies or headers.** The API provides no delegated signing, administrative operations, transaction submission or arbitrary RPC forwarding.

## Rate limits and errors

The five on-chain query endpoints share a reference quota of 60 requests per directly connected IP address per 60 seconds, including preflight requests. The reference settings allow 8 concurrent on-chain queries per process with a 15-second read timeout. Confirm the limits used by your server. After a 429 response, wait the number of seconds specified by the `Retry-After` header. Behind a reverse proxy, the service counts requests by the proxy's IP address.

On-chain query errors use a JSON object such as `{"code":"unknown_market","error":"Market not found"}`. Human-readable messages may be localized. Use `code` for programmatic handling. Profile service errors contain only `error`.

| HTTP status | Action |
| --- | --- |
| 400 / 405 | Check the parameters, path and method. |
| 404 | Verify that the market ID or vault address belongs to the current factory. |
| 422 | Check the sellable amount, fixed tier and minimum output. |
| 429 | Wait before retrying. |
| 503 / 504 | Configuration is missing, verification failed or an upstream request timed out. Pause operations that depend on this data. |
