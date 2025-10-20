;; nutrient-oracle
;; Water quality sensor integration and lab result verification for N/P removal rates

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_SENSOR_NOT_FOUND (err u101))
(define-constant ERR_INVALID_READING (err u102))
(define-constant ERR_LAB_RESULT_NOT_FOUND (err u103))
(define-constant ERR_EXPIRED_READING (err u104))
(define-constant ERR_SENSOR_INACTIVE (err u105))
(define-constant ERR_INVALID_CONCENTRATION (err u106))
(define-constant ERR_VERIFICATION_FAILED (err u107))
(define-constant MAX_NITROGEN_PPM u1000000) ;; 1000 ppm max
(define-constant MAX_PHOSPHORUS_PPM u100000) ;; 100 ppm max
(define-constant MAX_TSS_PPM u5000000) ;; 5000 ppm max
(define-constant READING_VALIDITY_PERIOD u86400) ;; 24 hours in seconds
(define-constant MIN_READINGS_FOR_AVERAGE u3)
(define-constant LAB_VERIFICATION_WINDOW u259200) ;; 72 hours

;; Data structures
(define-map water-quality-sensors
  { sensor-id: uint }
  {
    wetland-id: uint,
    sensor-type: (string-ascii 32),
    location: (string-ascii 64),
    calibration-date: uint,
    active: bool,
    owner: principal,
    installation-date: uint,
    maintenance-schedule: uint,
    accuracy-rating: uint
  }
)

(define-map sensor-readings
  { reading-id: uint }
  {
    sensor-id: uint,
    wetland-id: uint,
    timestamp: uint,
    nitrogen-ppm: uint,
    phosphorus-ppm: uint,
    total-suspended-solids-ppm: uint,
    ph-level: uint,
    temperature-celsius: uint,
    dissolved-oxygen-ppm: uint,
    flow-rate-lps: uint,
    verified: bool,
    verification-method: (string-ascii 32)
  }
)

(define-map lab-results
  { lab-result-id: uint }
  {
    wetland-id: uint,
    sample-date: uint,
    analysis-date: uint,
    lab-name: (string-ascii 64),
    certification-id: (string-ascii 32),
    nitrogen-inlet-ppm: uint,
    nitrogen-outlet-ppm: uint,
    phosphorus-inlet-ppm: uint,
    phosphorus-outlet-ppm: uint,
    tss-inlet-ppm: uint,
    tss-outlet-ppm: uint,
    removal-efficiency-verified: bool,
    analyst-signature: (string-ascii 128)
  }
)

(define-map removal-efficiency
  { wetland-id: uint, period: uint }
  {
    nitrogen-removal-percent: uint,
    phosphorus-removal-percent: uint,
    tss-removal-percent: uint,
    sample-count: uint,
    period-start: uint,
    period-end: uint,
    verification-status: (string-ascii 20),
    compliance-met: bool
  }
)

;; Data variables
(define-data-var next-sensor-id uint u1)
(define-data-var next-reading-id uint u1)
(define-data-var next-lab-result-id uint u1)
(define-data-var total-sensors uint u0)
(define-data-var contract-paused bool false)

;; Private functions
(define-private (is-valid-concentration (concentration uint) (max-value uint))
  (and (> concentration u0) (<= concentration max-value))
)

(define-private (is-reading-valid (timestamp uint))
  (let ((current-time (unwrap! (get-stacks-block-info? time u0) false)))
    (<= (- current-time timestamp) READING_VALIDITY_PERIOD)
  )
)

(define-private (calculate-removal-efficiency (inlet uint) (outlet uint))
  (if (> inlet u0)
    (/ (* (- inlet outlet) u100) inlet)
    u0
  )
)

(define-private (is-sensor-active (sensor-id uint))
  (match (map-get? water-quality-sensors { sensor-id: sensor-id })
    sensor (get active sensor)
    false
  )
)

(define-private (verify-lab-credentials (lab-name (string-ascii 64)) (cert-id (string-ascii 32)))
  ;; Simple verification - in production would check against certified lab registry
  (and (> (len lab-name) u0) (> (len cert-id) u0))
)

;; Public functions
(define-public (register-sensor
  (wetland-id uint)
  (sensor-type (string-ascii 32))
  (location (string-ascii 64))
  (accuracy-rating uint)
)
  (let
    (
      (sensor-id (var-get next-sensor-id))
      (current-time (unwrap! (get-stacks-block-info? time u0) (err u999)))
    )
    (asserts! (not (var-get contract-paused)) (err u200))
    (asserts! (<= accuracy-rating u100) (err u201))
    (asserts! (> (len sensor-type) u0) (err u202))
    
    (map-set water-quality-sensors
      { sensor-id: sensor-id }
      {
        wetland-id: wetland-id,
        sensor-type: sensor-type,
        location: location,
        calibration-date: current-time,
        active: true,
        owner: tx-sender,
        installation-date: current-time,
        maintenance-schedule: u30, ;; 30 days
        accuracy-rating: accuracy-rating
      }
    )
    
    (var-set next-sensor-id (+ sensor-id u1))
    (var-set total-sensors (+ (var-get total-sensors) u1))
    (ok sensor-id)
  )
)

