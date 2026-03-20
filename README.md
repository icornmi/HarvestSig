# HarvestSig

HarvestSig is a Clarity smart contract deployed on the Stacks blockchain that profiles yield-farming strategy performance, sustainability metrics, and risk-adjusted return patterns. It provides a structured, on-chain registry for recording and analyzing yield-farming positions across protocols and asset pairs, enabling data-driven comparison and quality screening of strategies over time.

---

## Table of Contents

- [Features](#features)
- [Contract Architecture](#contract-architecture)
- [Data Structures](#data-structures)
- [Contract Functions](#contract-functions)
  - [Read-Only Functions](#read-only-functions)
  - [Public Functions](#public-functions)
  - [Administrative Functions](#administrative-functions)
- [Error Reference](#error-reference)
- [Constants and Parameters](#constants-and-parameters)
- [Analytics and Scoring](#analytics-and-scoring)
- [Installation](#installation)
- [Deployment](#deployment)
- [Usage Examples](#usage-examples)

---

## Features

- Register and manage yield-farming strategies with metadata including protocol name and asset pair
- Submit timestamped performance snapshots carrying TVL, gross APY, fees, impermanent loss, reward tokens, and gas cost
- Automatically track sustainability metrics such as uptime, consecutive positive returns, maximum drawdown, cumulative impermanent loss, and a composite health score
- Maintain risk-adjusted return profiles including net return, volatility proxy, best and worst observed APY, and a risk-adjusted score
- Whitelist multiple trusted recorders per strategy to allow decentralized data collection
- Screen strategies against caller-defined quality thresholds in a single read call
- Compare any two strategies by risk-adjusted score
- Track net TVL by recording deposits and withdrawals separately
- Emergency administrative deactivation by the contract owner

---

## Contract Architecture

```
HarvestSig
├── Strategy Registry         (strategies map)
├── Performance Snapshots     (snapshots map)
├── Snapshot Index            (strategy-snapshot-index map)
├── Sustainability Metrics    (sustainability map)
├── Risk Profiles             (risk-profiles map)
└── Recorder Whitelist        (strategy-recorders map)
```

Each strategy acts as the root entity. Snapshots are appended to a per-strategy index (up to 200 entries) and each submission atomically updates both the sustainability and risk-profile maps for that strategy.

---

## Data Structures

### Strategy

| Field | Type | Description |
|---|---|---|
| owner | principal | Address that controls the strategy |
| name | string-ascii 64 | Human-readable strategy name |
| protocol | string-ascii 32 | Protocol the strategy operates on |
| asset-pair | string-ascii 32 | Token pair being farmed |
| inception-block | uint | Block height at registration |
| is-active | bool | Whether the strategy accepts new snapshots |
| total-deposited | uint | Cumulative deposits recorded by the owner |
| total-withdrawn | uint | Cumulative withdrawals recorded by the owner |
| snapshot-count | uint | Number of snapshots submitted |
| last-snapshot-id | uint | ID of the most recent snapshot |

### Snapshot

| Field | Type | Description |
|---|---|---|
| strategy-id | uint | Parent strategy identifier |
| block-height | uint | Block at which the snapshot was recorded |
| tvl | uint | Total value locked at snapshot time |
| apy-bps | uint | Gross annualised yield in basis points |
| fee-bps | uint | Protocol fee in basis points |
| il-bps | uint | Impermanent loss estimate in basis points |
| reward-tokens | uint | Reward token units accumulated |
| gas-cost | uint | Gas cost at time of recording |
| recorder | principal | Address that submitted the snapshot |

### Sustainability

| Field | Type | Description |
|---|---|---|
| uptime-blocks | uint | Blocks elapsed since strategy inception |
| consecutive-positive | uint | Current streak of snapshots with positive net APY |
| max-drawdown-bps | uint | Highest single-snapshot IL value observed |
| avg-apy-bps | uint | Running arithmetic mean of gross APY |
| cumulative-il-bps | uint | Sum of all IL values across snapshots |
| total-fees-bps | uint | Sum of all fee values across snapshots |
| health-score | uint | Composite score from 0 to 100 |

### Risk Profile

| Field | Type | Description |
|---|---|---|
| net-return-bps | uint | Running average of net APY (gross minus fees and IL) |
| volatility-bps | uint | Mean absolute deviation of gross APY values |
| risk-adj-score | uint | net-return-bps * 100 / volatility-bps |
| best-apy-bps | uint | Highest gross APY observed across all snapshots |
| worst-apy-bps | uint | Lowest gross APY observed across all snapshots |
| last-updated-block | uint | Block at which the profile was last written |

---

## Contract Functions

### Read-Only Functions

#### get-strategy

```
(get-strategy (strategy-id uint))
```

Returns the raw strategy record for the given ID, or `none` if not found.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Unique strategy identifier |

**Returns:** `(optional { ... })` — the full strategy tuple or `none`.

---

#### get-snapshot

```
(get-snapshot (snapshot-id uint))
```

Returns the raw snapshot record for the given snapshot ID.

| Parameter | Type | Description |
|---|---|---|
| snapshot-id | uint | Unique snapshot identifier |

**Returns:** `(optional { ... })` — the full snapshot tuple or `none`.

---

#### get-sustainability

```
(get-sustainability (strategy-id uint))
```

Returns the sustainability metrics for a strategy.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Unique strategy identifier |

**Returns:** `(optional { ... })` — sustainability tuple or `none`.

---

#### get-risk-profile

```
(get-risk-profile (strategy-id uint))
```

Returns the risk-adjusted return profile for a strategy.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Unique strategy identifier |

**Returns:** `(optional { ... })` — risk profile tuple or `none`.

---

#### get-snapshot-ids

```
(get-snapshot-ids (strategy-id uint))
```

Returns the list of snapshot IDs recorded for a strategy (up to 200).

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Unique strategy identifier |

**Returns:** `(optional { ids: (list 200 uint) })`.

---

#### is-recorder

```
(is-recorder (strategy-id uint) (who principal))
```

Checks whether a given principal is whitelisted to submit snapshots for a strategy.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Unique strategy identifier |
| who | principal | Address to check |

**Returns:** `bool` — `true` if whitelisted, `false` otherwise.

---

#### get-total-strategies

```
(get-total-strategies)
```

Returns the total number of strategies registered in the contract.

**Returns:** `uint`.

---

#### calc-net-apy

```
(calc-net-apy (apy-bps uint) (fee-bps uint) (il-bps uint))
```

Computes net APY by subtracting fees and impermanent loss from gross APY. Floors at zero.

| Parameter | Type | Description |
|---|---|---|
| apy-bps | uint | Gross APY in basis points |
| fee-bps | uint | Fee in basis points |
| il-bps | uint | Impermanent loss in basis points |

**Returns:** `uint` — net APY in basis points.

---

#### abs-diff

```
(abs-diff (a uint) (b uint))
```

Returns the absolute difference between two unsigned integers.

| Parameter | Type | Description |
|---|---|---|
| a | uint | First value |
| b | uint | Second value |

**Returns:** `uint`.

---

#### get-full-profile

```
(get-full-profile (strategy-id uint))
```

Returns a combined tuple containing the strategy record, sustainability metrics, and risk profile in a single call.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Unique strategy identifier |

**Returns:** `(ok { strategy, sustain, risk-profile })` or `ERR-NOT-FOUND`.

---

#### meets-quality-threshold

```
(meets-quality-threshold
  (strategy-id  uint)
  (min-health   uint)
  (min-apy-bps  uint)
  (max-dd-bps   uint)
  (min-risk-adj uint))
```

Evaluates whether a strategy satisfies a set of caller-defined quality criteria. Requires at least `MIN-SNAPSHOTS` (3) before returning a meaningful result.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Strategy to evaluate |
| min-health | uint | Minimum acceptable health score (0-100) |
| min-apy-bps | uint | Minimum average gross APY in basis points |
| max-dd-bps | uint | Maximum acceptable drawdown in basis points |
| min-risk-adj | uint | Minimum acceptable risk-adjusted score |

**Returns:** `(ok bool)` — `true` if all thresholds are met, `false` otherwise.

---

#### get-net-tvl

```
(get-net-tvl (strategy-id uint))
```

Calculates net TVL as `total-deposited` minus `total-withdrawn`, flooring at zero.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Unique strategy identifier |

**Returns:** `(ok uint)` or `ERR-NOT-FOUND`.

---

#### get-avg-net-apy

```
(get-avg-net-apy (strategy-id uint))
```

Returns the average net APY computed from accumulated sustainability data. Requires at least `MIN-SNAPSHOTS` (3) snapshots.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Unique strategy identifier |

**Returns:** `(ok uint)` — average net APY in basis points, or `ERR-INSUFFICIENT-SAMPLES` / `ERR-NOT-FOUND`.

---

#### compare-risk-adj

```
(compare-risk-adj (strategy-a uint) (strategy-b uint))
```

Compares two strategies by their risk-adjusted score.

| Parameter | Type | Description |
|---|---|---|
| strategy-a | uint | First strategy ID |
| strategy-b | uint | Second strategy ID |

**Returns:** `(ok bool)` — `true` if strategy A has a greater-than-or-equal risk-adjusted score compared to strategy B.

---

#### get-apy-spread

```
(get-apy-spread (strategy-id uint))
```

Returns the difference between the best and worst observed APY values, indicating APY range volatility. Requires at least `MIN-SNAPSHOTS`.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Unique strategy identifier |

**Returns:** `(ok uint)` — spread in basis points, or `ERR-INSUFFICIENT-SAMPLES` / `ERR-NOT-FOUND`.

---

### Public Functions

#### register-strategy

```
(register-strategy
  (name       (string-ascii 64))
  (protocol   (string-ascii 32))
  (asset-pair (string-ascii 32)))
```

Registers a new yield-farming strategy. The caller becomes the owner and is automatically added as a whitelisted recorder. Initializes sustainability and risk-profile maps to zero values.

| Parameter | Type | Description |
|---|---|---|
| name | string-ascii 64 | Descriptive name for the strategy |
| protocol | string-ascii 32 | Protocol name (e.g., "Alex", "Velar") |
| asset-pair | string-ascii 32 | Asset pair identifier (e.g., "STX-USDA") |

**Returns:** `(ok uint)` — the new strategy ID, or `ERR-INVALID-PARAM` if any string is empty.

---

#### deactivate-strategy

```
(deactivate-strategy (strategy-id uint))
```

Marks a strategy as inactive, preventing further snapshot submissions. Only callable by the strategy owner.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Strategy to deactivate |

**Returns:** `(ok true)`, `ERR-NOT-FOUND`, or `ERR-UNAUTHORIZED`.

---

#### reactivate-strategy

```
(reactivate-strategy (strategy-id uint))
```

Restores a previously deactivated strategy to active status. Only callable by the strategy owner.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Strategy to reactivate |

**Returns:** `(ok true)`, `ERR-NOT-FOUND`, or `ERR-UNAUTHORIZED`.

---

#### transfer-strategy-ownership

```
(transfer-strategy-ownership (strategy-id uint) (new-owner principal))
```

Transfers ownership of a strategy to a new principal. The previous owner retains any existing recorder permissions but loses owner-level privileges.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Strategy whose ownership is being transferred |
| new-owner | principal | Address of the new owner |

**Returns:** `(ok true)`, `ERR-NOT-FOUND`, or `ERR-UNAUTHORIZED`.

---

#### add-recorder

```
(add-recorder (strategy-id uint) (recorder principal))
```

Whitelists a principal to submit performance snapshots for a strategy. Only the strategy owner may call this.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Target strategy |
| recorder | principal | Address to whitelist |

**Returns:** `(ok true)`, `ERR-NOT-FOUND`, or `ERR-UNAUTHORIZED`.

---

#### remove-recorder

```
(remove-recorder (strategy-id uint) (recorder principal))
```

Revokes a principal's permission to submit snapshots for a strategy. Only the strategy owner may call this.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Target strategy |
| recorder | principal | Address to revoke |

**Returns:** `(ok true)`, `ERR-NOT-FOUND`, or `ERR-UNAUTHORIZED`.

---

#### record-deposit

```
(record-deposit (strategy-id uint) (amount uint))
```

Records a deposit amount against the strategy's cumulative deposit total. Only the owner may call this, and the strategy must be active.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Target strategy |
| amount | uint | Deposit amount (must be greater than zero) |

**Returns:** `(ok true)`, `ERR-NOT-FOUND`, `ERR-STRATEGY-INACTIVE`, `ERR-UNAUTHORIZED`, or `ERR-INVALID-PARAM`.

---

#### record-withdrawal

```
(record-withdrawal (strategy-id uint) (amount uint))
```

Records a withdrawal amount against the strategy's cumulative withdrawal total. Only the owner may call this, and the strategy must be active.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Target strategy |
| amount | uint | Withdrawal amount (must be greater than zero) |

**Returns:** `(ok true)`, `ERR-NOT-FOUND`, `ERR-STRATEGY-INACTIVE`, `ERR-UNAUTHORIZED`, or `ERR-INVALID-PARAM`.

---

#### submit-snapshot

```
(submit-snapshot
  (strategy-id   uint)
  (tvl           uint)
  (apy-bps       uint)
  (fee-bps       uint)
  (il-bps        uint)
  (reward-tokens uint)
  (gas-cost      uint))
```

Submits a performance snapshot for a strategy. The caller must be the strategy owner or a whitelisted recorder. Atomically updates sustainability metrics and the risk-adjusted return profile.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Target strategy |
| tvl | uint | Total value locked at the time of recording |
| apy-bps | uint | Gross annualised yield in basis points |
| fee-bps | uint | Protocol fee in basis points (must not exceed 10000) |
| il-bps | uint | Impermanent loss estimate in basis points (must not exceed 10000) |
| reward-tokens | uint | Reward token units accrued |
| gas-cost | uint | Gas cost incurred |

**Returns:** `(ok uint)` — the new snapshot ID, or one of `ERR-NOT-FOUND`, `ERR-STRATEGY-INACTIVE`, `ERR-UNAUTHORIZED`, `ERR-INVALID-PARAM`.

---

### Administrative Functions

#### admin-deactivate-strategy

```
(admin-deactivate-strategy (strategy-id uint))
```

Allows the contract owner to forcibly deactivate any strategy in an emergency. This bypasses normal ownership checks on the strategy itself.

| Parameter | Type | Description |
|---|---|---|
| strategy-id | uint | Strategy to deactivate |

**Returns:** `(ok true)`, `ERR-NOT-FOUND`, or `ERR-NOT-OWNER`.

---

## Error Reference

| Constant | Code | Meaning |
|---|---|---|
| ERR-NOT-OWNER | u100 | Caller is not the contract owner |
| ERR-NOT-FOUND | u101 | Requested entity does not exist |
| ERR-ALREADY-EXISTS | u102 | Entity already exists (reserved) |
| ERR-UNAUTHORIZED | u103 | Caller lacks permission for this action |
| ERR-INVALID-PARAM | u104 | A parameter value failed validation |
| ERR-STRATEGY-INACTIVE | u105 | Operation requires an active strategy |
| ERR-SNAPSHOT-EXISTS | u106 | Snapshot already recorded (reserved) |
| ERR-ZERO-DURATION | u107 | Duration-based calculation with zero duration (reserved) |
| ERR-INSUFFICIENT-SAMPLES | u108 | Not enough snapshots to compute the requested metric |

---

## Constants and Parameters

| Constant | Value | Description |
|---|---|---|
| BPS | 10000 | Basis-point denominator; 10000 = 100% |
| MIN-SNAPSHOTS | 3 | Minimum snapshots before risk/APY analytics are valid |
| Snapshot index cap | 200 | Maximum snapshot IDs stored per strategy |

All rate values in this contract are expressed in basis points. To convert a percentage to basis points multiply by 100. For example, 5% APY is represented as `u500`.

---

## Analytics and Scoring

### Health Score (0 to 100)

The health score is a composite metric computed on every snapshot submission from three inputs:

- **Consecutive positive returns** — contributes up to 40 points. Each consecutive snapshot with a positive net APY adds 4 points, capped at 10 streaks (40 points maximum).
- **Average gross APY** — contributes up to 40 points. Scaled as `avg-apy-bps * 40 / 1000`, capped at 40. A 1000 bps (10%) average APY yields the full 40 points.
- **Maximum drawdown penalty** — deducts up to 20 points. Scaled as `max-drawdown-bps * 20 / 5000`. A 5000 bps (50%) maximum IL removes the full 20 points.

### Volatility

Volatility is approximated using a running mean absolute deviation of gross APY values across snapshots. This provides a lightweight, gas-efficient proxy without requiring full historical data on-chain.

### Risk-Adjusted Score

```
risk-adj-score = (net-return-bps * 100) / volatility-bps
```

A higher score indicates better return per unit of observed volatility. The score is zero when volatility is zero to avoid division errors. It is comparable across strategies using `compare-risk-adj`.

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for Clarinet's JavaScript test tooling)
- Git

### Setup

Clone your project repository and navigate into it:

```bash
git clone <your-repo-url>
cd harvestsig
```

Install Clarinet if not already installed:

```bash
brew install clarinet
```

or via the installer script:

```bash
curl -L https://github.com/hirosystems/clarinet/releases/latest/download/clarinet-linux-x64.tar.gz | tar xz
sudo mv clarinet /usr/local/bin
```

Verify the installation:

```bash
clarinet --version
```

### Project Initialization

If starting from scratch, initialize a new Clarinet project and place the contract file:

```bash
clarinet new harvestsig
cd harvestsig
```

Copy `harvestsig.clar` into the `contracts/` directory. Then register it in `Clarinet.toml`:

```toml
[contracts.harvestsig]
path = "contracts/harvestsig.clar"
clarity_version = 3
epoch = "3.0"
```

### Check the Contract

```bash
clarinet check
```

This runs the Clarity type checker and static analysis over the contract. All errors must be resolved before deployment.

### Run Tests

```bash
clarinet test
```

To run tests with cost analysis output:

```bash
clarinet test --costs
```

### Interactive Console

Launch an in-memory Clarinet console to call functions manually:

```bash
clarinet console
```

Example session:

```
>> (contract-call? .harvestsig register-strategy "My Farm" "Alex" "STX-USDA")
(ok u1)

>> (contract-call? .harvestsig submit-snapshot u1 u500000 u850 u50 u30 u100 u10)
(ok u1)

>> (contract-call? .harvestsig get-full-profile u1)
(ok { strategy: { ... }, sustain: { ... }, risk-profile: { ... } })
```

---

## Deployment

### Testnet Deployment

Ensure you have a funded Stacks testnet account. Configure your deployer key in `settings/Testnet.toml`:

```toml
[accounts.deployer]
mnemonic = "your twenty four word mnemonic phrase here"
```

Deploy to testnet using Clarinet:

```bash
clarinet deployments apply --testnet
```

Or generate the deployment plan first for review:

```bash
clarinet deployments generate --testnet
```

This creates a deployment plan file under `deployments/`. Review it, then apply:

```bash
clarinet deployments apply --testnet --deployment deployments/default.testnet-plan.yaml
```

### Mainnet Deployment

Configure your mainnet deployer account in `settings/Mainnet.toml` following the same pattern as testnet. Then:

```bash
clarinet deployments generate --mainnet
clarinet deployments apply --mainnet
```

Confirm the transaction on-chain using the [Stacks Explorer](https://explorer.stacks.co).

### Post-Deployment Verification

After deployment, verify the contract is live by calling a read-only function:

```bash
curl https://api.mainnet.hiro.so/v2/contracts/call-read/<deployer-address>/harvestsig/get-total-strategies \
  -X POST \
  -H "Content-Type: application/json" \
  -d '{"sender": "<deployer-address>", "arguments": []}'
```

---

## Usage Examples

### Register a Strategy and Submit Snapshots

```clarity
;; Register
(contract-call? .harvestsig register-strategy
  "STX-USDA Stable Farm"
  "Alex"
  "STX-USDA")

;; Add a trusted off-chain oracle as a recorder
(contract-call? .harvestsig add-recorder u1 'SP2J6Y09X3MK1QXF2X9XG9T5XKCK5Y2V9MSNT3ZAH)

;; Submit first snapshot (apy=8.5%, fee=0.5%, il=0.3%)
(contract-call? .harvestsig submit-snapshot u1 u1000000 u850 u50 u30 u120 u12)

;; Submit second snapshot
(contract-call? .harvestsig submit-snapshot u1 u1050000 u900 u50 u25 u130 u11)

;; Submit third snapshot (now meets MIN-SNAPSHOTS)
(contract-call? .harvestsig submit-snapshot u1 u1020000 u820 u50 u40 u110 u13)

;; Read analytics
(contract-call? .harvestsig get-avg-net-apy u1)
(contract-call? .harvestsig get-full-profile u1)

;; Screen against quality thresholds (min-health=50, min-apy=500bps, max-dd=1000bps, min-risk-adj=10)
(contract-call? .harvestsig meets-quality-threshold u1 u50 u500 u1000 u10)
```

### Compare Two Strategies

```clarity
;; Returns (ok true) if strategy 1 has >= risk-adjusted score vs strategy 2
(contract-call? .harvestsig compare-risk-adj u1 u2)
```

### Track Deposits and Withdrawals

```clarity
(contract-call? .harvestsig record-deposit u1 u500000)
(contract-call? .harvestsig record-withdrawal u1 u100000)
(contract-call? .harvestsig get-net-tvl u1)
```