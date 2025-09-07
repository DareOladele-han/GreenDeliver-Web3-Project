# GreenDeliver Web3 Project

## Overview

GreenDeliver is a decentralized Web3 platform built on the Stacks blockchain using Clarity smart contracts. It incentivizes eco-friendly delivery options through cryptocurrency rewards, while providing mechanisms to address environmental complaints either virtually (via on-chain dispute resolution) or through in-person sustainable methods (like community-led eco-audits). The project solves real-world problems such as:

- **Reducing carbon emissions in logistics**: By rewarding deliveries using electric vehicles, bicycles, or public transport, it encourages sustainable practices in e-commerce and last-mile delivery.
- **Handling eco-complaints transparently**: Users can file complaints about non-green deliveries, resolved via virtual voting or in-person verifications, minimizing paper-based disputes and promoting accountability.
- **Community governance**: Token holders participate in decisions, ensuring the system evolves sustainably.
- **Economic incentives for green behavior**: Delivery providers earn tokens for verified eco-friendly actions, creating a circular economy that funds green initiatives.

The platform involves 6 core smart contracts written in Clarity, deployed on Stacks (which settles on Bitcoin for security). Users interact via a dApp frontend (not included here, but can be built with React and Stacks.js).

## Key Features

- **Incentivized Deliveries**: Delivery agents register shipments and prove eco-friendliness (e.g., via GPS data or oracle feeds) to earn GREEN tokens.
- **Complaint Resolution**: Complaints are filed on-chain; virtual resolutions use DAO voting, while in-person methods involve staked validators conducting sustainable audits (e.g., bike-based site visits).
- **Token Economy**: GREEN is an STX-20 fungible token used for rewards, staking, and governance.
- **Oracle Integration**: For real-world data verification (e.g., carbon footprint calculations).
- **Governance DAO**: Token holders vote on protocol upgrades, complaint thresholds, and reward rates.

## Smart Contracts

