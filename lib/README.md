# Vendored dependencies

These are ordinary files, not submodules. Builds use the root `remappings.txt`.
No package manager, network connection, or install hook is needed at verification.

| Dependency | Version | Included files | License |
| --- | --- | --- | --- |
| [OpenZeppelin Contracts](https://github.com/OpenZeppelin/openzeppelin-contracts/tree/v5.0.2) | `v5.0.2` | Unmodified `MerkleProof.sol`, `ReentrancyGuard.sol`, and `LICENSE` | MIT |
| [forge-std](https://github.com/foundry-rs/forge-std/tree/v1.9.7) | `v1.9.7` | Unmodified `src/`, `LICENSE-MIT`, and `LICENSE-APACHE` | MIT or Apache-2.0 |

Archive sources and SHA-256 checksums:

- `https://codeload.github.com/OpenZeppelin/openzeppelin-contracts/tar.gz/refs/tags/v5.0.2`
  — `18c7b7e949b9a82dcd8cd394426c9c2636dfc263aa2317d4749dbfa0c7b3925a`
- `https://codeload.github.com/foundry-rs/forge-std/tar.gz/refs/tags/v1.9.7`
  — `45157353ab49eab01d294565866731e599b32401757229689ee459aa26b7ee94`

`SHA256SUMS` records the contents of every vendored source/license file. To check
the files locally, run `sha256sum --check lib/SHA256SUMS` from the repository root.
The compiler is pinned in `foundry.toml` and is not included as a repository binary.
