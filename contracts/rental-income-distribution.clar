;; Rental Income Distribution Smart Contract
;; Automated rental income distribution to token holders based on ownership percentage

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_PROPERTY_NOT_FOUND (err u201))
(define-constant ERR_NO_INCOME_TO_DISTRIBUTE (err u202))
(define-constant ERR_INVALID_AMOUNT (err u203))
(define-constant ERR_DISTRIBUTION_FAILED (err u204))
(define-constant ERR_ALREADY_CLAIMED (err u205))
(define-constant ERR_NO_TOKENS (err u206))
(define-constant ERR_INSUFFICIENT_BALANCE (err u207))
(define-constant ERR_INVALID_PERIOD (err u208))
(define-constant ERR_DISTRIBUTION_NOT_READY (err u209))
(define-constant ERR_EMERGENCY_PAUSE (err u210))

;; Data Variables
(define-data-var contract-admin principal CONTRACT_OWNER)
(define-data-var emergency-pause bool false)
(define-data-var distribution-fee-percentage uint u100) ;; 1% = 100 basis points
(define-data-var minimum-distribution uint u100000) ;; 0.1 STX minimum
(define-data-var next-distribution-id uint u1)

;; Distribution Status
(define-constant DISTRIBUTION_PENDING u1)
(define-constant DISTRIBUTION_ACTIVE u2)
(define-constant DISTRIBUTION_COMPLETED u3)
(define-constant DISTRIBUTION_CANCELLED u4)

;; Data Maps
(define-map rental-income uint {
  property-id: uint,
  total-income: uint,
  distribution-date: uint,
  income-period-start: uint,
  income-period-end: uint,
  status: uint,
  created-by: principal,
  expenses: uint,
  net-income: uint
})

(define-map property-total-income uint uint)
(define-map distribution-claims {distribution-id: uint, investor: principal} {
  amount: uint,
  claimed: bool,
  claim-date: uint
})

(define-map investor-distributions principal (list 1000 uint))
(define-map property-distributions uint (list 200 uint))
(define-map distribution-summary uint {
  total-distributed: uint,
  total-claimed: uint,
  investor-count: uint,
  distribution-completed: bool
})

(define-map investor-earnings principal {
  total-earned: uint,
  total-claimed: uint,
  properties-count: uint,
  last-claim-date: uint
})

(define-map monthly-income {property-id: uint, year: uint, month: uint} {
  gross-income: uint,
  expenses: uint,
  net-income: uint,
  distributed: bool
})

;; Property tokenization contract reference
(define-constant PROPERTY_CONTRACT .property-tokenization)

;; Read-only functions
(define-read-only (get-rental-income (distribution-id uint))
  (map-get? rental-income distribution-id)
)

(define-read-only (get-property-total-income (property-id uint))
  (default-to u0 (map-get? property-total-income property-id))
)

(define-read-only (get-distribution-claim (distribution-id uint) (investor principal))
  (map-get? distribution-claims {distribution-id: distribution-id, investor: investor})
)

(define-read-only (get-investor-distributions (investor principal))
  (default-to (list) (map-get? investor-distributions investor))
)

(define-read-only (get-property-distributions (property-id uint))
  (default-to (list) (map-get? property-distributions property-id))
)

(define-read-only (get-distribution-summary (distribution-id uint))
  (map-get? distribution-summary distribution-id)
)

(define-read-only (get-investor-earnings (investor principal))
  (map-get? investor-earnings investor)
)

(define-read-only (get-monthly-income (property-id uint) (year uint) (month uint))
  (map-get? monthly-income {property-id: property-id, year: year, month: month})
)

(define-read-only (is-emergency-paused)
  (var-get emergency-pause)
)

(define-read-only (get-next-distribution-id)
  (var-get next-distribution-id)
)

(define-private (calculate-investor-share (property-id uint) (investor principal) (total-income uint))
  (let ((property-data (unwrap-panic (contract-call? PROPERTY_CONTRACT get-property property-id)))
        (investor-tokens (contract-call? PROPERTY_CONTRACT get-property-tokens property-id investor))
        (total-tokens (get total-tokens property-data)))
    (if (and (> investor-tokens u0) (> total-tokens u0))
      (/ (* total-income investor-tokens) total-tokens)
      u0
    )
  )
)

(define-read-only (get-claimable-amount (distribution-id uint) (investor principal))
  (match (get-distribution-claim distribution-id investor)
    claim-data (if (get claimed claim-data)
                  u0
                  (get amount claim-data))
    u0
  )
)

(define-read-only (get-total-claimable-for-investor (investor principal))
  (let ((distributions (get-investor-distributions investor)))
    (fold + 
      (map get-claimable-amount-helper distributions)
      u0
    )
  )
)

(define-private (get-claimable-amount-helper (distribution-id uint))
  (get-claimable-amount distribution-id tx-sender)
)

;; Administrative functions
(define-public (set-contract-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR_UNAUTHORIZED)
    (var-set contract-admin new-admin)
    (ok true)
  )
)

