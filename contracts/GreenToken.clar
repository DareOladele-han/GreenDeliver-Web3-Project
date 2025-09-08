;; GreenToken.clar
;; A sophisticated fungible token contract for GREEN tokens in the GreenDeliver ecosystem.
;; Implements SIP-010 trait with additional features for eco-incentives, such as metadata on mints,
;; pausing, minter management, and burn with reason tracking.
;; Designed for rewarding green deliveries, with integration points for other contracts.

(define-trait sip-010-trait
  (
    (transfer (uint principal principal (optional (buff 34))) (response bool uint))
    (get-name () (response (string-ascii 32) uint))
    (get-symbol () (response (string-ascii 32) uint))
    (get-decimals () (response uint uint))
    (get-balance (principal) (response uint uint))
    (get-total-supply () (response uint uint))
    (get-token-uri () (response (optional (string-utf8 256)) uint))
  )
)

(define-fungible-token green-token u1000000000) ;; Max supply: 1 billion

(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-PAUSED (err u101))
(define-constant ERR-INVALID-AMOUNT (err u102))
(define-constant ERR-INVALID-RECIPIENT (err u103))
(define-constant ERR-INVALID-MINTER (err u104))
(define-constant ERR-ALREADY-REGISTERED (err u105))
(define-constant ERR-METADATA-TOO-LONG (err u106))
(define-constant ERR-MAX-SUPPLY-REACHED (err u107))
(define-constant ERR-BURN-REASON-REQUIRED (err u108))
(define-constant MAX-METADATA-LEN u500)

(define-data-var paused bool false)
(define-data-var admin principal CONTRACT-OWNER)
(define-data-var token-uri (optional (string-utf8 256)) none)
(define-data-var total-supply uint u0) ;; Track separately for SIP-010

(define-map minters principal bool)
(define-map mint-records uint { amount: uint, recipient: principal, metadata: (string-utf8 500), timestamp: uint })
(define-map burn-records uint { amount: uint, burner: principal, reason: (string-utf8 200), timestamp: uint })
(define-data-var mint-counter uint u0)
(define-data-var burn-counter uint u0)

;; SIP-010 Functions

(define-public (transfer (amount uint) (sender principal) (recipient principal) (memo (optional (buff 34))))
  (begin
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (is-eq tx-sender sender) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (not (is-eq recipient CONTRACT-OWNER)) ERR-INVALID-RECIPIENT) ;; Example restriction
    (try! (ft-transfer? green-token amount sender recipient))
    (ok true)
  )
)

(define-read-only (get-name)
  (ok "GreenToken")
)

(define-read-only (get-symbol)
  (ok "GREEN")
)

(define-read-only (get-decimals)
  (ok u6)
)

(define-read-only (get-balance (account principal))
  (ok (ft-get-balance green-token account))
)

(define-read-only (get-total-supply)
  (ok (var-get total-supply))
)

(define-read-only (get-token-uri)
  (ok (var-get token-uri))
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

(define-public (add-minter (minter principal))
  (begin
    (asserts! (is-eq tx-sender (var-get admin)) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? minters minter)) ERR-ALREADY-REGISTERED)
    (map-set minters minter true)
    (ok true)
  )
)

(define-public (remove-minter (minter principal))
  (begin
    (asserts! (is-eq tx-sender (var-get admin)) ERR-NOT-AUTHORIZED)
    (map-set minters minter false)
    (ok true)
  )
)

(define-public (set-token-uri (new-uri (string-utf8 256)))
  (begin
    (asserts! (is-eq tx-sender (var-get admin)) ERR-NOT-AUTHORIZED)
    (var-set token-uri (some new-uri))
    (ok true)
  )
)

;; Minting Functions

(define-public (mint (amount uint) (recipient principal) (metadata (string-utf8 500)))
  (begin
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (unwrap-panic (map-get? minters tx-sender)) ERR-INVALID-MINTER)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (not (is-eq recipient CONTRACT-OWNER)) ERR-INVALID-RECIPIENT)
    (asserts! (<= (len metadata) MAX-METADATA-LEN) ERR-METADATA-TOO-LONG)
    (asserts! (<= (+ (var-get total-supply) amount) (ft-get-supply green-token)) ERR-MAX-SUPPLY-REACHED)
    (try! (ft-mint? green-token amount recipient))
    (let ((id (+ (var-get mint-counter) u1)))
      (map-set mint-records id { amount: amount, recipient: recipient, metadata: metadata, timestamp: block-height })
      (var-set mint-counter id)
      (var-set total-supply (+ (var-get total-supply) amount))
      (ok id)
    )
  )
)

(define-read-only (get-mint-record (id uint))
  (map-get? mint-records id)
)

;; Burning Functions

(define-public (burn (amount uint) (reason (string-utf8 200)))
  (begin
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (> (len reason) u0) ERR-BURN-REASON-REQUIRED)
    (asserts! (>= (ft-get-balance green-token tx-sender) amount) ERR-INVALID-AMOUNT)
    (try! (ft-burn? green-token amount tx-sender))
    (let ((id (+ (var-get burn-counter) u1)))
      (map-set burn-records id { amount: amount, burner: tx-sender, reason: reason, timestamp: block-height })
      (var-set burn-counter id)
      (var-set total-supply (- (var-get total-supply) amount))
      (ok id)
    )
  )
)

(define-read-only (get-burn-record (id uint))
  (map-get? burn-records id)
)

;; Additional Read-Only

(define-read-only (is-minter (account principal))
  (default-to false (map-get? minters account))
)

(define-read-only (is-paused)
  (var-get paused)
)

;; Initialization
(map-set minters CONTRACT-OWNER true)
(var-set total-supply (ft-get-supply green-token))