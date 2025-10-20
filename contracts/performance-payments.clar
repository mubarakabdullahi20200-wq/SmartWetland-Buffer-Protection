;; performance-payments
;; Pay operators based on verified treatment and retention performance

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_PAYMENT_NOT_FOUND (err u101))
(define-constant ERR_INSUFFICIENT_FUNDS (err u102))
(define-constant ERR_PAYMENT_ALREADY_PROCESSED (err u103))
(define-constant ERR_INVALID_PERFORMANCE (err u104))
(define-constant ERR_WETLAND_NOT_FOUND (err u105))
(define-constant BASE_PAYMENT_RATE u1000000) ;; 1 STX base rate
(define-constant MAX_PERFORMANCE_BONUS u500000) ;; 0.5 STX max bonus
(define-constant MIN_PERFORMANCE_THRESHOLD u60) ;; 60% minimum performance
(define-constant EXCELLENT_PERFORMANCE_THRESHOLD u90) ;; 90% for max bonus

;; Data structures
(define-map payment-records
  { payment-id: uint }
  {
    wetland-id: uint,
    operator: principal,
    period-start: uint,
    period-end: uint,
    nitrogen-performance: uint,
    phosphorus-performance: uint,
    retention-performance: uint,
    base-payment: uint,
    performance-bonus: uint,
    total-payment: uint,
    payment-status: (string-ascii 20),
    verification-source: (string-ascii 32),
    processed-at: uint
  }
)

(define-map operator-balances
  { operator: principal }
  {
    total-earned: uint,
    total-withdrawn: uint,
    pending-payments: uint,
    performance-rating: uint,
    last-payment-date: uint
  }
)

(define-map contract-funds
  { fund-type: (string-ascii 20) }
  {
    balance: uint,
    reserved: uint,
    last-deposit: uint
  }
)

;; Data variables
(define-data-var next-payment-id uint u1)
(define-data-var total-payments-made uint u0)
(define-data-var contract-paused bool false)
(define-data-var payment-pool-balance uint u0)

;; Private functions
(define-private (calculate-performance-bonus (nitrogen uint) (phosphorus uint) (retention uint))
  (let
    (
      (avg-performance (/ (+ nitrogen phosphorus retention) u3))
      (bonus-multiplier (if (>= avg-performance EXCELLENT_PERFORMANCE_THRESHOLD)
                        u100
                        (if (>= avg-performance u80)
                          u75
                          (if (>= avg-performance u70)
                            u50
                            (if (>= avg-performance MIN_PERFORMANCE_THRESHOLD)
                              u25
                              u0
                            )
                          )
                        )
                      ))
    )
    (/ (* MAX_PERFORMANCE_BONUS bonus-multiplier) u100)
  )
)

(define-private (meets-payment-criteria (nitrogen uint) (phosphorus uint) (retention uint))
  (and 
    (>= nitrogen MIN_PERFORMANCE_THRESHOLD)
    (>= phosphorus MIN_PERFORMANCE_THRESHOLD)
    (>= retention MIN_PERFORMANCE_THRESHOLD)
  )
)

(define-private (update-operator-balance (operator principal) (payment-amount uint))
  (let
    (
      (current-balance (default-to 
        { total-earned: u0, total-withdrawn: u0, pending-payments: u0, performance-rating: u0, last-payment-date: u0 }
        (map-get? operator-balances { operator: operator })
      ))
      (current-time (unwrap! (get-stacks-block-info? time u0) false))
    )
    (map-set operator-balances
      { operator: operator }
      {
        total-earned: (+ (get total-earned current-balance) payment-amount),
        total-withdrawn: (get total-withdrawn current-balance),
        pending-payments: (+ (get pending-payments current-balance) payment-amount),
        performance-rating: (get performance-rating current-balance),
        last-payment-date: current-time
      }
    )
    true
  )
)

;; Public functions
(define-public (deposit-funds)
  (let
    (
      (deposit-amount (stx-get-balance tx-sender))
    )
    (asserts! (> deposit-amount u0) ERR_INSUFFICIENT_FUNDS)
    (try! (stx-transfer? deposit-amount tx-sender (as-contract tx-sender)))
    
    (var-set payment-pool-balance (+ (var-get payment-pool-balance) deposit-amount))
    (ok deposit-amount)
  )
)