(define-public (toggle-emergency-pause)
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR_UNAUTHORIZED)
    (var-set emergency-pause (not (var-get emergency-pause)))
    (ok (var-get emergency-pause))
  )
)

(define-public (set-distribution-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR_UNAUTHORIZED)
    (asserts! (<= new-fee u500) ERR_INVALID_AMOUNT) ;; Max 5%
    (var-set distribution-fee-percentage new-fee)
    (ok true)
  )
)

(define-public (set-minimum-distribution (new-minimum uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR_UNAUTHORIZED)
    (var-set minimum-distribution new-minimum)
    (ok true)
  )
)

;; Core distribution functions
(define-public (record-rental-income 
  (property-id uint)
  (gross-income uint)
  (expenses uint)
  (income-period-start uint)
  (income-period-end uint)
)
  (let ((distribution-id (var-get next-distribution-id))
        (net-income (- gross-income expenses))
        (distribution-fee (/ (* net-income (var-get distribution-fee-percentage)) u10000))
        (distributable-income (- net-income distribution-fee)))
    
    ;; Validation checks
    (asserts! (not (var-get emergency-pause)) ERR_EMERGENCY_PAUSE)
    (asserts! (> gross-income u0) ERR_INVALID_AMOUNT)
    (asserts! (>= gross-income expenses) ERR_INVALID_AMOUNT)
    (asserts! (>= distributable-income (var-get minimum-distribution)) ERR_INVALID_AMOUNT)
    (asserts! (< income-period-start income-period-end) ERR_INVALID_PERIOD)
    
    ;; Verify property exists
    (unwrap! (contract-call? PROPERTY_CONTRACT get-property property-id) ERR_PROPERTY_NOT_FOUND)
    
    ;; Record rental income
    (map-set rental-income distribution-id {
      property-id: property-id,
      total-income: gross-income,
      distribution-date: stacks-block-height,
      income-period-start: income-period-start,
      income-period-end: income-period-end,
      status: DISTRIBUTION_PENDING,
      created-by: tx-sender,
      expenses: expenses,
      net-income: distributable-income
    })
    
    ;; Update property total income
    (map-set property-total-income property-id 
      (+ (get-property-total-income property-id) distributable-income))
    
    ;; Record monthly income
    (let ((year (/ stacks-block-height u52560)) ;; Approximate blocks per year
          (month (mod (/ stacks-block-height u4380) u12))) ;; Approximate blocks per month
      (map-set monthly-income {property-id: property-id, year: year, month: month} {
        gross-income: gross-income,
        expenses: expenses,
        net-income: distributable-income,
        distributed: false
      })
    )
    
    ;; Transfer distribution fee to admin
    (if (> distribution-fee u0)
      (try! (stx-transfer? distribution-fee tx-sender (var-get contract-admin)))
      true
    )
    
    ;; Add to property distributions
    (let ((current-distributions (get-property-distributions property-id)))
      (map-set property-distributions property-id 
        (unwrap-panic (as-max-len? (append current-distributions distribution-id) u200)))
    )
    
    ;; Increment distribution counter
    (var-set next-distribution-id (+ distribution-id u1))
    
    (ok distribution-id)
  )
)

(define-public (calculate-and-prepare-distribution (distribution-id uint))
  (let ((distribution-data (unwrap! (get-rental-income distribution-id) ERR_PROPERTY_NOT_FOUND))
        (property-id (get property-id distribution-data))
        (net-income (get net-income distribution-data))
        (investors (contract-call? PROPERTY_CONTRACT get-property-investors property-id)))
    
    ;; Validation checks
    (asserts! (not (var-get emergency-pause)) ERR_EMERGENCY_PAUSE)
    (asserts! (is-eq (get status distribution-data) DISTRIBUTION_PENDING) ERR_DISTRIBUTION_NOT_READY)
    (asserts! (> net-income u0) ERR_NO_INCOME_TO_DISTRIBUTE)
    
    ;; Calculate individual shares and prepare claims
    (let ((total-investors (len investors))
          (calculation-result (fold prepare-investor-claim investors 
                                   {total-distributed: u0, investor-count: u0})))
      
      ;; Update distribution status
      (map-set rental-income distribution-id 
        (merge distribution-data {status: DISTRIBUTION_ACTIVE}))
      
      ;; Create distribution summary
      (map-set distribution-summary distribution-id {
        total-distributed: (get total-distributed calculation-result),
        total-claimed: u0,
        investor-count: (get investor-count calculation-result),
        distribution-completed: false
      })
      
      (ok (get investor-count calculation-result))
    )
  )
)

(define-private (prepare-investor-claim (investor principal) (acc {total-distributed: uint, investor-count: uint}))
  (let ((distribution-id (- (var-get next-distribution-id) u1))
        (distribution-data (unwrap-panic (get-rental-income distribution-id)))
        (property-id (get property-id distribution-data))
        (net-income (get net-income distribution-data))
        (investor-share (calculate-investor-share property-id investor net-income)))
    
    (if (> investor-share u0)
      (begin
        ;; Create claim record
        (map-set distribution-claims {distribution-id: distribution-id, investor: investor} {
          amount: investor-share,
          claimed: false,
          claim-date: u0
        })
        
        ;; Add to investor distributions
        (let ((current-distributions (get-investor-distributions investor)))
          (map-set investor-distributions investor 
            (unwrap-panic (as-max-len? (append current-distributions distribution-id) u1000)))
        )
        
        {
          total-distributed: (+ (get total-distributed acc) investor-share),
          investor-count: (+ (get investor-count acc) u1)
        }
      )
      acc
    )
  )
)

