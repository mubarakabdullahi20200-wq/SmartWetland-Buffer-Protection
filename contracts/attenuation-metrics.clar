;; attenuation-metrics
;; Quantifies peak shaving and volume retention for storms

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_STORM_NOT_FOUND (err u101))
(define-constant ERR_INVALID_FLOW_RATE (err u102))
(define-constant ERR_INVALID_VOLUME (err u103))
(define-constant ERR_STORM_ALREADY_EXISTS (err u104))
(define-constant MAX_FLOW_RATE u100000) ;; 100,000 L/s max
(define-constant MAX_VOLUME u10000000) ;; 10M liters max
(define-constant MIN_STORM_DURATION u300) ;; 5 minutes minimum
(define-constant MAX_STORM_DURATION u86400) ;; 24 hours maximum

;; Data structures
(define-map storm-events
  { storm-id: uint }
  {
    wetland-id: uint,
    start-time: uint,
    end-time: uint,
    duration-seconds: uint,
    peak-inflow-rate: uint,
    peak-outflow-rate: uint,
    total-inflow-volume: uint,
    total-outflow-volume: uint,
    peak-reduction-percent: uint,
    volume-retained-percent: uint,
    storm-intensity: (string-ascii 20),
    recorded-by: principal,
    verified: bool
  }
)

(define-map retention-performance
  { wetland-id: uint, month: uint, year: uint }
  {
    storms-processed: uint,
    avg-peak-reduction: uint,
    avg-volume-retention: uint,
    total-volume-retained: uint,
    performance-rating: (string-ascii 20),
    compliance-met: bool
  }
)

(define-map flow-measurements
  { measurement-id: uint }
  {
    wetland-id: uint,
    storm-id: uint,
    timestamp: uint,
    inflow-rate: uint,
    outflow-rate: uint,
    water-level: uint,
    measurement-type: (string-ascii 32)
  }
)

;; Data variables
(define-data-var next-storm-id uint u1)
(define-data-var next-measurement-id uint u1)
(define-data-var total-storms uint u0)
(define-data-var contract-paused bool false)

;; Private functions
(define-private (calculate-peak-reduction (peak-inflow uint) (peak-outflow uint))
  (if (> peak-inflow u0)
    (/ (* (- peak-inflow peak-outflow) u100) peak-inflow)
    u0
  )
)

(define-private (calculate-volume-retention (inflow-vol uint) (outflow-vol uint))
  (if (> inflow-vol u0)
    (/ (* (- inflow-vol outflow-vol) u100) inflow-vol)
    u0
  )
)

(define-private (classify-storm-intensity (peak-flow uint))
  (if (<= peak-flow u1000)
    "light"
    (if (<= peak-flow u5000)
      "moderate"
      (if (<= peak-flow u20000)
        "heavy"
        "extreme"
      )
    )
  )
)

;; Public functions
(define-public (record-storm-event
  (wetland-id uint)
  (start-time uint)
  (end-time uint)
  (peak-inflow-rate uint)
  (peak-outflow-rate uint)
  (total-inflow-volume uint)
  (total-outflow-volume uint)
)
  (let
    (
      (storm-id (var-get next-storm-id))
      (duration (- end-time start-time))
      (peak-reduction (calculate-peak-reduction peak-inflow-rate peak-outflow-rate))
      (volume-retention (calculate-volume-retention total-inflow-volume total-outflow-volume))
      (intensity (classify-storm-intensity peak-inflow-rate))
    )
    (asserts! (not (var-get contract-paused)) (err u200))
    (asserts! (> end-time start-time) (err u300))
    (asserts! (>= duration MIN_STORM_DURATION) (err u301))
    (asserts! (<= duration MAX_STORM_DURATION) (err u302))
    (asserts! (<= peak-inflow-rate MAX_FLOW_RATE) ERR_INVALID_FLOW_RATE)
    (asserts! (<= peak-outflow-rate MAX_FLOW_RATE) ERR_INVALID_FLOW_RATE)
    (asserts! (<= total-inflow-volume MAX_VOLUME) ERR_INVALID_VOLUME)
    (asserts! (<= total-outflow-volume MAX_VOLUME) ERR_INVALID_VOLUME)
    
    (map-set storm-events
      { storm-id: storm-id }
      {
        wetland-id: wetland-id,
        start-time: start-time,
        end-time: end-time,
        duration-seconds: duration,
        peak-inflow-rate: peak-inflow-rate,
        peak-outflow-rate: peak-outflow-rate,
        total-inflow-volume: total-inflow-volume,
        total-outflow-volume: total-outflow-volume,
        peak-reduction-percent: peak-reduction,
        volume-retained-percent: volume-retention,
        storm-intensity: intensity,
        recorded-by: tx-sender,
        verified: false
      }
    )
    
    (var-set next-storm-id (+ storm-id u1))
    (var-set total-storms (+ (var-get total-storms) u1))
    (ok storm-id)
  )
)