(define-public (process-performance-payment
  (wetland-id uint)
  (operator principal)
  (period-start uint)
  (period-end uint)
  (nitrogen-performance uint)
  (phosphorus-performance uint)
  (retention-performance uint)
  (verification-source (string-ascii 32))
)
  (let
    (
      (payment-id (var-get next-payment-id))
      (performance-bonus (calculate-performance-bonus nitrogen-performance phosphorus-performance retention-performance))
      (total-payment (+ BASE_PAYMENT_RATE performance-bonus))
      (current-time (unwrap! (get-stacks-block-info? time u0) (err u999)))
    )
    (asserts! (not (var-get contract-paused)) (err u200))
    (asserts! (meets-payment-criteria nitrogen-performance phosphorus-performance retention-performance) ERR_INVALID_PERFORMANCE)
    (asserts! (>= (var-get payment-pool-balance) total-payment) ERR_INSUFFICIENT_FUNDS)
    (asserts! (<= nitrogen-performance u100) ERR_INVALID_PERFORMANCE)
    (asserts! (<= phosphorus-performance u100) ERR_INVALID_PERFORMANCE)
    (asserts! (<= retention-performance u100) ERR_INVALID_PERFORMANCE)
    
    (map-set payment-records
      { payment-id: payment-id }
      {
        wetland-id: wetland-id,
        operator: operator,
        period-start: period-start,
        period-end: period-end,
        nitrogen-performance: nitrogen-performance,
        phosphorus-performance: phosphorus-performance,
        retention-performance: retention-performance,
        base-payment: BASE_PAYMENT_RATE,
        performance-bonus: performance-bonus,
        total-payment: total-payment,
        payment-status: "pending",
        verification-source: verification-source,
        processed-at: current-time
      }
    )
    
    (update-operator-balance operator total-payment)
    (var-set payment-pool-balance (- (var-get payment-pool-balance) total-payment))
    (var-set next-payment-id (+ payment-id u1))
    (var-set total-payments-made (+ (var-get total-payments-made) u1))
    (ok payment-id)
  )
)

(define-public (withdraw-payment (amount uint))
  (let
    (
      (operator-balance (unwrap! (map-get? operator-balances { operator: tx-sender }) (err u300)))
      (pending-amount (get pending-payments operator-balance))
    )
    (asserts! (not (var-get contract-paused)) (err u200))
    (asserts! (<= amount pending-amount) ERR_INSUFFICIENT_FUNDS)
    
    (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
    
    (map-set operator-balances
      { operator: tx-sender }
      {
        total-earned: (get total-earned operator-balance),
        total-withdrawn: (+ (get total-withdrawn operator-balance) amount),
        pending-payments: (- pending-amount amount),
        performance-rating: (get performance-rating operator-balance),
        last-payment-date: (get last-payment-date operator-balance)
      }
    )
    (ok amount)
  )
)

(define-public (update-payment-status (payment-id uint) (status (string-ascii 20)))
  (let
    (
      (payment (unwrap! (map-get? payment-records { payment-id: payment-id }) ERR_PAYMENT_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (not (var-get contract-paused)) (err u200))
    
    (map-set payment-records
      { payment-id: payment-id }
      (merge payment { payment-status: status })
    )
    (ok true)
  )
)

(define-public (emergency-withdrawal (recipient principal) (amount uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (<= amount (stx-get-balance (as-contract tx-sender))) ERR_INSUFFICIENT_FUNDS)
    
    (try! (as-contract (stx-transfer? amount tx-sender recipient)))
    (ok amount)
  )
)

;; Read-only functions
(define-read-only (get-payment-record (payment-id uint))
  (map-get? payment-records { payment-id: payment-id })
)

(define-read-only (get-operator-balance (operator principal))
  (map-get? operator-balances { operator: operator })
)

(define-read-only (get-payment-pool-balance)
  (var-get payment-pool-balance)
)

(define-read-only (get-total-payments-made)
  (var-get total-payments-made)
)

(define-read-only (calculate-payment-estimate (nitrogen uint) (phosphorus uint) (retention uint))
  (let
    (
      (bonus (calculate-performance-bonus nitrogen phosphorus retention))
    )
    (+ BASE_PAYMENT_RATE bonus)
  )
)

(define-read-only (get-contract-balance)
  (stx-get-balance (as-contract tx-sender))
)

;; Admin functions
(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set contract-paused true)
    (ok true)
  )
)

(define-public (unpause-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set contract-paused false)
    (ok true)
  )
)
