;; Property Tokenization Smart Contract
;; Converts real estate assets into tradeable tokens with ownership rights

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_PROPERTY_EXISTS (err u101))
(define-constant ERR_PROPERTY_NOT_FOUND (err u102))
(define-constant ERR_INSUFFICIENT_TOKENS (err u103))
(define-constant ERR_INVALID_AMOUNT (err u104))
(define-constant ERR_TRANSFER_FAILED (err u105))
(define-constant ERR_INSUFFICIENT_BALANCE (err u106))
(define-constant ERR_SELF_TRANSFER (err u107))
(define-constant ERR_INVALID_PERCENTAGE (err u108))
(define-constant ERR_PROPERTY_NOT_ACTIVE (err u109))
(define-constant ERR_MINIMUM_INVESTMENT (err u110))

;; Data Variables
(define-data-var next-property-id uint u1)
(define-data-var contract-admin principal CONTRACT_OWNER)
(define-data-var minimum-investment uint u1000000) ;; 1 STX minimum
(define-data-var platform-fee-percentage uint u250) ;; 2.5% = 250 basis points

;; Property Status
(define-constant PROPERTY_ACTIVE u1)
(define-constant PROPERTY_INACTIVE u0)
(define-constant PROPERTY_SOLD u2)

;; Data Maps
(define-map properties uint {
  name: (string-ascii 100),
  description: (string-ascii 500),
  total-tokens: uint,
  price-per-token: uint,
  property-value: uint,
  owner: principal,
  status: uint,
  created-at: uint,
  location: (string-ascii 200),
  property-type: (string-ascii 50)
})

(define-map property-tokens {property-id: uint, owner: principal} uint)
(define-map user-properties principal (list 100 uint))
(define-map property-investors uint (list 1000 principal))
(define-map total-user-tokens principal uint)
(define-map property-metadata uint {
  legal-documents: (string-ascii 500),
  images: (string-ascii 1000),
  rental-yield: uint,
  last-valuation: uint
})

;; Token balance tracking
(define-map token-balances {property-id: uint, owner: principal} uint)
(define-map approved-transfers {property-id: uint, owner: principal, spender: principal} uint)

;; Read-only functions
(define-read-only (get-property (property-id uint))
  (map-get? properties property-id)
)

(define-read-only (get-property-tokens (property-id uint) (owner principal))
  (default-to u0 (map-get? property-tokens {property-id: property-id, owner: owner}))
)

(define-read-only (get-user-properties (user principal))
  (default-to (list) (map-get? user-properties user))
)

(define-read-only (get-property-investors (property-id uint))
  (default-to (list) (map-get? property-investors property-id))
)

(define-read-only (get-total-user-tokens (user principal))
  (default-to u0 (map-get? total-user-tokens user))
)

(define-read-only (get-next-property-id)
  (var-get next-property-id)
)

(define-read-only (get-property-metadata (property-id uint))
  (map-get? property-metadata property-id)
)

(define-read-only (get-token-balance (property-id uint) (owner principal))
  (default-to u0 (map-get? token-balances {property-id: property-id, owner: owner}))
)

(define-read-only (get-approved-amount (property-id uint) (owner principal) (spender principal))
  (default-to u0 (map-get? approved-transfers {property-id: property-id, owner: owner, spender: spender}))
)

(define-read-only (calculate-ownership-percentage (property-id uint) (owner principal))
  (let ((user-tokens (get-property-tokens property-id owner))
        (property-data (unwrap-panic (get-property property-id)))
        (total-tokens (get total-tokens property-data)))
    (if (> total-tokens u0)
      (/ (* user-tokens u10000) total-tokens)
      u0
    )
  )
)

;; Administrative functions
(define-public (set-contract-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR_UNAUTHORIZED)
    (var-set contract-admin new-admin)
    (ok true)
  )
)

(define-public (set-minimum-investment (new-minimum uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR_UNAUTHORIZED)
    (var-set minimum-investment new-minimum)
    (ok true)
  )
)

(define-public (set-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR_UNAUTHORIZED)
    (asserts! (<= new-fee u1000) ERR_INVALID_PERCENTAGE) ;; Max 10%
    (var-set platform-fee-percentage new-fee)
    (ok true)
  )
)