(define-public (claim-rental-income (distribution-id uint))
  (let ((claim-data (unwrap! (get-distribution-claim distribution-id tx-sender) ERR_PROPERTY_NOT_FOUND))
        (distribution-data (unwrap! (get-rental-income distribution-id) ERR_PROPERTY_NOT_FOUND))
        (claim-amount (get amount claim-data)))
    
    ;; Validation checks
    (asserts! (not (var-get emergency-pause)) ERR_EMERGENCY_PAUSE)
    (asserts! (not (get claimed claim-data)) ERR_ALREADY_CLAIMED)
    (asserts! (> claim-amount u0) ERR_NO_TOKENS)
    (asserts! (is-eq (get status distribution-data) DISTRIBUTION_ACTIVE) ERR_DISTRIBUTION_NOT_READY)
    
    ;; Transfer rental income to investor
    (try! (as-contract (stx-transfer? claim-amount tx-sender tx-sender)))
    
    ;; Mark as claimed
    (map-set distribution-claims {distribution-id: distribution-id, investor: tx-sender} 
      (merge claim-data {claimed: true, claim-date: stacks-block-height}))
    
    ;; Update investor earnings
    (let ((current-earnings (default-to {total-earned: u0, total-claimed: u0, properties-count: u0, last-claim-date: u0}
                                       (get-investor-earnings tx-sender))))
      (map-set investor-earnings tx-sender {
        total-earned: (+ (get total-earned current-earnings) claim-amount),
        total-claimed: (+ (get total-claimed current-earnings) claim-amount),
        properties-count: (get properties-count current-earnings),
        last-claim-date: stacks-block-height
      })
    )
    
    ;; Update distribution summary
    (let ((summary (unwrap-panic (get-distribution-summary distribution-id))))
      (map-set distribution-summary distribution-id 
        (merge summary {total-claimed: (+ (get total-claimed summary) claim-amount)}))
    )
    
    (ok claim-amount)
  )
)

(define-public (batch-claim-rental-income (distribution-ids (list 50 uint)))
  (let ((total-claimed (fold process-batch-claim distribution-ids u0)))
    (ok total-claimed)
  )
)

(define-private (process-batch-claim (distribution-id uint) (acc uint))
  (match (claim-rental-income distribution-id)
    success (+ acc success)
    error acc
  )
)

(define-public (emergency-withdraw (distribution-id uint))
  (let ((distribution-data (unwrap! (get-rental-income distribution-id) ERR_PROPERTY_NOT_FOUND))
        (property-data (unwrap! (contract-call? PROPERTY_CONTRACT get-property (get property-id distribution-data)) ERR_PROPERTY_NOT_FOUND)))
    
    ;; Only property owner or admin can emergency withdraw
    (asserts! (or (is-eq tx-sender (get owner property-data))
                  (is-eq tx-sender (var-get contract-admin))) ERR_UNAUTHORIZED)
    
    ;; Can only withdraw from pending or active distributions
    (asserts! (or (is-eq (get status distribution-data) DISTRIBUTION_PENDING)
                  (is-eq (get status distribution-data) DISTRIBUTION_ACTIVE)) ERR_DISTRIBUTION_NOT_READY)
    
    ;; Update status to cancelled
    (map-set rental-income distribution-id 
      (merge distribution-data {status: DISTRIBUTION_CANCELLED}))
    
    (ok true)
  )
)

(define-public (finalize-distribution (distribution-id uint))
  (let ((distribution-data (unwrap! (get-rental-income distribution-id) ERR_PROPERTY_NOT_FOUND))
        (summary (unwrap! (get-distribution-summary distribution-id) ERR_PROPERTY_NOT_FOUND)))
    
    ;; Only admin can finalize
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status distribution-data) DISTRIBUTION_ACTIVE) ERR_DISTRIBUTION_NOT_READY)
    
    ;; Update status to completed
    (map-set rental-income distribution-id 
      (merge distribution-data {status: DISTRIBUTION_COMPLETED}))
    
    ;; Mark distribution as completed in summary
    (map-set distribution-summary distribution-id 
      (merge summary {distribution-completed: true}))
    
    ;; Update monthly income as distributed
    (let ((property-id (get property-id distribution-data))
          (year (/ (get income-period-start distribution-data) u52560))
          (month (mod (/ (get income-period-start distribution-data) u4380) u12))
          (monthly-data (get-monthly-income property-id year month)))
      (match monthly-data
        existing-data (map-set monthly-income {property-id: property-id, year: year, month: month}
                                             (merge existing-data {distributed: true}))
        true
      )
    )
    
    (ok true)
  )
)

;; title: rental-income-distribution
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

