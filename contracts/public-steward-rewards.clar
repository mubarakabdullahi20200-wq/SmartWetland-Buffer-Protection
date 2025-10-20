;; public-steward-rewards
;; Tokenize volunteer monitoring and invasive species removal activities

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_ACTIVITY_NOT_FOUND (err u101))
(define-constant ERR_INVALID_REWARD_AMOUNT (err u102))
(define-constant ERR_STEWARD_NOT_FOUND (err u103))
(define-constant ERR_INSUFFICIENT_TOKEN_BALANCE (err u104))
(define-constant MONITORING_REWARD u50) ;; 50 tokens for monitoring activity
(define-constant REMOVAL_REWARD u100) ;; 100 tokens for invasive species removal
(define-constant MAINTENANCE_REWARD u75) ;; 75 tokens for maintenance
(define-constant EDUCATION_REWARD u25) ;; 25 tokens for education activities
(define-constant MAX_DAILY_REWARDS u500) ;; Max 500 tokens per steward per day

;; Token definition
(define-fungible-token steward-tokens)

;; Data structures
(define-map steward-activities
  { activity-id: uint }
  {
    steward: principal,
    wetland-id: uint,
    activity-type: (string-ascii 32),
    description: (string-ascii 256),
    hours-contributed: uint,
    location-coordinates: (string-ascii 64),
    timestamp: uint,
    verified: bool,
    reward-amount: uint,
    verification-method: (string-ascii 32)
  }
)

(define-map steward-profiles
  { steward: principal }
  {
    name: (string-ascii 64),
    total-activities: uint,
    total-hours: uint,
    total-tokens-earned: uint,
    total-tokens-spent: uint,
    reputation-score: uint,
    registration-date: uint,
    active-status: bool,
    specializations: (list 5 (string-ascii 32))
  }
)

(define-map daily-activity-limits
  { steward: principal, date: uint }
  {
    activities-count: uint,
    tokens-earned-today: uint,
    last-activity-time: uint
  }
)

(define-map token-redemption-options
  { option-id: uint }
  {
    name: (string-ascii 64),
    description: (string-ascii 128),
    token-cost: uint,
    available: bool,
    category: (string-ascii 32)
  }
)

;; Data variables
(define-data-var next-activity-id uint u1)
(define-data-var next-option-id uint u1)
(define-data-var total-stewards uint u0)
(define-data-var total-activities uint u0)
(define-data-var contract-paused bool false)
(define-data-var token-mint-enabled bool true)

;; Private functions
(define-private (get-reward-amount (activity-type (string-ascii 32)) (hours uint))
  (let
    (
      (base-reward (if (is-eq activity-type "monitoring")
                    MONITORING_REWARD
                    (if (is-eq activity-type "invasive-removal")
                      REMOVAL_REWARD
                      (if (is-eq activity-type "maintenance")
                        MAINTENANCE_REWARD
                        (if (is-eq activity-type "education")
                          EDUCATION_REWARD
                          u10 ;; default reward
                        )
                      )
                    )
                  ))
    )
    (if (<= (* base-reward hours) u200) 
      (* base-reward hours)
      u200) ;; Cap at 200 tokens per activity
  )
)

(define-private (can-earn-more-today (steward principal))
  (let
    (
      (today (/ (unwrap! (get-stacks-block-info? time u0) false) u86400))
      (daily-limit (default-to 
        { activities-count: u0, tokens-earned-today: u0, last-activity-time: u0 }
        (map-get? daily-activity-limits { steward: steward, date: today })
      ))
    )
    (< (get tokens-earned-today daily-limit) MAX_DAILY_REWARDS)
  )
)

(define-private (update-daily-limits (steward principal) (tokens uint))
  (let
    (
      (today (/ (unwrap! (get-stacks-block-info? time u0) false) u86400))
      (current-limits (default-to 
        { activities-count: u0, tokens-earned-today: u0, last-activity-time: u0 }
        (map-get? daily-activity-limits { steward: steward, date: today })
      ))
      (current-time (unwrap! (get-stacks-block-info? time u0) false))
    )
    (map-set daily-activity-limits
      { steward: steward, date: today }
      {
        activities-count: (+ (get activities-count current-limits) u1),
        tokens-earned-today: (+ (get tokens-earned-today current-limits) tokens),
        last-activity-time: current-time
      }
    )
    true
  )
)

;; Public functions
(define-public (register-steward (name (string-ascii 64)) (specializations (list 5 (string-ascii 32))))
  (let
    (
      (current-time (unwrap! (get-stacks-block-info? time u0) (err u999)))
    )
    (asserts! (not (var-get contract-paused)) (err u200))
    (asserts! (is-none (map-get? steward-profiles { steward: tx-sender })) (err u300))
    
    (map-set steward-profiles
      { steward: tx-sender }
      {
        name: name,
        total-activities: u0,
        total-hours: u0,
        total-tokens-earned: u0,
        total-tokens-spent: u0,
        reputation-score: u100, ;; Starting reputation
        registration-date: current-time,
        active-status: true,
        specializations: specializations
      }
    )
    
    (var-set total-stewards (+ (var-get total-stewards) u1))
    (ok true)
  )
)

