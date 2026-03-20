# LoopMark

Plastic lifecycle tracker powering circular economy accountability — from resin production through recycling and back.

LoopMark is a Clarity smart contract deployed on the Stacks blockchain that provides an immutable, auditable record of plastic material as it moves through every stage of the supply chain: resin production, compounding, manufacturing, distribution, active use, collection, sorting, processing, and either recycling or final disposal. By anchoring this data on-chain, LoopMark enables producers, recyclers, regulators, and consumers to hold one another accountable and measure real recycling rates with tamper-proof data.

---

## Table of Contents

- [Features](#features)
- [Architecture Overview](#architecture-overview)
- [Reference: Constants](#reference-constants)
  - [Lifecycle Stages](#lifecycle-stages)
  - [Resin Types](#resin-types)
  - [Actor Roles](#actor-roles)
  - [Error Codes](#error-codes)
- [Contract Functions](#contract-functions)
  - [Admin](#admin)
  - [Actor Registration](#actor-registration)
  - [Batch Management](#batch-management)
  - [Lifecycle Advancement](#lifecycle-advancement)
  - [Recycling Certification](#recycling-certification)
  - [Read-Only Queries](#read-only-queries)
- [Installation](#installation)
- [Running Tests](#running-tests)
- [Deployment](#deployment)
- [Data Model](#data-model)
- [License](#license)

---

## Features

- **Full lifecycle tracking** — ten discrete stages from raw resin through recycled material or final disposal, each recorded on-chain with block height, weight, location, and notes.
- **Permissioned actor registry** — six supply-chain roles (producer, manufacturer, distributor, collector, recycler, regulator) with per-principal activation state.
- **Forward-only stage progression** — the contract enforces that a batch can only move forward through stages (except disposal, which is always permitted), preventing fraudulent backdating.
- **Custody chain** — explicit on-chain handoff of custody between registered actors, with an immutable event appended for each transfer.
- **Recycled batch lineage** — recycled batches can spawn new child batches, closing the material loop and maintaining full provenance back to the original resin.
- **Recycling certificates** — regulators and the contract owner can issue on-chain certificates when a batch reaches the recycled stage, providing verifiable proof of circularity.
- **Aggregate statistics** — global and per-resin-type counters track total produced, recycled, and disposed grams. Recycling rates are computed and returned in basis points for precision without floating point.
- **Emergency pause** — the contract owner can pause all state-changing operations without destroying on-chain data.
- **SPI resin code alignment** — resin type constants map directly to the Society of the Plastics Industry numbering system (PET, HDPE, PVC, LDPE, PP, PS, Other).

---

## Architecture Overview

```
Actor Registry
  └── principals register with a role and country code

Batch Lifecycle
  create-batch  ──►  advance-stage  ──►  advance-stage  ──►  ...
      │                                                          │
      │                                              STAGE-RECYCLED  or  STAGE-DISPOSED
      │                                                          │
      └── create-recycled-batch (child) ◄──────────────────────┘

Custody Chain
  batch-custody map tracks current holder
  transfer-custody moves it between actors

Certification
  issue-recycling-certificate (regulator-gated)
```

Every state mutation appends an event to `lifecycle-events`, creating an append-only log for each batch.

---

## Reference: Constants

### Lifecycle Stages

| Constant | Code | Description |
|---|---|---|
| STAGE-RESIN | 1 | Raw resin produced |
| STAGE-COMPOUNDING | 2 | Resin compounded or colored |
| STAGE-MANUFACTURING | 3 | Formed into a product |
| STAGE-DISTRIBUTION | 4 | Shipped to retailer or end user |
| STAGE-USE | 5 | In active use |
| STAGE-COLLECTION | 6 | Collected for recycling |
| STAGE-SORTING | 7 | Sorted by resin type |
| STAGE-PROCESSING | 8 | Cleaned, shredded, or pelletized |
| STAGE-RECYCLED | 9 | Recycled material ready for reuse (terminal) |
| STAGE-DISPOSED | 10 | End-of-life disposal, not recycled (terminal) |

Stages 9 and 10 are terminal: once a batch reaches either, the `finalized` flag is set to `true` and no further stage advancement is possible.

### Resin Types

| Constant | Code | Material |
|---|---|---|
| RESIN-PET | 1 | Polyethylene Terephthalate |
| RESIN-HDPE | 2 | High-Density Polyethylene |
| RESIN-PVC | 3 | Polyvinyl Chloride |
| RESIN-LDPE | 4 | Low-Density Polyethylene |
| RESIN-PP | 5 | Polypropylene |
| RESIN-PS | 6 | Polystyrene |
| RESIN-OTHER | 7 | Other or mixed resin |

### Actor Roles

| Constant | Code | Description |
|---|---|---|
| ROLE-PRODUCER | 1 | Resin or compound producer |
| ROLE-MANUFACTURER | 2 | Product manufacturer |
| ROLE-DISTRIBUTOR | 3 | Logistics or distributor |
| ROLE-COLLECTOR | 4 | Waste collector |
| ROLE-RECYCLER | 5 | Recycling facility |
| ROLE-REGULATOR | 6 | Auditor or regulator |

### Error Codes

| Constant | Code | Meaning |
|---|---|---|
| ERR-NOT-OWNER | u100 | Caller is not the contract owner |
| ERR-NOT-AUTHORIZED | u101 | Caller lacks the required permission |
| ERR-ALREADY-REGISTERED | u102 | Principal or certificate already exists |
| ERR-NOT-REGISTERED | u103 | Principal is not a registered actor |
| ERR-BATCH-NOT-FOUND | u104 | No batch exists with the given ID |
| ERR-INVALID-STAGE | u105 | Stage code is out of range or incorrect |
| ERR-INVALID-RESIN | u106 | Resin type code is out of range |
| ERR-INVALID-ROLE | u107 | Role code is out of range |
| ERR-INVALID-WEIGHT | u108 | Weight must be greater than zero |
| ERR-STAGE-REGRESSION | u109 | New stage is not forward from current stage |
| ERR-BATCH-FINALIZED | u110 | Batch has already reached a terminal stage |
| ERR-RECYCLED-EXCEEDS | u111 | Recycled grams exceed original batch weight |
| ERR-NOT-COLLECTABLE | u112 | Batch is not in a collectable state |
| ERR-INVALID-PARAM | u113 | A required string parameter is empty |
| ERR-PAUSED | u114 | Contract is currently paused |

---

## Contract Functions

### Admin

#### `set-paused`

```
(set-paused (paused bool)) -> (response bool uint)
```

Pauses or unpauses all state-changing operations. Only the contract owner may call this function. When paused, every public function that mutates state returns `ERR-PAUSED`. Read-only queries are unaffected.

| Parameter | Type | Description |
|---|---|---|
| paused | bool | `true` to pause, `false` to unpause |

---

### Actor Registration

#### `register-actor`

```
(register-actor (name (string-ascii 64)) (role uint) (country-code (string-ascii 3))) -> (response principal uint)
```

Registers the calling principal as a supply-chain actor. Each principal may only be registered once. Returns the caller's principal on success.

| Parameter | Type | Description |
|---|---|---|
| name | string-ascii 64 | Human-readable name of the organization |
| role | uint | One of the ROLE-* constants (1–6) |
| country-code | string-ascii 3 | ISO 3166-1 alpha-3 country code (e.g. "USA", "DEU") |

---

#### `update-actor`

```
(update-actor (name (string-ascii 64)) (country-code (string-ascii 3))) -> (response bool uint)
```

Allows a registered actor to update their display name and country code. The role cannot be changed after registration.

| Parameter | Type | Description |
|---|---|---|
| name | string-ascii 64 | Updated organization name |
| country-code | string-ascii 3 | Updated ISO 3166-1 alpha-3 country code |

---

#### `deactivate-actor`

```
(deactivate-actor (who principal)) -> (response bool uint)
```

Sets the target actor's `active` flag to `false`, preventing them from creating batches, advancing stages, or transferring custody. Owner-only.

| Parameter | Type | Description |
|---|---|---|
| who | principal | The principal to deactivate |

---

#### `reactivate-actor`

```
(reactivate-actor (who principal)) -> (response bool uint)
```

Restores a previously deactivated actor's `active` flag to `true`. Owner-only.

| Parameter | Type | Description |
|---|---|---|
| who | principal | The principal to reactivate |

---

### Batch Management

#### `create-batch`

```
(create-batch
  (resin-type   uint)
  (weight-grams uint)
  (description  (string-ascii 128))
  (location     (string-ascii 64))
  (notes        (string-ascii 128))) -> (response uint uint)
```

Registers a new plastic batch at `STAGE-RESIN`. The caller must be an active, registered actor. Returns the new batch ID on success. Increments global and per-resin production counters and appends the first lifecycle event.

| Parameter | Type | Description |
|---|---|---|
| resin-type | uint | One of the RESIN-* constants (1–7) |
| weight-grams | uint | Mass of the batch in grams (must be > 0) |
| description | string-ascii 128 | Brief description of the material or product |
| location | string-ascii 64 | Geographic or facility location at creation |
| notes | string-ascii 128 | Free-form notes for the creation event |

---

#### `create-recycled-batch`

```
(create-recycled-batch
  (parent-batch-id uint)
  (weight-grams    uint)
  (description     (string-ascii 128))
  (location        (string-ascii 64))
  (notes           (string-ascii 128))) -> (response uint uint)
```

Creates a new batch derived from an existing batch that has reached `STAGE-RECYCLED`. The child batch inherits the resin type of the parent and starts at `STAGE-RESIN`, completing the circular loop. The `parent-batch` field on the new record stores the originating batch ID for full provenance tracing.

| Parameter | Type | Description |
|---|---|---|
| parent-batch-id | uint | ID of the recycled parent batch |
| weight-grams | uint | Mass of the new batch in grams (must be > 0) |
| description | string-ascii 128 | Description of the recycled material |
| location | string-ascii 64 | Location where the new batch originates |
| notes | string-ascii 128 | Free-form notes |

---

### Lifecycle Advancement

#### `advance-stage`

```
(advance-stage
  (batch-id   uint)
  (new-stage  uint)
  (weight-out uint)
  (location   (string-ascii 64))
  (notes      (string-ascii 128))) -> (response uint uint)
```

Moves a batch forward to a new lifecycle stage. The caller must be the current custodian of the batch and an active actor. Stage numbers must increase (disposal to `STAGE-DISPOSED` is always permitted from any stage). When the batch reaches `STAGE-RECYCLED` or `STAGE-DISPOSED`, it is marked `finalized` and global statistics are updated. Returns the new stage code on success.

| Parameter | Type | Description |
|---|---|---|
| batch-id | uint | ID of the batch to advance |
| new-stage | uint | Target stage code (1–10) |
| weight-out | uint | Grams of material exiting this stage (0 if unknown) |
| location | string-ascii 64 | Location where this stage occurs |
| notes | string-ascii 128 | Free-form notes for this event |

---

#### `transfer-custody`

```
(transfer-custody
  (batch-id  uint)
  (recipient principal)
  (location  (string-ascii 64))
  (notes     (string-ascii 128))) -> (response principal uint)
```

Transfers custody of a batch to another registered, active actor without advancing the lifecycle stage. Both caller and recipient must be active. An event is appended to the lifecycle log recording the handoff. Returns the recipient principal on success.

| Parameter | Type | Description |
|---|---|---|
| batch-id | uint | ID of the batch to transfer |
| recipient | principal | Principal of the new custodian |
| location | string-ascii 64 | Location of the custody transfer |
| notes | string-ascii 128 | Free-form notes for the handoff event |

---

### Recycling Certification

#### `issue-recycling-certificate`

```
(issue-recycling-certificate (batch-id uint)) -> (response uint uint)
```

Issues an on-chain recycling certificate for a batch that has reached `STAGE-RECYCLED`. Only the contract owner or a registered actor with `ROLE-REGULATOR` may call this function. A certificate can only be issued once per batch. The certificate records the issuing principal, the amount recycled in grams, the resin type, and the block height of issuance.

| Parameter | Type | Description |
|---|---|---|
| batch-id | uint | ID of the recycled batch to certify |

---

### Read-Only Queries

#### `get-actor`

```
(get-actor (who principal)) -> (optional { name, role, country-code, active, registered-at, batch-count })
```

Returns the full actor record for a given principal, or `none` if the principal is not registered.

---

#### `get-batch`

```
(get-batch (batch-id uint)) -> (optional { creator, resin-type, weight-grams, description, current-stage, created-at, updated-at, finalized, recycled-grams, parent-batch })
```

Returns the full batch record for a given batch ID, or `none` if it does not exist.

---

#### `get-custody`

```
(get-custody (batch-id uint)) -> (optional principal)
```

Returns the principal currently holding custody of the specified batch.

---

#### `get-lifecycle-event`

```
(get-lifecycle-event (batch-id uint) (event-index uint)) -> (optional { stage, actor, weight-in, weight-out, location, notes, block })
```

Returns a single lifecycle event by batch ID and zero-based event index.

---

#### `get-event-count`

```
(get-event-count (batch-id uint)) -> uint
```

Returns the total number of lifecycle events logged for a batch, including custody transfers.

---

#### `get-certificate`

```
(get-certificate (batch-id uint)) -> (optional { issued-to, recycled-grams, resin-type, issued-at, certifier })
```

Returns the recycling certificate for a batch, or `none` if one has not been issued.

---

#### `get-resin-stats`

```
(get-resin-stats (resin-type uint)) -> { total-produced, total-recycled, total-disposed, batch-count }
```

Returns aggregate weight statistics (in grams) and batch count for a specific resin type.

---

#### `get-actor-batch`

```
(get-actor-batch (actor principal) (index uint)) -> (optional uint)
```

Returns the batch ID at a given index in an actor's batch list. Use `get-actor` to retrieve the actor's `batch-count` to know the valid index range (0 to batch-count minus 1).

---

#### `get-global-stats`

```
(get-global-stats) -> { total-batches, total-plastic-produced, total-plastic-recycled, total-plastic-disposed, next-batch-id, paused }
```

Returns contract-wide aggregate statistics including total batches registered, total grams produced, recycled, and disposed, the next available batch ID, and the current pause state.

---

#### `get-recycling-rate-bps`

```
(get-recycling-rate-bps (resin-type uint)) -> uint
```

Returns the recycling rate for a specific resin type expressed in basis points (0–10000). Divide the result by 100 to obtain a percentage. Returns 0 if no material of that resin type has been produced.

Example: a return value of `2500` means 25.00% of produced grams were recycled.

---

#### `get-global-recycling-rate-bps`

```
(get-global-recycling-rate-bps) -> uint
```

Returns the global recycling rate across all resin types in basis points. Returns 0 if no plastic has been produced.

---

#### `is-certified`

```
(is-certified (batch-id uint)) -> bool
```

Returns `true` if a recycling certificate has been issued for the given batch ID.

---

#### `get-current-stage`

```
(get-current-stage (batch-id uint)) -> (optional uint)
```

Returns the current stage code for a batch, or `none` if the batch does not exist.

---

#### `stage-label`

```
(stage-label (stage uint)) -> (optional (string-ascii 16))
```

Returns a human-readable ASCII label for a stage code (e.g., `u3` returns `(some "manufacturing")`), or `none` for an invalid code.

---

#### `resin-label`

```
(resin-label (resin-type uint)) -> (optional (string-ascii 8))
```

Returns the SPI abbreviation string for a resin type code (e.g., `u1` returns `(some "PET")`), or `none` for an invalid code.

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for running Clarinet's JavaScript test harness if used)
- [Git](https://git-scm.com/)

### Install Clarinet

On macOS using Homebrew:

```sh
brew install clarinet
```

On Linux or Windows (using the installer script):

```sh
curl -L https://github.com/hirosystems/clarinet/releases/latest/download/clarinet-linux-x64.tar.gz | tar xz
sudo mv clarinet /usr/local/bin
```

Verify the installation:

```sh
clarinet --version
```

### Clone the Repository

```sh
git clone https://github.com/your-org/loopmark.git
cd loopmark
```

### Project Structure

```
loopmark/
├── Clarinet.toml
├── contracts/
│   └── loopmark.clar
├── settings/
│   ├── Devnet.toml
│   ├── Testnet.toml
│   └── Mainnet.toml
└── tests/
    └── loopmark_test.ts
```

### Check Contract Syntax

```sh
clarinet check
```

This command parses and type-checks all Clarity contracts in the project without deploying them.

---

## Running Tests

Clarinet ships with a Deno-based test runner. Tests are located in the `tests/` directory.

Run the full test suite:

```sh
clarinet test
```

Run a specific test file:

```sh
clarinet test tests/loopmark_test.ts
```

To open the interactive Clarinet console for manual exploration:

```sh
clarinet console
```

Inside the console you can call any contract function directly, for example:

```clarity
(contract-call? .loopmark register-actor "Acme Resins" u1 "USA")
(contract-call? .loopmark create-batch u1 u500000 "PET pellets batch A" "Houston, TX" "Initial production run")
(contract-call? .loopmark get-global-stats)
```

---

## Deployment

### Devnet (Local)

Start a local Stacks devnet node bundled with Clarinet:

```sh
clarinet integrate
```

This launches a local blockchain, deploys all contracts in `Clarinet.toml`, and starts the Stacks API server. The contract owner will be the deployer address configured in `settings/Devnet.toml`.

### Testnet

1. Obtain testnet STX from the [Stacks Testnet Faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

2. Add your deployer account mnemonic to `settings/Testnet.toml` under the `[accounts.deployer]` section.

3. Deploy using the Stacks CLI or Clarinet:

```sh
clarinet deployments apply --testnet
```

4. Verify the deployment on the [Hiro Testnet Explorer](https://explorer.hiro.so/?chain=testnet) by searching for your deployer address.

### Mainnet

> Mainnet deployment is irreversible. Audit the contract thoroughly before proceeding.

1. Ensure your deployer wallet holds sufficient STX to cover the deployment transaction fee (variable based on contract size and network congestion).

2. Add your deployer account mnemonic to `settings/Mainnet.toml`.

3. Generate a deployment plan and review it:

```sh
clarinet deployments generate --mainnet
```

4. Apply the deployment:

```sh
clarinet deployments apply --mainnet
```

5. Confirm the contract is live on the [Hiro Mainnet Explorer](https://explorer.hiro.so/) by searching for the contract identifier in the format `<deployer-address>.loopmark`.

### Post-Deployment Setup

After deployment, the contract owner should perform these initial steps in order:

1. Register the owner's principal as a `ROLE-REGULATOR` actor (optional but recommended for certification workflows).
2. Coordinate with supply-chain partners to call `register-actor` with their respective roles.
3. Begin batch creation by calling `create-batch` from a registered producer account.
4. Verify global statistics with `get-global-stats` to confirm the deployment is functioning correctly.

---

## Data Model

### actors map

Keyed by `principal`. Stores registration metadata including name, role, ISO country code, active status, registration block height, and a counter of batches created by that actor.

### batches map

Keyed by `uint` batch ID. Stores the creator, resin type, weight in grams, description, current lifecycle stage, creation and update block heights, finalization flag, amount recycled in grams, and an optional parent batch ID for recycled lineage.

### lifecycle-events map

Keyed by `{ batch-id: uint, event-index: uint }`. Stores the stage, acting principal, grams in, grams out, location, notes, and block height for every lifecycle transition and custody handoff. This is the append-only audit trail.

### batch-custody map

Keyed by `uint` batch ID. Stores the `principal` currently holding custody.

### recycling-certificates map

Keyed by `uint` batch ID. Stores certification details including the recipient principal, recycled grams, resin type, block height, and the certifying principal.

### actor-batch-index map

Keyed by `{ actor: principal, index: uint }`. Provides enumerable access to batch IDs created by a given actor.

### resin-stats map

Keyed by `uint` resin type code. Stores per-resin aggregate counters for total produced, recycled, disposed grams and total batch count.

---

## License

This project is licensed under the MIT License. See `LICENSE` for details.