;; Core tokenization functions
(define-public (tokenize-property 
  (name (string-ascii 100))
  (description (string-ascii 500))
  (total-tokens uint)
  (price-per-token uint)
  (location (string-ascii 200))
  (property-type (string-ascii 50))
  (legal-documents (string-ascii 500))
  (images (string-ascii 1000))
  (rental-yield uint)
)
  (let ((property-id (var-get next-property-id))
        (property-value (* total-tokens price-per-token)))
    (asserts! (> total-tokens u0) ERR_INVALID_AMOUNT)
    (asserts! (> price-per-token u0) ERR_INVALID_AMOUNT)
    (asserts! (is-none (map-get? properties property-id)) ERR_PROPERTY_EXISTS)
    
    ;; Create property record
    (map-set properties property-id {
      name: name,
      description: description,
      total-tokens: total-tokens,
      price-per-token: price-per-token,
      property-value: property-value,
      owner: tx-sender,
      status: PROPERTY_ACTIVE,
      created-at: stacks-block-height,
      location: location,
      property-type: property-type
    })
    
    ;; Set property metadata
    (map-set property-metadata property-id {
      legal-documents: legal-documents,
      images: images,
      rental-yield: rental-yield,
      last-valuation: property-value
    })
    
    ;; Assign all tokens to property owner initially
    (map-set property-tokens {property-id: property-id, owner: tx-sender} total-tokens)
    (map-set token-balances {property-id: property-id, owner: tx-sender} total-tokens)
    
    ;; Update user properties list
    (let ((current-properties (get-user-properties tx-sender)))
      (map-set user-properties tx-sender (unwrap-panic (as-max-len? (append current-properties property-id) u100)))
    )
    
    ;; Initialize investor list
    (map-set property-investors property-id (list tx-sender))
    
    ;; Update total user tokens
    (map-set total-user-tokens tx-sender 
      (+ (get-total-user-tokens tx-sender) total-tokens))
    
    ;; Increment property counter
    (var-set next-property-id (+ property-id u1))
    
    (ok property-id)
  )
)

(define-public (purchase-tokens (property-id uint) (amount uint))
  (let ((property-data (unwrap! (get-property property-id) ERR_PROPERTY_NOT_FOUND))
        (price-per-token (get price-per-token property-data))
        (total-cost (* amount price-per-token))
        (platform-fee (/ (* total-cost (var-get platform-fee-percentage)) u10000))
        (owner-payment (- total-cost platform-fee))
        (property-owner (get owner property-data))
        (current-owner-tokens (get-property-tokens property-id property-owner))
        (current-buyer-tokens (get-property-tokens property-id tx-sender)))
    
    ;; Validation checks
    (asserts! (is-eq (get status property-data) PROPERTY_ACTIVE) ERR_PROPERTY_NOT_ACTIVE)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (>= total-cost (var-get minimum-investment)) ERR_MINIMUM_INVESTMENT)
    (asserts! (>= current-owner-tokens amount) ERR_INSUFFICIENT_TOKENS)
    (asserts! (not (is-eq tx-sender property-owner)) ERR_SELF_TRANSFER)
    
    ;; Transfer STX payment to property owner
    (try! (stx-transfer? owner-payment tx-sender property-owner))
    
    ;; Transfer platform fee to admin
    (if (> platform-fee u0)
      (try! (stx-transfer? platform-fee tx-sender (var-get contract-admin)))
      true
    )
    
    ;; Update token balances
    (map-set property-tokens {property-id: property-id, owner: property-owner} 
      (- current-owner-tokens amount))
    (map-set token-balances {property-id: property-id, owner: property-owner} 
      (- current-owner-tokens amount))
    
    (map-set property-tokens {property-id: property-id, owner: tx-sender} 
      (+ current-buyer-tokens amount))
    (map-set token-balances {property-id: property-id, owner: tx-sender} 
      (+ current-buyer-tokens amount))
    
    ;; Update user properties list if first purchase
    (if (is-eq current-buyer-tokens u0)
      (let ((current-properties (get-user-properties tx-sender)))
        (map-set user-properties tx-sender 
          (unwrap-panic (as-max-len? (append current-properties property-id) u100)))
      )
      true
    )
    
    ;; Add to investors list if not already present
    (let ((current-investors (get-property-investors property-id)))
      (if (is-none (index-of current-investors tx-sender))
        (map-set property-investors property-id 
          (unwrap-panic (as-max-len? (append current-investors tx-sender) u1000)))
        true
      )
    )
    
    ;; Update total user tokens
    (map-set total-user-tokens tx-sender 
      (+ (get-total-user-tokens tx-sender) amount))
    
    (ok amount)
  )
)

