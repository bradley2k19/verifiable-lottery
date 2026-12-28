# Verifiable Lottery

An on-chain lottery on the Ethereum **Sepolia testnet**. Players buy tickets while a round is open. When the round ends, the contract requests a random number from [Chainlink VRF v2.5](https://docs.chain.link/vrf), picks the winning ticket and pays out the whole pool.

> **Status:** in development. The contract can open rounds, sell tickets and close rounds, but draws and payouts are not built yet. Progress is on the [project board](https://github.com/users/bradley2k19/projects/2).

This project uses testnet ETH only. It is never deployed to Ethereum mainnet.

## Requirements

Every design choice is judged against these:

| | Requirement | Meaning |
|---|---|---|
| **R1** | Unpredictable | Nobody can know the winner before the draw. |
| **R2** | Unbiasable | No owner, player or network participant can influence the winner. |
| **R3** | Verifiable | Anyone can trace request ID, random number and winning ticket for any past round. |
| **R4** | Fixed rules | Ticket price and end time cannot change during a round. |
| **R5** | Guaranteed payout | The winner gets the full pool and the contract balance returns to zero. |

## How a round works

| State | Meaning |
|---|---|
| `OPEN` | Tickets are on sale. Price and end time are fixed. |
| `CALCULATING` | The end time has passed, sales are closed and a random number has been requested. |
| `CLOSED` | The winner is paid and the round is recorded. The owner can open a new round. |

A round that ends with no tickets goes straight from `OPEN` to `CLOSED`, with no draw. A round can last at most 30 days.

## Setup

You need [Git](https://git-scm.com/) and [Foundry](https://getfoundry.sh/) v1.11.0, the version CI uses. On Windows, run the commands in Git Bash.

```sh
git clone --recurse-submodules https://github.com/bradley2k19/verifiable-lottery.git
cd verifiable-lottery
forge build
forge test
```

If you cloned without `--recurse-submodules`, run `git submodule update --init`.

Building and testing need no configuration. To work with Sepolia, copy `.env.example` to `.env` and fill it in. Git ignores `.env`.

### Signing local deployments

Do not put a private key in `.env`. Store a Sepolia-only key in Foundry's encrypted keystore, which asks for the key and a password:

```sh
cast wallet import lottery-deployer --interactive
```

Scripts can then sign with `--account lottery-deployer`. The deploy script itself comes with [#15](https://github.com/bradley2k19/verifiable-lottery/issues/15).

## Commands

| Command | Purpose |
|---|---|
| `forge fmt` | Format the code |
| `forge fmt --check` | Check the format, as CI does |
| `forge build` | Compile |
| `forge test` | Run all tests |
| `forge test --match-test <name> -vvvv` | Run one test with a full trace |

## Check a round yourself

You can check any round with public chain data. You need no account or permission, only the contract address and an RPC URL:

```sh
export LOTTERY=<contract address>
export RPC_URL=<Sepolia RPC URL>
```

**1. Read the round.** This example uses round 1:

```sh
cast call $LOTTERY "getRound(uint256)((uint256,uint256,uint256,uint8))" 1 --rpc-url $RPC_URL
cast call $LOTTERY "getTicketCount(uint256)(uint256)" 1 --rpc-url $RPC_URL
cast call $LOTTERY "getTicketOwners(uint256,uint256,uint256)(address[])" 1 0 100 --rpc-url $RPC_URL
```

`getRound` returns the ticket price in wei, the end time as a Unix timestamp, the pool in wei, and the state: 0 is `OPEN`, 1 is `CALCULATING` and 2 is `CLOSED`.

`getTicketOwners` returns one page of owners in ticket order. The last two numbers are the first ticket index, which starts at 0, and the largest number of owners to return. For a large round, raise the first ticket index until a page comes back empty.

**2. Read the events.** Start from the block in which the contract was deployed:

```sh
cast logs --address $LOTTERY --from-block <deployment block> --rpc-url $RPC_URL "RoundOpened(uint256 indexed roundId, uint256 ticketPrice, uint256 endTime)" 1
cast logs --address $LOTTERY --from-block <deployment block> --rpc-url $RPC_URL "TicketBought(uint256 indexed roundId, uint256 ticketIndex, address indexed buyer)" 1
```

When a round ends, it emits `DrawPending(uint256 indexed roundId, uint256 ticketCount, uint256 pool)` if it has tickets, or `EmptyRoundClosed(uint256 indexed roundId)` if it has none. Some RPC providers limit how many blocks one request can cover.

**3. Compare them.**

- The price and end time in `RoundOpened` match `getRound`.
- The buyers in `TicketBought`, in order, match `getTicketOwners`.
- The pool equals the ticket price multiplied by the ticket count.

Checking the random number, winner and payout will be added when those features are built.

## Dependencies

Dependencies are git submodules in `lib/`, each pinned to a release commit.

| Package | Version | Used for |
|---|---|---|
| [chainlink-brownie-contracts](https://github.com/smartcontractkit/chainlink-brownie-contracts) | 1.3.0 | Chainlink's packaged `@chainlink/contracts`, including the VRF v2.5 coordinator mock |
| [openzeppelin-contracts](https://github.com/OpenZeppelin/openzeppelin-contracts) | 5.7.0 | Reentrancy guard |
| [forge-std](https://github.com/foundry-rs/forge-std) | 1.18.0 | Test tools |

`@chainlink/contracts` 2.0.0 moved the VRF files out of `vrf/dev/`. This project stays on 1.3.0, whose paths match the Chainlink VRF docs.

## Environments

Staging and production are two separate deployments, **both on Sepolia**, each with its own configuration and VRF subscription.

| Environment | Branch | Purpose |
|---|---|---|
| `staging` | `staging` | Integration and live testing |
| `production` | `main` | Released version and demo rounds |

## Branches

```
work branch  --squash merge-->  staging  --merge commit-->  main
```

- `staging` is the default branch and only receives pull requests from work branches.
- `main` holds production and only receives pull requests from `staging`.

See [CONTRIBUTING.md](CONTRIBUTING.md) for the full process.
