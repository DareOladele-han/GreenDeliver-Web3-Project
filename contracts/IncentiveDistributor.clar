;; IncentiveDistributor.clar
;; Sophisticated contract for distributing GREEN token rewards based on verified green deliveries.
;; Integrates with DeliveryRegistry and GreenToken. Calculates rewards dynamically based on carbon scores,
;; with tiered rewards, multipliers for repeat green actions, and governance-set parameters.
;; Includes vesting for rewards, slashing for disputes, and event emissions.

(use-trait sip-010-trait .GreenToken.sip-010-trait)
(use-trait delivery-registry-trait .DeliveryRegistry.delivery-registry-trait)

(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u300))
(define-constant ERR-NOT-VERIFIED (err u301))
(define-constant ERR-INVALID-SCORE (err u302))
(define-constant ERR-PAUSED (err u303))
(define-constant ERR-VESTING-NOT-READY (err u304))
(define-constant ERR-NO-REWARD (err u305))
(define-constant ERR-ALREADY-CLAIMED (err u306))
(define-constant MAX-CARBON-SCORE u100)
(define-constant MIN-REWARD u10)

(define-data-var paused bool false)
(define-data-var admin principal CONTRACT-OWNER)
(define-data-var base-reward uint u100)
(define-data-var score-multiplier uint u2)
(define-data-var vesting-period uint u144) ;; ~1 day in blocks

(define-map rewards uint { delivery-id: uint, amount: uint, claimant: principal, vested-at: uint, claimed: bool })
(define-map repeat-bonuses principal uint) ;; Count of green deliveries per user for bonus
(define-map slashed-rewards uint uint) ;; Delivery ID to slashed amount
(define-data-var reward-counter uint u0)

;; Events (simulated via prints for now)
(define-private (emit-reward-distributed (id uint) (amount uint))
  (print { event: "reward-distributed", id: id, amount: amount })
)

;; Admin Functions

(define-public (set-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender (var-get admin)) ERR-NOT-AUTHORIZED)
    (var-set admin new-admin)
    (ok true)
  )
)

(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender (var-get admin)) ERR-NOT-AUTHORIZED)
    (var-set paused true)
    (ok true)
  )
)

(define-public (unpause-contract)
  (begin
    (asserts! (is-eq tx-sender (var-get admin)) ERR-NOT-AUTHORIZED)
    (var-set paused false)
    (ok true)
  )
)

(define-public (set-base-reward (new-base uint))
  (begin
    (asserts! (is-eq tx-sender (var-get admin)) ERR-NOT-AUTHORIZED)
    (var-set base-reward new-base)
    (ok true)
  )
)

(define-public (set-score-multiplier (new-multiplier uint))
  (begin
    (asserts! (is-eq tx-sender (var-get admin)) ERR-NOT-AUTHORIZED)
    (var-set score-multiplier new-multiplier)
    (ok true)
  )
)

(define-public (set-vesting-period (new-period uint))
  (begin
    (asserts! (is-eq tx-sender (var-get admin)) ERR-NOT-AUTHORIZED)
    (var-set vesting-period new-period)
    (ok true)
  )
)

;; Core Functions

(define-public (calculate-reward (delivery-id uint) (registry-contract <delivery-registry-trait>))
  (let
    (
      (delivery (unwrap! (contract-call? registry-contract get-delivery delivery-id) ERR-NOT-VERIFIED))
      (score (get carbon-score delivery))
      (sender (get sender delivery))
      (repeat-count (default-to u0 (map-get? repeat-bonuses sender)))
      (base (var-get base-reward))
      (multiplier (var-get score-multiplier))
      (bonus (* repeat-count u5)) ;; 5% bonus per repeat
      (raw-reward (* base (+ multiplier (- MAX-CARBON-SCORE score))))
      (final-reward (/ (* raw-reward (+ u100 bonus)) u100))
    )
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (is-eq (get status delivery) "verified") ERR-NOT-VERIFIED)
    (asserts! (<= score MAX-CARBON-SCORE) ERR-INVALID-SCORE)
    (asserts! (>= final-reward MIN-REWARD) ERR-NO-REWARD)
    (ok final-reward)
  )
)

(define-public (distribute-reward (delivery-id uint) (token-contract <sip-010-trait>) (registry-contract <delivery-registry-trait>))
  (let
    (
      (reward-amount (unwrap! (calculate-reward delivery-id registry-contract) ERR-NOT-VERIFIED))
      (delivery (unwrap! (contract-call? registry-contract get-delivery delivery-id) ERR-NOT-VERIFIED))
      (claimant (get sender delivery))
      (id (+ (var-get reward-counter) u1))
    )
    (asserts! (is-none (map-get? rewards id)) ERR-ALREADY-CLAIMED)
    (try! (as-contract (contract-call? token-contract transfer reward-amount tx-sender claimant none))) ;; Mint via token contract, but simulate transfer
    (map-set rewards id { delivery-id: delivery-id, amount: reward-amount, claimant: claimant, vested-at: (+ block-height (var-get vesting-period)), claimed: false })
    (map-set repeat-bonuses claimant (+ (default-to u0 (map-get? repeat-bonuses claimant)) u1))
    (var-set reward-counter id)
    (emit-reward-distributed id reward-amount)
    (ok id)
  )
)

(define-public (claim-vested-reward (reward-id uint) (token-contract <sip-010-trait>))
  (let
    (
      (reward (unwrap! (map-get? rewards reward-id) ERR-NOT-VERIFIED))
      (slashed (default-to u0 (map-get? slashed-rewards (get delivery-id reward))))
    )
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (is-eq tx-sender (get claimant reward)) ERR-NOT-AUTHORIZED)
    (asserts! (not (get claimed reward)) ERR-ALREADY-CLAIMED)
    (asserts! (>= block-height (get vested-at reward)) ERR-VESTING-NOT-READY)
    (let ((net-amount (- (get amount reward) slashed)))
      (asserts! (> net-amount u0) ERR-NO-REWARD)
      (try! (as-contract (contract-call? token-contract transfer net-amount tx-sender tx-sender none))) ;; Simulate claim
      (map-set rewards reward-id (merge reward { claimed: true }))
      (ok net-amount)
    )
  )
)

(define-public (slash-reward (reward-id uint) (slash-amount uint))
  (let
    (
      (reward (unwrap! (map-get? rewards reward-id) ERR-NOT-VERIFIED))
    )
    (asserts! (is-eq tx-sender (var-get admin)) ERR-NOT-AUTHORIZED)
    (asserts! (<= slash-amount (get amount reward)) ERR-INVALID-AMOUNT)
    (map-set slashed-rewards (get delivery-id reward) slash-amount)
    (ok true)
  )
)

;; Read-Only

(define-read-only (get-reward-details (id uint))
  (map-get? rewards id)
)

(define-read-only (get-repeat-bonus (account principal))
  (default-to u0 (map-get? repeat-bonuses account))
)

(define-read-only (is-paused)
  (var-get paused)
)

;; Initialization
(var-set base-reward u100)
(var-set score-multiplier u2)
(var-set vesting-period u144)