# PP42 v0.0.1 · Phase Protocol 42

Phase Protocol 42 lets vault owners authorize token trades on X Layer with an ML-DSA-65 signature or a limited session. A filled sale pays net OKB to the wallet approved by the owner in the same transaction.

**X Layer mainnet · Chain ID 196**

Factory `0x03bac9E91020F0fF1831C7d59665D082d0689BA5`

The factory is deployed and the three initial governance seats are configured. This does not establish that trading is open. [Check the current on-chain state](#verify-the-live-instance) before using any wallet, website or bot. This release has not undergone an independent security audit.

> **Opening tax of up to 99.99% on buys.** In the issuance block, a buyer without an active exemption who explicitly accepts the tax may spend almost the entire order on fees. The opening tax reaches zero in block 5. [See the calculation and exemption rules](#opening-rules-and-fees).

[Protocol specification](docs/PROTOCOL.md) · [Solidity source](contracts/Launchpad.sol) · [Contract ABIs](docs/abi.json) · [Deployment status](deployments/196.json) · [HTTP API](docs/API.md) · [Verify the build](#reproduce-the-build)

## Where the OKB goes

On a filled sale the pool deducts regular fees. The personal vault forwards the net OKB to the wallet authorized by its owner in the same transaction. The seller does not need a second withdrawal. Existing vault balances remain separate.

| Order | Approved destination |
| --- | --- |
| Direct sale | Last argument of the signed trade |
| Fixed ticket sale | Wallet specified in the signed session |
| Flexible session sale | Wallet specified as the payer in the signed session |

Changing the relayer or the connected browser wallet cannot change the authorized destination. Check the `SalePaid` event for each filled sale. If the receiver rejects OKB, the individual sale reverts. The 42 bytes describe the ticket only. The encoded contract call and outer transaction include additional data. [Review integration changes](docs/PROTOCOL.md#wallet-settlement-on-sales).

## How trading works

- **Sign each order.** A vault owner can sign an individual order with an ML-DSA-65 primary key.
- **Preauthorize a trading session.** The owner signs limits on markets, amounts, uses and expiry. Each trade then consumes a 42-byte single-use ticket. The ticket relies on the earlier authorization and carries no separate ML-DSA-65 signature.
- **Pay for gas.** An ordinary EVM wallet can pay gas and broadcast the transaction. The outer transaction may use a conventional signature.

Before graduation, tokens can move between registered vaults. After graduation, the same main pool still requires PP42 vaults. Holders can also withdraw to ordinary wallets and use external markets, subject to [the protection rules for designated external pools](docs/PROTOCOL.md#11-external-pool-protection-and-issuer-tax). External trades follow the rules of the venue where they execute.

## Opening rules and fees

Each market starts its own clock. **Block 1 is the block in which the token is issued.** The execution block determines the rate. Signing or submitting an order does not lock it in.

### Standard fees

The main pool calculates both fees separately on the gross OKB amount. It deducts them from the input on a buy and from the proceeds on a sale.

| Fee | Rate | Recipient |
| --- | --- | --- |
| Platform fee | 0.5% | Platform treasury, recorded in `Governance`. Only the original deployment identity A can withdraw these funds. |
| Issuer tax | 0% or 1%–10%, set at issuance and then locked | The issuer’s personal vault |

The main pool charges no separate liquidity provider fee. Network gas is extra.

### Opening tax on buys

For a buy without an active exemption, the pool applies the opening tax to **the amount left after both standard fees**. The entire opening tax goes to the platform treasury. It applies even when the issuer tax is 0%. **Sells never incur this tax.**

| Execution block | Opening tax on the remaining amount |
| --- | ---: |
| 1 · Issuance | 99.99% |
| 2 | 74.9925% |
| 3 | 49.995% |
| 4 | 24.9975% |
| 5 and later | 0% |

**Example with a 1 OKB buy and 0% issuer tax**

| Where the funds go | Block 1, tax explicitly accepted | Block 5 or later |
| --- | ---: | ---: |
| Platform fee | 0.005 OKB | 0.005 OKB |
| Opening tax | 0.9949005 OKB | 0 OKB |
| **Amount used to buy tokens** | **0.0000995 OKB** | **0.995 OKB** |

The example excludes gas. The number of tokens received depends on the pool price at execution.

### Exemptions and buyer consent

- **Who qualifies.** At issuance, the issuer can designate up to **12 PP42 personal vaults** in the contract call. The list is fixed at issuance. This commitment is an optional issuance argument. Neither the issuer nor the platform receives an automatic exemption. A zero Merkle root means no vault is exempt.
- **How to activate an exemption.** A listed vault must submit a valid proof and complete a buy during the opening window (operation 14). The exemption covers that buy and later buys by the same vault in that pool during the window. Standard fees still apply. Anyone can check the commitment, successful activations and fees on-chain. The root alone does not reveal the full list or its size.
- **How to accept the tax.** A taxable buy requires a separate ML-DSA-65 primary signature for operation 15. Neither an ordinary order nor a single-use ticket authorizes this tax. An integration can wait for the tax to expire and request a fresh quote. From block 5 onward, every buyer can place an ordinary order without the opening tax.

The opening tax does not reserve execution order or prevent other buyers from trading. See [opening fees, proofs and on-chain checks](docs/PROTOCOL.md#opening-fees-for-each-new-pool).

## Deployment status

| Contract | X Layer address |
| --- | --- |
| Launchpad factory | `0x03bac9E91020F0fF1831C7d59665D082d0689BA5` |
| Governance and platform fee ledger | `0xFEE60D81b5cB1Cd8B7b28b36e3352A67b18b0548` |
| Pool builder | `0x8827Ecb5eBBd593731Ceb4B9BCE1cE5bC8b4BBA0` |
| Initial issuer vault | `0xA53C60bF2539F85359348CadeF38a130BC8D2B7D` |

| Confirmed step | Block | Transaction hash |
| --- | ---: | --- |
| Deploy the factory | 79967442 | `0x4c181f6781d0da122476f88ef0eda87a603605398cf7373dc35357f2b5de153a` |
| Register vault 1 | 79967538 | `0x9a0ec4594e36e67e494945dc9389169f5bdea8f393076a6e6b8ec05347e5e516` |
| Configure three governance seats | 79967923 | `0x69a39f57577d69d6e5d74c07dd74028d9c23cf0da02a05087b18c8497c5fbb5b` |

At block 79968081, one vault was registered, no markets existed and issuance was closed. The initial issuer can create market 1 and open issuance in the same transaction. Anyone can recheck `marketCount()`, `issuanceEnabled()` and `configured()`. A website may still point to a different factory. Never reuse a vault address, authorization or ticket across factories.

## Governance and withdrawals

The initial issuer A authorized three distinct public key fingerprints. Appointment records do not prove that B and C hold recoverable keys. After the first market opens, one seat can halt new issuance in an emergency. Two seats can register, enable or disable issuance modes and register a successor factory or project gateway. The second approval executes these changes in the same transaction. Proposals are public. Replacing a governance key takes seven days.

**Only the original deployment identity A can withdraw accumulated platform fees, including opening taxes.** Replacing a governance key does not transfer this right. Governance cannot rewrite existing pools or transfer users’ assets. Registering a successor does not migrate assets or authorizations.

A vault owner can [withdraw the vault’s OKB without the website](docs/PROTOCOL.md#withdrawing-okb-without-a-website) by signing operation 7. This closes any remaining session. Funds already paid to an external wallet are controlled by that wallet.

The project service pointer starts unset. Project enrollment and service billing are unavailable in this release. Issuance, vault operations and trading work independently of that pointer. See [issuance and governance](docs/PROTOCOL.md#6-issuance-and-governance).

## Integrate a wallet or bot

1. Read sections 2–5 of the [protocol specification](docs/PROTOCOL.md) and review the [read-only market example](examples/read-market.mjs). The [contract ABIs](docs/abi.json) support direct calls without a project API key.
2. Check the market, the trading vault, the issuer tax and the current opening rate before submitting an order. Use `feeQuoteFor(vault, buy, amount)` for an ordinary trade. For the first buy that activates an exemption (operation 14), [estimate output separately](docs/PROTOCOL.md#opening-fees-for-each-new-pool).
3. Compare fees in the same units. The on-chain `platformFee` already includes the opening tax. The [HTTP quote](docs/API.md#quotes) lists `platformFee` and `openingTax` separately.
4. Keep signing under the user’s control. Never send a seed, private key or backup password to a remote bot.

For off-chain services, see the [HTTP API](docs/API.md), [OpenAPI schema](docs/openapi.json) and [token profiles](docs/PROFILES.md). Local HTTP examples require a separately running service. This repository does not start a website or API server.

## Reproduce the build

Use Node.js 24 and pnpm 11.25.0. From the repository root, install the locked dependencies using the npm registry or a complete local cache.

```sh
pnpm install --frozen-lockfile --ignore-scripts
```

Once installed, the check runs offline. No wallet or RPC connection is required.

```sh
node verify.mjs
```

The script checks the source, ABIs, compiler output, signing domains and deployment record format. It prints the results for seven contracts and the factory runtime hash. A successful check exits with code 0. A mismatch or invalid deployment record returns a nonzero exit code.

| Build parameter | PP42 v0.0.1 |
| --- | --- |
| Solidity compiler | `0.8.30+commit.73712a01.Emscripten.clang` |
| Source path | [contracts/Launchpad.sol](contracts/Launchpad.sol) |
| Compiler input name | `Launchpad.sol` |
| Settings | Cancun, viaIR enabled, optimizer enabled with 1 run, `metadata.bytecodeHash = none` |
| Hashing library | ethers 6.16.0 |
| Launchpad runtime Keccak-256 | `0x45f6eff2a0696f4aef6e3dfaa1f50b05f1e9b94b3d8e676bb0f8524f47b8bcb1` |

### What the check establishes

The verifier compares the SHA-256 hashes of the raw source and ABI files and checks the compiler settings in the order specified by the [build manifest](docs/verify-contract.json). It then compares each ABI, creation and runtime bytecode hashes (Keccak-256), and immutable reference offsets. Creation bytecode hashes exclude constructor arguments.

| Contracts | How to compare a deployed instance |
| --- | --- |
| `Launchpad`, `Governance` | `exact` · Compare the runtime code directly. |
| `CoinPool`, `PersonalVault`, `PoolBuilder`, `FixedTerms` | `template` · Verify the instance’s immutable values independently, then zero the corresponding byte ranges before comparing template hashes. |
| `PublicTable` | `constructor-data` · Check each instance against a zero byte followed by the data supplied at construction. |

A match shows that the source reproduces the published build manifest. **Offline verification checks build consistency only. It does not authenticate the publisher or verify a live deployment.**

## Verify the live instance

After installing the locked dependencies, run the following command to recompile the release and query X Layer over HTTPS.

```sh
node verify.mjs --chain
```

This optional check contacts `rpc.xlayer.tech` and `xlayerrpc.okx.com`. It reads the three receipts above and compares the deployed bytecode for the factory, governance, pool builder and initial issuer vault against the compiled contracts. It checks the vault and governance bindings, reads the three current fingerprints at one block and compares results across both endpoints. The output distinguishes the original appointments from the current seats.

No wallet, account access or signing key is required. A connection error or an RPC rate limit can interrupt the check. Confirm the displayed height and block hash independently for consequential actions. Agreement between endpoints does not establish key custody or a security audit.

## Deployment record

The [deployment record](deployments/196.json) and [build manifest](docs/verify-contract.json) pin the same factory. The public release name `v0.0.1` does not enter the contract digest. Use the exact [signing domains](docs/PROTOCOL.md#v0.0.1-signature-and-commitment-domains) and verify the target factory, vault and chain before signing.

## License

[Launchpad.sol](contracts/Launchpad.sol) carries an MIT SPDX identifier. The license applies to the Solidity source. Publishing this repository grants no rights to the full launchpad application, website, wallet, backend services or brand assets. Third-party dependencies retain their own licenses.
