# PP42 v0.0.1 · Token profiles

Token profiles require a separately configured HTTP service. Deploying the PP42 v0.0.1 contracts does not start this service. Once the issuer has created a pool, they may publish its name, description, website, social links and image in a single submission. The server stores the profile and signature. Other devices can retrieve the record by pool address. The contracts remain the authoritative source for the symbol, issuer tax rate, pool address and issuer's vault. The profile service submits no on-chain transactions and charges no network fees.

**Review the profile before publishing.** Anyone can read the profile, signature, public key and fingerprint. This interface offers no editing or deletion after initial publication. Never include private information, passwords, backup files, private keys, recovery phrases or trading credentials. A valid signature establishes that the issuer signed the profile. It does not establish that its claims are true or its links are safe.

Off-chain profiles use the exact signing label `PHASE/profile/v1`. This identifier applies only to profile messages. It has no effect on launchpad branding, deployment, vault operations or ticket redemption.

## Publish and retrieve a profile

Use `/api/v1/profiles/{pool}`. Supply a nonzero pool address formatted as `0x` followed by 40 hexadecimal digits. Symbols, vault addresses and transaction hashes are invalid here. The path accepts no query parameters.

1. Wait for verification of the issuance transaction and obtain the pool address from the factory registry. Follow the [protocol guide](PROTOCOL.md) to confirm chain ID 196, the factory address, PP42 v0.0.1 runtime code and the issuance administrator's fingerprint.
2. Normalize the profile using the field order and formats below. Skip publication if all six fields are empty.
3. Encode the signing message below as UTF-8 bytes. Sign it locally with the issuer's primary ML-DSA-65 signing key. The signature applies only to this network, factory, pool and profile.
4. Send uncompressed UTF-8 JSON in a same-origin `POST` request with `Content-Type: application/json`. The entire request body must fit in 192 KiB. Send only `{profile, publicKey, signature}`. Encode the 1,952-byte public key and 3,309-byte signature as hexadecimal strings prefixed with `0x`.
5. Other devices can `GET` the same path. Cross-origin reads require no credentials. The response includes `pool`, `profile`, `owner`, `publicKey` and `signature`. The pool address is lowercase. The `owner` field is the Keccak-256 fingerprint of the raw public key bytes.

A failed upload leaves the completed issuance transaction intact. After a timeout, query the original pool address first. If the profile has not been saved, retry with the same profile. **Do not issue the token again.**

### Fields

| Field | Requirements |
| --- | --- |
| `name` | Single line, up to 32 UTF-16 code units. |
| `desc` | Description, up to 240 UTF-16 code units. Line breaks are allowed. |
| `website` | Official HTTPS website, up to 512 UTF-16 code units. |
| `x` | HTTPS link to x.com, twitter.com or their www subdomains, up to 512 UTF-16 code units. |
| `telegram` | HTTPS link to t.me or telegram.me, up to 512 UTF-16 code units. |
| `image` | `data:image/jpeg;base64,` followed by standard Base64. Maximum decoded size of 128 KiB. Neither dimension may exceed 512 pixels. |

Each field is optional and defaults to an empty string. The service rejects extra fields and profiles with all fields empty. Trim leading and trailing whitespace, convert line endings to LF and normalize text to Unicode NFC. Normalize URLs with `URL.href`. Both the input and normalized URL must satisfy the length limit. Embedded credentials are prohibited. Social links must use the default port.

Resample and re-encode images locally to avoid uploading metadata such as location information. The service checks only the JPEG structure, dimensions and encoding. It does not fetch external image URLs.

### Signing and independent verification

The signing message consists of the UTF-8 bytes of the `JSON.stringify` output for the following array, without additional prehashing. The canonical profile object contains all six fields in this order — `name`, `desc`, `website`, `x`, `telegram`, `image`.

```js
["PHASE/profile/v1", 196, factory.toLowerCase(), pool.toLowerCase(), profile]
```

The example below uses `ethers` 6 and `@noble/post-quantum` 0.7.1 to check the canonical profile and fingerprint returned by GET. The caller supplies `factory` and `pool` from independently verified deployment and pool records. Validate the text, URLs and image against the field requirements before displaying them.

```js
import {ml_dsa65} from '@noble/post-quantum/ml-dsa.js'
import {getBytes, keccak256} from 'ethers'

function checkProof(record, factory, pool) {
  const {owner, publicKey, signature} = record
  const keys = ['name', 'desc', 'website', 'x', 'telegram', 'image']
  if (!keys.every(k => typeof record.profile?.[k] === 'string')) throw Error('Missing profile field')
  const profile = Object.fromEntries(keys.map(k => [k, record.profile[k]]))
  const payload = ['PHASE/profile/v1', 196, factory.toLowerCase(), pool.toLowerCase(), profile]
  const message = new TextEncoder().encode(JSON.stringify(payload))
  if (record.pool !== pool.toLowerCase() || keccak256(publicKey) !== owner ||
      !ml_dsa65.verify(getBytes(signature), message, getBytes(publicKey))) {
    throw Error('Token profile signature or fingerprint mismatch')
  }
  return {owner, profile}
}
```

**Also verify the issuer's identity.** On each POST, the service checks the signature and reads the pinned official factory, administrator's fingerprint and pool records at a single block height. Before displaying the canonical profile, independently verify both conditions using a trusted node.

- `factory.ticker(pool.symbol())` equals the requested pool address, and `pool.factory()` equals the specified factory address.
- `factory.vaultOf(owner)` is nonzero and equals `pool.creator()`.

GET reads the stored record and rechecks its signature without a fresh chain query. Render names and descriptions as plain text. Use normalized URLs for links and set `rel="noopener noreferrer"` when opening a new window. If the node is unavailable or ownership verification fails, display only the basic on-chain information and withhold the unverified profile.

## HTTP status codes

| Status | Meaning |
| --- | --- |
| 200 | Successful retrieval, or the same issuer resubmitted an identical canonical profile. The response includes the original stored signature. |
| 201 | First publication succeeded. The response includes the complete record. |
| 400 / 403 | Invalid request format, or verification failed for the signature, pool or issuer's ownership. |
| 404 | No profile has been saved. |
| 405 / 413 / 415 | Unsupported method, oversized request or incorrect content type. |
| 409 | The pool already has a different profile. The original record remains unchanged. |
| 429 | Rate or concurrency limit exceeded. Wait as directed by `Retry-After` before retrying. |
| 503 | Missing configuration, failed factory verification, unavailable node or storage, or failed signature verification of a stored record. |

Error responses contain only the `error` field. The reference service limits are 240 GET requests and 12 POST requests per connected IP address in each 60-second window. It can verify and save up to 8 publication requests concurrently. The service ignores forwarded IP headers, so users behind a reverse proxy may share a quota.

Use the [HTTP API](API.md) to check the active environment and factory address. Treat a disabled or unavailable profile service as missing metadata. Confirm issuance separately through the factory registry and transaction receipt.