The project consists of 6 solid Clarity smart contracts. Each is designed for modularity, security (using Clarity's predictable execution), and integration. Below is a description of each, with sample code snippets. Full deployment requires Stacks tools like Clarinet for testing.

### 1. GreenToken.clar (Fungible Token Contract)
This contract implements the GREEN token (STX-20 compliant) for incentives. It handles minting, burning, and transfers. Rewards are minted based on verified green deliveries.

```clarity
;; GreenToken.clar
(define-fungible-token green-token u1000000000) ;; Max supply: 1 billion

(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant OWNER tx-sender)

(define-public (mint (amount uint) (recipient principal))
  (if (is-eq tx-sender OWNER)
    (ft-mint? green-token amount recipient)
    ERR-NOT-AUTHORIZED
  )
)

(define-public (transfer (amount uint) (sender principal) (recipient principal))
  (ft-transfer? green-token amount sender recipient)
)

(define-read-only (get-balance (account principal))
  (ft-get-balance green-token account)
)
```

### 2. DeliveryRegistry.clar (Delivery Tracking Contract)
Registers deliveries with eco-metadata (e.g., mode: bike/electric/car). Integrates with oracles for verification. Emits events for successful green deliveries.

```clarity
;; DeliveryRegistry.clar
(define-map deliveries uint { sender: principal, mode: (string-ascii 20), carbon-score: uint, status: (string-ascii 10) })
(define-data-var delivery-counter uint u0)

(define-constant ERR-INVALID-MODE (err u200))

(define-public (register-delivery (mode (string-ascii 20)) (carbon-score uint))
  (let ((id (var-get delivery-counter)))
    (if (or (is-eq mode "bike") (is-eq mode "electric") (is-eq mode "public"))
      (begin
        (map-set deliveries id { sender: tx-sender, mode: mode, carbon-score: carbon-score, status: "pending" })
        (var-set delivery-counter (+ id u1))
        (ok id)
      )
      ERR-INVALID-MODE
    )
  )
)

(define-public (verify-delivery (id uint) (verified bool))
  (match (map-get? deliveries id)
    entry
    (if (and verified (is-eq (get sender entry) tx-sender))
      (begin
        (map-set deliveries id (merge entry { status: "verified" }))
        (ok true)
      )
      (ok false)
    )
    (err u201) ;; Not found
  )
)
```

### 3. IncentiveDistributor.clar (Reward Distribution Contract)
Distributes GREEN tokens for verified green deliveries. Calculates rewards based on carbon-score (lower score = higher reward). Calls GreenToken for minting.

```clarity
;; IncentiveDistributor.clar
(use-trait green-token-trait .GreenToken.green-token)

(define-constant REWARD-BASE u100)
(define-constant ERR-NOT-VERIFIED (err u300))

(define-public (distribute-reward (delivery-id uint) (token-contract <green-token-trait>))
  (match (map-get? .DeliveryRegistry.deliveries delivery-id)
    entry
    (if (is-eq (get status entry) "verified")
      (let ((reward (* REWARD-BASE (- u100 (get carbon-score entry)))))
        (try! (contract-call? token-contract mint reward (get sender entry)))
        (ok reward)
      )
      ERR-NOT-VERIFIED
    )
    (err u301)
  )
)
```

### 4. ComplaintSystem.clar (Dispute Resolution Contract)
Handles filing and resolving eco-complaints. Supports virtual (on-chain voting) or in-person (staked validator assignment) modes. Resolves by penalizing or rewarding parties.

```clarity
;; ComplaintSystem.clar
(define-map complaints uint { complainant: principal, delivery-id: uint, mode: (string-ascii 10), status: (string-ascii 10), resolution: (optional bool) })
(define-data-var complaint-counter uint u0)

(define-constant MODE-VIRTUAL "virtual")
(define-constant MODE-INPERSON "inperson")
(define-constant ERR-INVALID-MODE (err u400))

(define-public (file-complaint (delivery-id uint) (mode (string-ascii 10)))
  (let ((id (var-get complaint-counter)))
    (if (or (is-eq mode MODE-VIRTUAL) (is-eq mode MODE-INPERSON))
      (begin
        (map-set complaints id { complainant: tx-sender, delivery-id: delivery-id, mode: mode, status: "open", resolution: none })
        (var-set complaint-counter (+ id u1))
        (ok id)
      )
      ERR-INVALID-MODE
    )
  )
)

(define-public (resolve-complaint (id uint) (valid bool))
  ;; In production, add governance checks or validator staking
  (match (map-get? complaints id)
    entry
    (begin
      (map-set complaints id (merge entry { status: "closed", resolution: (some valid) }))
      (ok true)
    )
    (err u401)
  )
)
```

### 5. EcoOracle.clar (Data Verification Contract)
Provides oracle feeds for real-world data (e.g., carbon calculations from external APIs via trusted oracles). Verifies delivery eco-scores.

```clarity
;; EcoOracle.clar
(define-map oracle-data uint { delivery-id: uint, carbon-score: uint, verified-by: principal })

(define-constant ERR-NOT-ORACLE (err u500))
(define-data-var oracle principal tx-sender) ;; Set to trusted oracle address

(define-public (submit-data (delivery-id uint) (carbon-score uint))
  (if (is-eq tx-sender (var-get oracle))
    (begin
      (map-set oracle-data delivery-id { delivery-id: delivery-id, carbon-score: carbon-score, verified-by: tx-sender })
      (ok true)
    )
    ERR-NOT-ORACLE
  )
)

(define-read-only (get-data (delivery-id uint))
  (map-get? oracle-data delivery-id)
)
```

### 6. GovernanceDAO.clar (DAO Governance Contract)
A simple DAO for voting on protocol parameters (e.g., reward rates). Token holders stake GREEN to vote. Integrates with ComplaintSystem for virtual resolutions.

```clarity
;; GovernanceDAO.clar
(use-trait green-token-trait .GreenToken.green-token)

(define-map proposals uint { proposer: principal, description: (string-ascii 256), votes-for: uint, votes-against: uint, active: bool })
(define-data-var proposal-counter uint u0)
(define-constant MIN-STAKE u1000)

(define-public (create-proposal (description (string-ascii 256)))
  (let ((id (var-get proposal-counter)))
    (map-set proposals id { proposer: tx-sender, description: description, votes-for: u0, votes-against: u0, active: true })
    (var-set proposal-counter (+ id u1))
    (ok id)
  )
)

(define-public (vote (proposal-id uint) (for bool) (amount uint) (token-contract <green-token-trait>))
  (if (>= amount MIN-STAKE)
    (match (map-get? proposals proposal-id)
      entry
      (if (get active entry)
        (begin
          (try! (contract-call? token-contract transfer amount tx-sender (as-contract tx-sender))) ;; Stake
          (if for
            (map-set proposals proposal-id (merge entry { votes-for: (+ (get votes-for entry) amount) }))
            (map-set proposals proposal-id (merge entry { votes-against: (+ (get votes-against entry) amount) }))
          )
          (ok true)
        )
        (err u601)
      )
      (err u602)
    )
    (err u600) ;; Insufficient stake
  )
)

(define-public (end-proposal (id uint))
  ;; Logic to execute if votes-for > votes-against, e.g., update params
  (ok true)
)
```

## Deployment and Usage

1. **Setup**: Use Clarinet to initialize a Stacks project: `clarinet new green-deliver`.
2. **Add Contracts**: Create files for each .clar in `./contracts/`.
3. **Testing**: Run `clarinet test` for unit tests (add your own based on snippets).
4. **Deployment**: Deploy to Stacks testnet/mainnet via Clarinet or Stacks CLI.
5. **Integration**: Build a frontend dApp to call these contracts (e.g., register deliveries, file complaints).
6. **Tokenomics**: Initial GREEN supply minted to DAO treasury. 50% for rewards, 30% for liquidity, 20% for team/community.

## Security Considerations

- Clarity's lack of reentrancy prevents common exploits.
- Use post-conditions for all public functions.
- Oracle should be decentralized (e.g., via Chainlink on Stacks if available).
- Audit before mainnet deployment.

## License

MIT License. Feel free to fork and improve!