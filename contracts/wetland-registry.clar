;; wetland-registry
;; Central registry for wetland cells, vegetation zones, and hydraulic residence time tracking

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_WETLAND_EXISTS (err u101))
(define-constant ERR_WETLAND_NOT_FOUND (err u102))
(define-constant ERR_INVALID_COORDINATES (err u103))
(define-constant ERR_INVALID_RESIDENCE_TIME (err u104))
(define-constant ERR_INVALID_AREA (err u105))
(define-constant ERR_INVALID_DEPTH (err u106))
(define-constant MAX_RESIDENCE_TIME u168) ;; 7 days in hours
(define-constant MIN_RESIDENCE_TIME u12) ;; 12 hours minimum
(define-constant MAX_AREA u100000) ;; 100,000 square meters
(define-constant MIN_AREA u100) ;; 100 square meters minimum
(define-constant MAX_DEPTH u300) ;; 3 meters in centimeters
(define-constant MIN_DEPTH u30) ;; 30 cm minimum

;; Data structures
(define-map wetland-cells
  { wetland-id: uint }
  {
    owner: principal,
    name: (string-ascii 64),
    latitude: int,
    longitude: int,
    area-sqm: uint,
    design-depth-cm: uint,
    hydraulic-residence-time-hours: uint,
    vegetation-zones: (list 10 (string-ascii 32)),
    construction-date: uint,
    certification-status: (string-ascii 20),
    active: bool,
    created-at: uint,
    updated-at: uint
  }
)

(define-map vegetation-zones
  { zone-id: uint }
  {
    wetland-id: uint,
    zone-type: (string-ascii 32),
    plant-species: (list 20 (string-ascii 32)),
    coverage-percentage: uint,
    establishment-date: uint,
    health-status: (string-ascii 20),
    maintenance-schedule: uint,
    last-inspection: uint
  }
)

(define-map performance-targets
  { wetland-id: uint }
  {
    nitrogen-removal-percent: uint,
    phosphorus-removal-percent: uint,
    peak-flow-reduction-percent: uint,
    volume-retention-percent: uint,
    tss-removal-percent: uint,
    target-set-date: uint,
    compliance-deadline: uint
  }
)

;; Data variables
(define-data-var next-wetland-id uint u1)
(define-data-var next-zone-id uint u1)
(define-data-var total-wetlands uint u0)
(define-data-var contract-paused bool false)

;; Private functions
(define-private (is-valid-coordinates (lat int) (lon int))
  (and
    (>= lat -90000000) ;; -90 degrees * 1e6
    (<= lat 90000000)  ;; 90 degrees * 1e6
    (>= lon -180000000) ;; -180 degrees * 1e6
    (<= lon 180000000)  ;; 180 degrees * 1e6
  )
)

(define-private (is-valid-area (area uint))
  (and (>= area MIN_AREA) (<= area MAX_AREA))
)

(define-private (is-valid-depth (depth uint))
  (and (>= depth MIN_DEPTH) (<= depth MAX_DEPTH))
)

(define-private (is-valid-residence-time (time uint))
  (and (>= time MIN_RESIDENCE_TIME) (<= time MAX_RESIDENCE_TIME))
)

(define-private (is-authorized (caller principal))
  (or (is-eq caller CONTRACT_OWNER) (is-eq caller tx-sender))
)

;; Public functions
(define-public (register-wetland
  (name (string-ascii 64))
  (latitude int)
  (longitude int)
  (area-sqm uint)
  (design-depth-cm uint)
  (hydraulic-residence-time-hours uint)
  (vegetation-zone-list (list 10 (string-ascii 32)))
)
  (let
    (
      (wetland-id (var-get next-wetland-id))
      (current-time (unwrap! (get-stacks-block-info? time u0) (err u999)))
    )
    (asserts! (not (var-get contract-paused)) (err u200))
    (asserts! (is-none (map-get? wetland-cells { wetland-id: wetland-id })) ERR_WETLAND_EXISTS)
    (asserts! (is-valid-coordinates latitude longitude) ERR_INVALID_COORDINATES)
    (asserts! (is-valid-area area-sqm) ERR_INVALID_AREA)
    (asserts! (is-valid-depth design-depth-cm) ERR_INVALID_DEPTH)
    (asserts! (is-valid-residence-time hydraulic-residence-time-hours) ERR_INVALID_RESIDENCE_TIME)
    
    (map-set wetland-cells
      { wetland-id: wetland-id }
      {
        owner: tx-sender,
        name: name,
        latitude: latitude,
        longitude: longitude,
        area-sqm: area-sqm,
        design-depth-cm: design-depth-cm,
        hydraulic-residence-time-hours: hydraulic-residence-time-hours,
        vegetation-zones: vegetation-zone-list,
        construction-date: current-time,
        certification-status: "pending",
        active: true,
        created-at: current-time,
        updated-at: current-time
      }
    )
    
    (var-set next-wetland-id (+ wetland-id u1))
    (var-set total-wetlands (+ (var-get total-wetlands) u1))
    (ok wetland-id)
  )
)