(define-public (submit-sensor-reading
  (sensor-id uint)
  (nitrogen-ppm uint)
  (phosphorus-ppm uint)
  (tss-ppm uint)
  (ph-level uint)
  (temperature-celsius uint)
  (dissolved-oxygen-ppm uint)
  (flow-rate-lps uint)
)
  (let
    (
      (reading-id (var-get next-reading-id))
      (sensor (unwrap! (map-get? water-quality-sensors { sensor-id: sensor-id }) ERR_SENSOR_NOT_FOUND))
      (current-time (unwrap! (get-stacks-block-info? time u0) (err u999)))
    )
    (asserts! (not (var-get contract-paused)) (err u200))
    (asserts! (is-sensor-active sensor-id) ERR_SENSOR_INACTIVE)
    (asserts! (is-eq (get owner sensor) tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-valid-concentration nitrogen-ppm MAX_NITROGEN_PPM) ERR_INVALID_CONCENTRATION)
    (asserts! (is-valid-concentration phosphorus-ppm MAX_PHOSPHORUS_PPM) ERR_INVALID_CONCENTRATION)
    (asserts! (is-valid-concentration tss-ppm MAX_TSS_PPM) ERR_INVALID_CONCENTRATION)
    (asserts! (and (>= ph-level u0) (<= ph-level u1400)) (err u300)) ;; pH 0-14
    (asserts! (<= temperature-celsius u5000) (err u301)) ;; 50C max
    
    (map-set sensor-readings
      { reading-id: reading-id }
      {
        sensor-id: sensor-id,
        wetland-id: (get wetland-id sensor),
        timestamp: current-time,
        nitrogen-ppm: nitrogen-ppm,
        phosphorus-ppm: phosphorus-ppm,
        total-suspended-solids-ppm: tss-ppm,
        ph-level: ph-level,
        temperature-celsius: temperature-celsius,
        dissolved-oxygen-ppm: dissolved-oxygen-ppm,
        flow-rate-lps: flow-rate-lps,
        verified: false,
        verification-method: "sensor"
      }
    )
    
    (var-set next-reading-id (+ reading-id u1))
    (ok reading-id)
  )
)

(define-public (submit-lab-result
  (wetland-id uint)
  (sample-date uint)
  (lab-name (string-ascii 64))
  (certification-id (string-ascii 32))
  (nitrogen-inlet-ppm uint)
  (nitrogen-outlet-ppm uint)
  (phosphorus-inlet-ppm uint)
  (phosphorus-outlet-ppm uint)
  (tss-inlet-ppm uint)
  (tss-outlet-ppm uint)
  (analyst-signature (string-ascii 128))
)
  (let
    (
      (lab-result-id (var-get next-lab-result-id))
      (current-time (unwrap! (get-stacks-block-info? time u0) (err u999)))
      (nitrogen-efficiency (calculate-removal-efficiency nitrogen-inlet-ppm nitrogen-outlet-ppm))
      (phosphorus-efficiency (calculate-removal-efficiency phosphorus-inlet-ppm phosphorus-outlet-ppm))
      (tss-efficiency (calculate-removal-efficiency tss-inlet-ppm tss-outlet-ppm))
    )
    (asserts! (not (var-get contract-paused)) (err u200))
    (asserts! (verify-lab-credentials lab-name certification-id) (err u400))
    (asserts! (>= nitrogen-inlet-ppm nitrogen-outlet-ppm) ERR_INVALID_READING)
    (asserts! (>= phosphorus-inlet-ppm phosphorus-outlet-ppm) ERR_INVALID_READING)
    (asserts! (>= tss-inlet-ppm tss-outlet-ppm) ERR_INVALID_READING)
    (asserts! (<= (- current-time sample-date) LAB_VERIFICATION_WINDOW) ERR_EXPIRED_READING)
    
    (map-set lab-results
      { lab-result-id: lab-result-id }
      {
        wetland-id: wetland-id,
        sample-date: sample-date,
        analysis-date: current-time,
        lab-name: lab-name,
        certification-id: certification-id,
        nitrogen-inlet-ppm: nitrogen-inlet-ppm,
        nitrogen-outlet-ppm: nitrogen-outlet-ppm,
        phosphorus-inlet-ppm: phosphorus-inlet-ppm,
        phosphorus-outlet-ppm: phosphorus-outlet-ppm,
        tss-inlet-ppm: tss-inlet-ppm,
        tss-outlet-ppm: tss-outlet-ppm,
        removal-efficiency-verified: true,
        analyst-signature: analyst-signature
      }
    )
    
    ;; Update removal efficiency for the period
    (map-set removal-efficiency
      { wetland-id: wetland-id, period: (/ sample-date u86400) } ;; Daily period
      {
        nitrogen-removal-percent: nitrogen-efficiency,
        phosphorus-removal-percent: phosphorus-efficiency,
        tss-removal-percent: tss-efficiency,
        sample-count: u1,
        period-start: sample-date,
        period-end: current-time,
        verification-status: "lab-verified",
        compliance-met: (and (>= nitrogen-efficiency u80) (>= phosphorus-efficiency u70))
      }
    )
    
    (var-set next-lab-result-id (+ lab-result-id u1))
    (ok lab-result-id)
  )
)

