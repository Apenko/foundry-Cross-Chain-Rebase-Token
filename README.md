# Cross-Chain Rebase Token

A cross-chain rebase token protocol built with Solidity and Foundry, enabling users to deposit ETH into a vault, earn interest through a rebasing mechanism, and bridge their tokens across chains using Chainlink CCIP.

## Overview

A protocol that allows user to deposit into a vault and in return, receiver rebase tokens that represent their underlying balance, this consists of three core contracts working together:

- **RebaseToken** — An ERC20 token that automatically accrues interest over time based on each user's personal interest rate, locked in at the time of deposit.
- **RebaseTokenPool** — A Chainlink CCIP-compatible token pool that handles cross-chain bridging by burning tokens on the source chain and minting them on the destination chain, preserving each user's interest rate across chains.
- **Vault** — Accepts ETH deposits and mints RebaseTokens in return. Users can redeem their tokens to withdraw their ETH plus accrued interest.

## How It Works

When a user deposits ETH into the Vault, they receive RebaseTokens minted at a 1:1 ratio. The global interest rate at the time of deposit is locked in as the user's personal rate — meaning earlier depositors always earn at least as much as later ones, since the interest rate can only decrease over time.

The `balanceOf` function dynamically calculates each user's balance including accrued interest without needing to update storage on every block. Interest is only minted to the user's wallet when they interact with the protocol (deposit, withdraw, transfer, or bridge).

When bridging cross-chain via Chainlink CCIP, the `RebaseTokenPool` burns the user's tokens on the source chain and encodes their personal interest rate into the CCIP message payload. On the destination chain, the pool decodes the interest rate and mints tokens with the same rate, ensuring the user's yield position is preserved exactly.

## Protocol Design

**Interest Rate Mechanism**

The interest rate uses linear growth:

```
balance = principal × (1 + userInterestRate × timeElapsed)
```

The global interest rate can only decrease, enforced at the contract level. Each user's rate is snapshotted at deposit time and never changes for that user, regardless of future rate changes.

**Cross-Chain Interest Rate Preservation**

The user's interest rate travels with the CCIP message in `destPoolData`. On the destination chain, the pool reads this data and mints tokens with the exact same rate. This means a user's yield position behaves identically on both chains.

**Role-Based Access Control**

`grantMintAndBurnRole` is restricted to the contract owner and must be explicitly granted to both the Vault and the RebaseTokenPool before they can mint or burn tokens.

## Contract Architecture

```
Vault
  └── mints/burns → RebaseToken
                        └── bridged by → RebaseTokenPool
                                              └── uses → Chainlink CCIP
```

## Project Structure

```
src/
├── RebaseToken.sol          # ERC20 rebase token with interest accrual
├── RebaseTokenPool.sol      # CCIP token pool for cross-chain bridging
├── Vault.sol                # ETH deposit/withdrawal vault
└── interfaces/
    └── IRebaseToken.sol     # Interface for RebaseToken

script/
├── Deployer.s.sol           # Deployment scripts for token, pool, and vault
├── ConfigurePool.s.sol      # Pool configuration script
└── BridgeTokens.s.sol       # Cross-chain bridging script

test/
├── RebaseTokenTest.t.sol    # Unit tests for RebaseToken
└── CrossChainTest.t.sol     # Fork tests for cross-chain bridging

bridgeToZKsync.sh            # End-to-end bash script for full deployment and bridging
```

## Dependencies

- [Foundry](https://github.com/foundry-rs/foundry) — Development framework
- [Chainlink CCIP](https://github.com/smartcontractkit/chainlink-ccip) — Cross-chain messaging protocol
- [Chainlink Local](https://github.com/smartcontractkit/chainlink-local) — Local CCIP simulator for fork testing
- [OpenZeppelin Contracts v5.3.0](https://github.com/OpenZeppelin/openzeppelin-contracts) — ERC20, Ownable, AccessControl

## Getting Started

### Prerequisites

- [Foundry](https://getfoundry.sh/) installed
- [foundryup-zksync](https://github.com/matter-labs/foundry-zksync) installed for ZKsync deployments
- Alchemy or Infura API keys for Sepolia and ZKsync Sepolia RPC URLs
- A funded keystore account (`cast wallet import`)

### Installation

```bash
git clone https://github.com/Apenko/foundry-Cross-Chain-Rebase-Token.git
cd foundry-Cross-Chain-Rebase-Token
forge install
```

### Environment Setup

Create a `.env` file:

```env
SEPOLIA_RPC_URL=https://eth-sepolia.g.alchemy.com/v2/YOUR_KEY
ZKSYNC_SEPOLIA_RPC_URL=https://sepolia.era.zksync.dev
```

### Build

```bash
# Standard EVM build
forge build

# ZKsync build
forge build --zksync
```

### Test

```bash
# Unit tests
forge test --mc RebaseTokenTest

# Cross-chain fork tests (requires RPC URLs)
forge test --mc CrossChainTest --via-ir
```

### Deploy and Bridge

The `bridgeToZKsync.sh` script handles the full end-to-end flow:

1. Deploy RebaseToken and RebaseTokenPool on ZKsync Sepolia
2. Set CCIP roles and permissions on ZKsync Sepolia
3. Deploy RebaseToken, RebaseTokenPool, and Vault on Sepolia
4. Set permissions and configure both pools to recognise each other
5. Deposit ETH into the Vault on Sepolia
6. Bridge tokens from Sepolia to ZKsync Sepolia via CCIP

```bash
chmod +x bridgeToZKsync.sh
./bridgeToZKsync.sh
```

## Key Technical Decisions

**Why can the interest rate only decrease?**
This protects existing depositors. If the rate could increase, new depositors would earn more than existing ones for the same principal, breaking the fairness guarantee of the protocol.

**Why use `type(uint256).max` for full balance transfers?**
Rebase tokens have a dynamic balance that changes between blocks. Passing `max` signals intent to transfer the entire balance, which the contract resolves at execution time to avoid rounding issues from stale amounts.

**Why encode the interest rate in CCIP pool data?**
The CCIP message payload (`destPoolData`) is the only channel for passing arbitrary data alongside a token transfer. The interest rate must travel with the tokens — without it, the destination chain would have no way to reconstruct the user's yield position.

**Why `advancedPoolHooks` instead of `allowlist`?**
The latest version of Chainlink's `TokenPool` replaced the static allowlist with a pluggable hooks contract, enabling more flexible access control logic without modifying the pool itself.

## License

MIT

## Author

**Ezenwanne Ikechukwu Solomon (Apenko)**

- GitHub: [github.com/Apenko](https://github.com/Apenko)
- Twitter/X: [@Apenko2](https://x.com/Apenko2)
- LinkedIn: [linkedin.com/in/ikechukwu-ezenwanne-880a80345](https://linkedin.com/in/ikechukwu-ezenwanne-880a80345)

---

*Built as part of the Cyfrin Updraft Advanced Foundry course — Module 4: Cross-Chain Rebase Token.*