(define-public (update-certification-status
  (wetland-id uint)
  (status (string-ascii 20))
)
  (let
    (
      (wetland (unwrap! (map-get? wetland-cells { wetland-id: wetland-id }) ERR_WETLAND_NOT_FOUND))
      (current-time (unwrap! (get-stacks-block-info? time u0) (err u999)))
    )
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    (asserts! (not (var-get contract-paused)) (err u200))
    
    (map-set wetland-cells
      { wetland-id: wetland-id }
      (merge wetland { certification-status: status, updated-at: current-time })
    )
    (ok true)
  )
)

(define-public (set-performance-targets
  (wetland-id uint)
  (nitrogen-removal uint)
  (phosphorus-removal uint)
  (peak-flow-reduction uint)
  (volume-retention uint)
  (tss-removal uint)
  (compliance-deadline uint)
)
  (let
    (
      (wetland (unwrap! (map-get? wetland-cells { wetland-id: wetland-id }) ERR_WETLAND_NOT_FOUND))
      (current-time (unwrap! (get-stacks-block-info? time u0) (err u999)))
    )
    (asserts! (is-eq (get owner wetland) tx-sender) ERR_UNAUTHORIZED)
    (asserts! (not (var-get contract-paused)) (err u200))
    (asserts! (<= nitrogen-removal u100) (err u300))
    (asserts! (<= phosphorus-removal u100) (err u301))
    (asserts! (<= peak-flow-reduction u100) (err u302))
    (asserts! (<= volume-retention u100) (err u303))
    (asserts! (<= tss-removal u100) (err u304))
    
    (map-set performance-targets
      { wetland-id: wetland-id }
      {
        nitrogen-removal-percent: nitrogen-removal,
        phosphorus-removal-percent: phosphorus-removal,
        peak-flow-reduction-percent: peak-flow-reduction,
        volume-retention-percent: volume-retention,
        tss-removal-percent: tss-removal,
        target-set-date: current-time,
        compliance-deadline: compliance-deadline
      }
    )
    (ok true)
  )
)

(define-public (register-vegetation-zone
  (wetland-id uint)
  (zone-type (string-ascii 32))
  (plant-species (list 20 (string-ascii 32)))
  (coverage-percentage uint)
)
  (let
    (
      (zone-id (var-get next-zone-id))
      (wetland (unwrap! (map-get? wetland-cells { wetland-id: wetland-id }) ERR_WETLAND_NOT_FOUND))
      (current-time (unwrap! (get-stacks-block-info? time u0) (err u999)))
    )
    (asserts! (is-eq (get owner wetland) tx-sender) ERR_UNAUTHORIZED)
    (asserts! (not (var-get contract-paused)) (err u200))
    (asserts! (<= coverage-percentage u100) (err u400))
    
    (map-set vegetation-zones
      { zone-id: zone-id }
      {
        wetland-id: wetland-id,
        zone-type: zone-type,
        plant-species: plant-species,
        coverage-percentage: coverage-percentage,
        establishment-date: current-time,
        health-status: "establishing",
        maintenance-schedule: u30, ;; 30 days
        last-inspection: current-time
      }
    )
    
    (var-set next-zone-id (+ zone-id u1))
    (ok zone-id)
  )
)

(define-public (deactivate-wetland (wetland-id uint))
  (let
    (
      (wetland (unwrap! (map-get? wetland-cells { wetland-id: wetland-id }) ERR_WETLAND_NOT_FOUND))
      (current-time (unwrap! (get-stacks-block-info? time u0) (err u999)))
    )
    (asserts! (is-eq (get owner wetland) tx-sender) ERR_UNAUTHORIZED)
    (asserts! (not (var-get contract-paused)) (err u200))
    
    (map-set wetland-cells
      { wetland-id: wetland-id }
      (merge wetland { active: false, updated-at: current-time })
    )
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-wetland-info (wetland-id uint))
  (map-get? wetland-cells { wetland-id: wetland-id })
)

(define-read-only (get-vegetation-zone (zone-id uint))
  (map-get? vegetation-zones { zone-id: zone-id })
)

(define-read-only (get-performance-targets (wetland-id uint))
  (map-get? performance-targets { wetland-id: wetland-id })
)

(define-read-only (get-total-wetlands)
  (var-get total-wetlands)
)

(define-read-only (get-next-wetland-id)
  (var-get next-wetland-id)
)

(define-read-only (is-wetland-active (wetland-id uint))
  (match (map-get? wetland-cells { wetland-id: wetland-id })
    wetland (get active wetland)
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

(define-public (unpause-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set contract-paused false)
    (ok true)
  )
)