(define-public (verify-sensor-reading (reading-id uint) (lab-result-id uint))
  (let
    (
      (reading (unwrap! (map-get? sensor-readings { reading-id: reading-id }) ERR_INVALID_READING))
      (lab-result (unwrap! (map-get? lab-results { lab-result-id: lab-result-id }) ERR_LAB_RESULT_NOT_FOUND))
    )
    (asserts! (not (var-get contract-paused)) (err u200))
    (asserts! (is-eq (get wetland-id reading) (get wetland-id lab-result)) ERR_VERIFICATION_FAILED)
    (asserts! (is-reading-valid (get timestamp reading)) ERR_EXPIRED_READING)
    
    ;; Simple verification - check if readings are within 20% of lab results
    (let
      (
        (nitrogen-diff (if (> (get nitrogen-outlet-ppm lab-result) u0)
                        (let ((diff (if (> (get nitrogen-ppm reading) (get nitrogen-outlet-ppm lab-result))
                                       (- (get nitrogen-ppm reading) (get nitrogen-outlet-ppm lab-result))
                                       (- (get nitrogen-outlet-ppm lab-result) (get nitrogen-ppm reading)))))
                          (/ (* diff u100) (get nitrogen-outlet-ppm lab-result)))
                        u0))
      )
      (asserts! (<= nitrogen-diff u20) ERR_VERIFICATION_FAILED) ;; Within 20%
      
      (map-set sensor-readings
        { reading-id: reading-id }
        (merge reading { verified: true, verification-method: "lab-verified" })
      )
      (ok true)
    )
  )
)

(define-public (calibrate-sensor (sensor-id uint))
  (let
    (
      (sensor (unwrap! (map-get? water-quality-sensors { sensor-id: sensor-id }) ERR_SENSOR_NOT_FOUND))
      (current-time (unwrap! (get-stacks-block-info? time u0) (err u999)))
    )
    (asserts! (is-eq (get owner sensor) tx-sender) ERR_UNAUTHORIZED)
    (asserts! (not (var-get contract-paused)) (err u200))
    
    (map-set water-quality-sensors
      { sensor-id: sensor-id }
      (merge sensor { calibration-date: current-time })
    )
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-sensor-info (sensor-id uint))
  (map-get? water-quality-sensors { sensor-id: sensor-id })
)

(define-read-only (get-sensor-reading (reading-id uint))
  (map-get? sensor-readings { reading-id: reading-id })
)

(define-read-only (get-lab-result (lab-result-id uint))
  (map-get? lab-results { lab-result-id: lab-result-id })
)

(define-read-only (get-removal-efficiency (wetland-id uint) (period uint))
  (map-get? removal-efficiency { wetland-id: wetland-id, period: period })
)

(define-read-only (get-total-sensors)
  (var-get total-sensors)
)

(define-read-only (is-reading-verified (reading-id uint))
  (match (map-get? sensor-readings { reading-id: reading-id })
    reading (get verified reading)
    false
  )
)

(define-read-only (get-wetland-compliance-status (wetland-id uint) (period uint))
  (match (map-get? removal-efficiency { wetland-id: wetland-id, period: period })
    efficiency (get compliance-met efficiency)
    false
  )
)

;; Admin functions
(define-public (deactivate-sensor (sensor-id uint))
  (let
    (
      (sensor (unwrap! (map-get? water-quality-sensors { sensor-id: sensor-id }) ERR_SENSOR_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (not (var-get contract-paused)) (err u200))
    
    (map-set water-quality-sensors
      { sensor-id: sensor-id }
      (merge sensor { active: false })
    )
    (ok true)
  )
)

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