(define-public (record-flow-measurement
  (wetland-id uint)
  (storm-id uint)
  (inflow-rate uint)
  (outflow-rate uint)
  (water-level uint)
  (measurement-type (string-ascii 32))
)
  (let
    (
      (measurement-id (var-get next-measurement-id))
      (current-time (unwrap! (get-stacks-block-info? time u0) (err u999)))
    )
    (asserts! (not (var-get contract-paused)) (err u200))
    (asserts! (<= inflow-rate MAX_FLOW_RATE) ERR_INVALID_FLOW_RATE)
    (asserts! (<= outflow-rate MAX_FLOW_RATE) ERR_INVALID_FLOW_RATE)
    
    (map-set flow-measurements
      { measurement-id: measurement-id }
      {
        wetland-id: wetland-id,
        storm-id: storm-id,
        timestamp: current-time,
        inflow-rate: inflow-rate,
        outflow-rate: outflow-rate,
        water-level: water-level,
        measurement-type: measurement-type
      }
    )
    
    (var-set next-measurement-id (+ measurement-id u1))
    (ok measurement-id)
  )
)

(define-public (verify-storm-event (storm-id uint))
  (let
    (
      (storm (unwrap! (map-get? storm-events { storm-id: storm-id }) ERR_STORM_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (not (var-get contract-paused)) (err u200))
    
    (map-set storm-events
      { storm-id: storm-id }
      (merge storm { verified: true })
    )
    (ok true)
  )
)

(define-public (update-monthly-performance
  (wetland-id uint)
  (month uint)
  (year uint)
  (storms-count uint)
  (avg-peak-reduction uint)
  (avg-volume-retention uint)
  (total-retained uint)
)
  (begin
    (asserts! (not (var-get contract-paused)) (err u200))
    (asserts! (and (>= month u1) (<= month u12)) (err u400))
    (asserts! (>= year u2020) (err u401))
    (asserts! (<= avg-peak-reduction u100) (err u402))
    (asserts! (<= avg-volume-retention u100) (err u403))
    
    (let
      (
        (performance-rating (if (and (>= avg-peak-reduction u70) (>= avg-volume-retention u60))
                             "excellent"
                             (if (and (>= avg-peak-reduction u50) (>= avg-volume-retention u40))
                               "good"
                               "needs-improvement"
                             )
                           ))
        (compliance (and (>= avg-peak-reduction u60) (>= avg-volume-retention u50)))
      )
      
      (map-set retention-performance
        { wetland-id: wetland-id, month: month, year: year }
        {
          storms-processed: storms-count,
          avg-peak-reduction: avg-peak-reduction,
          avg-volume-retention: avg-volume-retention,
          total-volume-retained: total-retained,
          performance-rating: performance-rating,
          compliance-met: compliance
        }
      )
      (ok true)
    )
  )
)

;; Read-only functions
(define-read-only (get-storm-event (storm-id uint))
  (map-get? storm-events { storm-id: storm-id })
)

(define-read-only (get-flow-measurement (measurement-id uint))
  (map-get? flow-measurements { measurement-id: measurement-id })
)

(define-read-only (get-monthly-performance (wetland-id uint) (month uint) (year uint))
  (map-get? retention-performance { wetland-id: wetland-id, month: month, year: year })
)

(define-read-only (get-total-storms)
  (var-get total-storms)
)

(define-read-only (is-storm-verified (storm-id uint))
  (match (map-get? storm-events { storm-id: storm-id })
    storm (get verified storm)
    false
  )
)

;; Admin functions
(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set contract-paused true)
    (ok true)
  )
)
