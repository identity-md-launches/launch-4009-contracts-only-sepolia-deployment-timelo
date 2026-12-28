# TimeLockMerkleDropH19

Contracts-only Sepolia application for cee.wtf's Secret Santa (#simsanta),
**Hour 19 — Concord Crash: Three Voice-Led Chord Tones on the Edge**.
It records time-limited Merkle claims. It does not create, distribute, or transfer
tokens, music, or claim rewards. `symbol()` is metadata and `totalSupply()` is
always zero; this is not an ERC-20 or an ERC-721.

## Deployment parameters

| Parameter | Fixed value |
| --- | --- |
| Network | Sepolia, chain ID `11155111` |
| Application | `src/TimeLockMerkleDropH19.sol:TimeLockMerkleDropH19` |
| Constructor arguments | None; empty ABI argument list |
| Deployment value | `0` wei; nonpayable constructor |
| Compiler | Solidity `0.8.24` |
| EVM target | `shanghai` |
| Optimizer | Enabled, `200` runs, no via-IR |
| Bytecode metadata hash | `none` |
| `DROP_HOUR` | `19` |
| `symbol()` | `TLMD19` |
| `totalSupply()` | `0` |
| `UNLOCK_AT` | `1798718400` — 2026-12-31 12:00:00 UTC |
| `EXPIRES_AT` | `1798804800` — 2027-01-01 12:00:00 UTC |
| Validity window | Exactly `86400` seconds, unlock inclusive and expiry exclusive |
| `MERKLE_ROOT` | `0xcad2bce2dc22c75f0f2826b5ef74bf889235bd0dc80ffcb5a6d47b265bc85bd9` |
| `owner()` | `0x293a101C65A367263141E0F354f1c6fCD190CEf3` |
| Protocol token / fees | None / zero |

The owner is the launch owner stated in the assignment's launch parameters
("Owner: 0x293a101c65a367263141e0f354f1c6fcd190cef3", the value `$owner`
resolves to for this launch). Because the brief requires a zero-argument
constructor, that address is compiled in as a constant instead of arriving as a
`$owner` constructor argument, and it cannot be transferred or renounced.
Neither the factory, `msg.sender`, nor `tx.origin` selects the owner. Before the
bytecode is frozen, the manifest step should confirm that this literal equals the
owner it would otherwise write as `$owner`; if the owner changes, the constant
must change and the contract must be rebuilt, since nothing can alter it after
deployment. There are no initializers, external constructor calls, chain
checks, or timestamp checks in construction. Deployment succeeds before, during,
and after the window; late deployment does **not** reopen claims.

The explicit task requirement for Solidity 0.8.24 takes precedence over the generic
0.8.26 reference template. All application and test sources use the pinned 0.8.24
compiler. Only the single application above is intended for deployment. Libraries
are inlined, and contracts under `test/` are local testing helpers.

## Claim behavior and assumptions

`claim(index, leaf, proof)` is nonpayable. Its checks run in exactly this order:

1. Before `UNLOCK_AT`: `NotYetUnlocked()`.
2. At or after `EXPIRES_AT`: `DropExpired()`.
3. If the index was claimed: `AlreadyClaimed()`.
4. If `proof` is empty, or `MerkleProof.verify(proof, MERKLE_ROOT, leaf)` is
   false: `InvalidProof()`.

On success, a packed bitmap marks the index and a permanent record stores the
caller, supplied leaf, and `uint64(block.timestamp)`. The timestamp conversion is
safe because every successful claim is below `1798804800`. The contract emits:

```solidity
event DropClaimed(
    uint8 indexed dropHour,
    uint256 indexed index,
    address indexed claimant,
    bytes32 leaf,
    uint64 claimedAt
);
```

`isClaimed(index)` reads the bitmap. `claimRecord(index)` returns
`(address claimant, bytes32 leaf, uint64 claimedAt)`; an unused index returns the
default empty tuple. Records and flags remain available after expiry and sweeps.
`isWindowOpen()` uses the exact inclusive/exclusive boundaries.
`verifyLeaf(leaf, proof)` is callable at any time and is independent of claims.
OpenZeppelin hashes sorted sibling pairs using Keccak-256.

**This API does not authenticate a recipient, reserve an index for a particular
leaf, or prove that a supplied hash is a terminal leaf of the intended dataset.**
It verifies an opaque caller-supplied `bytes32`. The contract does not derive it
from an index, sender, payload, or chain ID, and there is no index range limit or
leaf-wide replay lock. A valid proof can therefore be reused at another index,
and the first transaction claiming an index wins, including copied transactions.

**Empty proofs are refused by `claim()`.** The plain OpenZeppelin predicate
accepts `leaf = MERKLE_ROOT` with an empty proof, because with no siblings it
reduces to `leaf == MERKLE_ROOT`, and the root is public. `verifyLeaf()` keeps
that verbatim behavior, as the brief specifies, but `claim()` additionally
reverts `InvalidProof()` whenever `proof.length == 0`, so that pair records
nothing. Assumption: the hour-19 tree has at least two leaves, so every genuine
leaf has a non-empty proof and no member is affected. If the dataset were a
single leaf equal to the root, the only valid proof would be the empty one and
no claim could succeed; in that case the requester must say so and the gate
would have to be removed, accepting that the drop is then open to anyone.