(define-public (log-steward-activity
  (wetland-id uint)
  (activity-type (string-ascii 32))
  (description (string-ascii 256))
  (hours-contributed uint)
  (location-coordinates (string-ascii 64))
)
  (let
    (
      (activity-id (var-get next-activity-id))
      (reward-amount (get-reward-amount activity-type hours-contributed))
      (current-time (unwrap! (get-stacks-block-info? time u0) (err u999)))
      (steward-profile (unwrap! (map-get? steward-profiles { steward: tx-sender }) ERR_STEWARD_NOT_FOUND))
    )
    (asserts! (not (var-get contract-paused)) (err u200))
    (asserts! (can-earn-more-today tx-sender) ERR_INVALID_REWARD_AMOUNT)
    (asserts! (> hours-contributed u0) (err u400))
    (asserts! (<= hours-contributed u12) (err u401)) ;; Max 12 hours per activity
    
    (map-set steward-activities
      { activity-id: activity-id }
      {
        steward: tx-sender,
        wetland-id: wetland-id,
        activity-type: activity-type,
        description: description,
        hours-contributed: hours-contributed,
        location-coordinates: location-coordinates,
        timestamp: current-time,
        verified: false,
        reward-amount: reward-amount,
        verification-method: "self-reported"
      }
    )
    
    ;; Update steward profile
    (map-set steward-profiles
      { steward: tx-sender }
      (merge steward-profile {
        total-activities: (+ (get total-activities steward-profile) u1),
        total-hours: (+ (get total-hours steward-profile) hours-contributed)
      })
    )
    
    (update-daily-limits tx-sender reward-amount)
    (var-set next-activity-id (+ activity-id u1))
    (var-set total-activities (+ (var-get total-activities) u1))
    (ok activity-id)
  )
)

(define-public (verify-activity (activity-id uint))
  (let
    (
      (activity (unwrap! (map-get? steward-activities { activity-id: activity-id }) ERR_ACTIVITY_NOT_FOUND))
      (steward (get steward activity))
      (reward-amount (get reward-amount activity))
      (steward-profile (unwrap! (map-get? steward-profiles { steward: steward }) ERR_STEWARD_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (not (var-get contract-paused)) (err u200))
    (asserts! (not (get verified activity)) (err u500))
    
    ;; Mark activity as verified
    (map-set steward-activities
      { activity-id: activity-id }
      (merge activity { verified: true, verification-method: "admin-verified" })
    )
    
    ;; Mint tokens if enabled
    (if (var-get token-mint-enabled)
      (begin
        (try! (ft-mint? steward-tokens reward-amount steward))
        (map-set steward-profiles
          { steward: steward }
          (merge steward-profile {
            total-tokens-earned: (+ (get total-tokens-earned steward-profile) reward-amount),
            reputation-score: (if (<= (+ (get reputation-score steward-profile) u5) u1000)
                             (+ (get reputation-score steward-profile) u5)
                             u1000)
          })
        )
      )
      true
    )
    (ok true)
  )
)

(define-public (redeem-tokens (option-id uint) (quantity uint))
  (let
    (
      (option (unwrap! (map-get? token-redemption-options { option-id: option-id }) (err u600)))
      (total-cost (* (get token-cost option) quantity))
      (steward-profile (unwrap! (map-get? steward-profiles { steward: tx-sender }) ERR_STEWARD_NOT_FOUND))
    )
    (asserts! (not (var-get contract-paused)) (err u200))
    (asserts! (get available option) (err u601))
    (asserts! (>= (ft-get-balance steward-tokens tx-sender) total-cost) ERR_INSUFFICIENT_TOKEN_BALANCE)
    
    (try! (ft-burn? steward-tokens total-cost tx-sender))
    
    (map-set steward-profiles
      { steward: tx-sender }
      (merge steward-profile {
        total-tokens-spent: (+ (get total-tokens-spent steward-profile) total-cost)
      })
    )
    (ok total-cost)
  )
)

(define-public (add-redemption-option
  (name (string-ascii 64))
  (description (string-ascii 128))
  (token-cost uint)
  (category (string-ascii 32))
)
  (let
    (
      (option-id (var-get next-option-id))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> token-cost u0) ERR_INVALID_REWARD_AMOUNT)
    
    (map-set token-redemption-options
      { option-id: option-id }
      {
        name: name,
        description: description,
        token-cost: token-cost,
        available: true,
        category: category
      }
    )
    
    (var-set next-option-id (+ option-id u1))
    (ok option-id)
  )
)

;; Read-only functions
(define-read-only (get-steward-profile (steward principal))
  (map-get? steward-profiles { steward: steward })
)

(define-read-only (get-activity (activity-id uint))
  (map-get? steward-activities { activity-id: activity-id })
)

(define-read-only (get-token-balance (steward principal))
  (ft-get-balance steward-tokens steward)
)

(define-read-only (get-total-supply)
  (ft-get-supply steward-tokens)
)

(define-read-only (get-redemption-option (option-id uint))
  (map-get? token-redemption-options { option-id: option-id })
)

(define-read-only (get-daily-earnings (steward principal))
  (let
    (
      (today (/ (default-to u0 (get-stacks-block-info? time u0)) u86400))
    )
    (map-get? daily-activity-limits { steward: steward, date: today })
  )
)

;; Admin functions
(define-public (toggle-token-minting)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set token-mint-enabled (not (var-get token-mint-enabled)))
    (ok (var-get token-mint-enabled))
  )
)

(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set contract-paused true)
    (ok true)
  )
)