(define-public (transfer-tokens (property-id uint) (amount uint) (recipient principal))
  (let ((sender-balance (get-property-tokens property-id tx-sender))
        (recipient-balance (get-property-tokens property-id recipient)))
    
    ;; Validation checks
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (>= sender-balance amount) ERR_INSUFFICIENT_BALANCE)
    (asserts! (not (is-eq tx-sender recipient)) ERR_SELF_TRANSFER)
    
    ;; Update balances
    (map-set property-tokens {property-id: property-id, owner: tx-sender} 
      (- sender-balance amount))
    (map-set token-balances {property-id: property-id, owner: tx-sender} 
      (- sender-balance amount))
    
    (map-set property-tokens {property-id: property-id, owner: recipient} 
      (+ recipient-balance amount))
    (map-set token-balances {property-id: property-id, owner: recipient} 
      (+ recipient-balance amount))
    
    ;; Update user properties for recipient if first tokens
    (if (is-eq recipient-balance u0)
      (let ((current-properties (get-user-properties recipient)))
        (map-set user-properties recipient 
          (unwrap-panic (as-max-len? (append current-properties property-id) u100)))
      )
      true
    )
    
    ;; Add to investors list
    (let ((current-investors (get-property-investors property-id)))
      (if (is-none (index-of current-investors recipient))
        (map-set property-investors property-id 
          (unwrap-panic (as-max-len? (append current-investors recipient) u1000)))
        true
      )
    )
    
    (ok true)
  )
)

(define-public (approve-transfer (property-id uint) (spender principal) (amount uint))
  (begin
    (asserts! (not (is-eq tx-sender spender)) ERR_SELF_TRANSFER)
    (map-set approved-transfers {property-id: property-id, owner: tx-sender, spender: spender} amount)
    (ok true)
  )
)

(define-public (transfer-from (property-id uint) (owner principal) (recipient principal) (amount uint))
  (let ((approved-amount (get-approved-amount property-id owner tx-sender))
        (owner-balance (get-property-tokens property-id owner))
        (recipient-balance (get-property-tokens property-id recipient)))
    
    ;; Validation checks
    (asserts! (>= approved-amount amount) ERR_UNAUTHORIZED)
    (asserts! (>= owner-balance amount) ERR_INSUFFICIENT_BALANCE)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (not (is-eq owner recipient)) ERR_SELF_TRANSFER)
    
    ;; Update balances
    (map-set property-tokens {property-id: property-id, owner: owner} 
      (- owner-balance amount))
    (map-set token-balances {property-id: property-id, owner: owner} 
      (- owner-balance amount))
    
    (map-set property-tokens {property-id: property-id, owner: recipient} 
      (+ recipient-balance amount))
    (map-set token-balances {property-id: property-id, owner: recipient} 
      (+ recipient-balance amount))
    
    ;; Update approval
    (map-set approved-transfers {property-id: property-id, owner: owner, spender: tx-sender} 
      (- approved-amount amount))
    
    (ok true)
  )
)

(define-public (update-property-status (property-id uint) (new-status uint))
  (let ((property-data (unwrap! (get-property property-id) ERR_PROPERTY_NOT_FOUND)))
    (asserts! (is-eq tx-sender (get owner property-data)) ERR_UNAUTHORIZED)
    (map-set properties property-id (merge property-data {status: new-status}))
    (ok true)
  )
)

(define-public (update-property-valuation (property-id uint) (new-valuation uint))
  (let ((property-data (unwrap! (get-property property-id) ERR_PROPERTY_NOT_FOUND))
        (metadata (unwrap! (get-property-metadata property-id) ERR_PROPERTY_NOT_FOUND)))
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR_UNAUTHORIZED)
    (asserts! (> new-valuation u0) ERR_INVALID_AMOUNT)
    (map-set property-metadata property-id (merge metadata {last-valuation: new-valuation}))
    (ok true)
  )
)

;; title: property-tokenization
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