**Leaves remain opaque.** The contract does not bind a leaf to an index or to
the caller, does not mark a leaf as used, and does not distinguish terminal
leaves from interior nodes. Once one genuine `(leaf, proof)` is public, anyone
can copy it to another unused index, front-run the same calldata, or use its
sibling and interior hashes as leaves. Closing this needs the dataset's leaf
encoding, which the brief does not give (for example, if leaves commit to
`(index, account)`, `claim()` could require
`leaf == keccak256(bytes.concat(keccak256(abi.encode(index, msg.sender))))`).
A used-leaf lock on its own is deliberately not added: with sibling hashes
usable as leaves, it would let an observer permanently consume another member's
entry. This is an open decision for the requester. Until then, do not treat
these records alone as a whitelist, identity check, or exclusive entitlement to
a gift or asset. No ETH or token entitlement follows from a claim.

The original dataset and its proofs were not provided. Tests therefore run two
instances: `production`, the contract exactly as built, used for every
production-root assertion (constants, empty-proof rejection, metadata, size), and
`drop`, the same runtime bytecode with only the 32-byte `MERKLE_ROOT` literal
swapped for the root of a three-leaf test tree (via `vm.etch`), used to exercise
successful claims with genuine non-empty proofs. A test checks the swap is a
byte-exact round trip to the production code. No verification logic is mocked
and no constant in `src/` is changed. Fuzz tests also compare arbitrary proof
paths against an independent sorted hash fold and check failed proofs are atomic.

## Optional ETH and owner responsibility

Anyone can send optional native ETH through `receive()` before or after expiry.
This emits `NativeReceived(sender, amount)` and creates no account balance or
refund entitlement. Unknown function calls revert, including calls with ETH.
Native balance received outside `receive()` is also included in a sweep.

The only owner operation is `sweepAfterExpiry(address payable to)`:

- Available exactly when `block.timestamp >= EXPIRES_AT`.
- Checks the fixed owner and uses OpenZeppelin `ReentrancyGuard`.
- Sends the full current native balance, with no deduction or protocol fee.
- Rejects the zero address and the vault itself with `InvalidRecipient()`.
- Uses a checked low-level call, so contract recipients can execute receive logic.
- Reverts with `SweepFailed()` on recipient failure; all funds remain recoverable
  by retrying with a recipient that accepts ETH.
- Emits `SweptAfterExpiry(to, amount)` on success. A zero-balance sweep calls the
  recipient with zero value and succeeds if the recipient accepts that call.
- May run repeatedly to recover later donations. Funds returned by a recipient
  during its callback remain in the vault for a later sweep.

Unauthorized sweep calls revert with `NotOwner()`; owner calls before expiry
revert with `NotYetExpired()`. A nested sweep is rejected by the reentrancy guard
before authorization is evaluated. Claims have no external interactions.

The fixed owner must retain control of its address and choose a suitable sweep
recipient. It cannot change timing, root, claims, ownership, or fees; it cannot
pause, upgrade, mint, or withdraw before expiry. There is no token recovery
function. Do not send ERC-20s or NFTs to this contract.

## Build and verification

Install Foundry and make Solidity 0.8.24 available to its compiler manager.
Dependencies are vendored as ordinary source files under `lib/`; no package
installation, Git submodules, RPC, secrets, environment reads in tests, FFI, or
filesystem cheatcode permissions are required. No dependency download is needed
for a verifier with the pinned compiler installed.

```sh
forge build
FOUNDRY_FUZZ_SEED=0x2712fc48739bc1b381cf20c26776119cc4bee4f3df1f32cdcb280e5c385e5b83 forge test -vv
forge fmt --check
```

The configured fuzz count is 512 per fuzz test. Tests cover boundary timestamps,
event fields and records, error ordering, invalid and empty proofs, duplicate
claims, bitmap collisions and maximum indices, authorization, ETH conservation,
failing recipients, reentrancy, and CREATE2 deployment with fixed ownership. All
tests are local, isolated, and independent of ordering and chain state.

`forge fmt` is configured to ignore `lib/`, so the vendored sources stay
byte-identical to their upstream releases and `sha256sum --check lib/SHA256SUMS`
keeps passing.

Dependency versions, upstream links, archive checksums, and licenses are listed
in [lib/README.md](lib/README.md). [SECURITY_REVIEW.md](SECURITY_REVIEW.md) records
the implementation review and its limits.

## Launch handoff and after launch

The separate IdentityMD manifest/deployment step selects the application above
with an empty constructor argument list, deploys to Sepolia with zero ETH, records
the actual address, and verifies its source using the pinned build settings.
This project intentionally supplies no `launch.json`, funded wallet, transaction,
or invented deployment address. No deployment transaction was sent by this task.

After launch, no setters, ownership handover, token approvals, or funding are
required. The operator should confirm the chain, deployed bytecode, fixed owner,
root, and timestamps, publish the confirmed address and any intended off-chain
dataset/proofs, and explain the open claim semantics above. If optional ETH is
present, the owner can sweep it starting at expiry. Deployment or inclusion after
expiry cannot be repaired by administration; the fixed window remains closed.

Block inclusion timestamps govern eligibility, not a local clock or transaction
submission time. The deployment service handles broadcasting and explorer source
verification. An independent contributor review remains a release responsibility;
passing these tests is not a security audit.
