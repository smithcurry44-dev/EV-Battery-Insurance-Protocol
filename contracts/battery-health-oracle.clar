;; title: battery-health-oracle
;; version: 1.0.0
;; summary: Real-time battery capacity and degradation rate monitoring system
;; description: Oracle contract for collecting, validating, and managing EV battery telemetry data

;; traits
;;

;; token definitions
;;

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_VEHICLE_NOT_FOUND (err u101))
(define-constant ERR_INVALID_DATA (err u102))
(define-constant ERR_VEHICLE_ALREADY_EXISTS (err u103))
(define-constant ERR_INSUFFICIENT_CYCLES (err u104))
(define-constant MIN_CAPACITY u1000) ;; minimum battery capacity in Wh
(define-constant MAX_CAPACITY u200000) ;; maximum battery capacity in Wh
(define-constant DEGRADATION_THRESHOLD u80) ;; 80% health threshold
(define-constant MIN_CYCLES_FOR_ANALYSIS u10) ;; minimum cycles for degradation analysis

;; data vars
(define-data-var total-vehicles uint u0)
(define-data-var oracle-enabled bool true)
(define-data-var data-update-fee uint u1000) ;; fee in microSTX

;; data maps
(define-map vehicle-registry
  { vehicle-id: (string-ascii 50) }
  {
    owner: principal,
    initial-capacity: uint,
    current-capacity: uint,
    total-cycles: uint,
    registration-time: uint,
    last-update: uint,
    is-active: bool
  }
)

(define-map battery-history
  { vehicle-id: (string-ascii 50), cycle-number: uint }
  {
    capacity: uint,
    temperature: uint, ;; in Celsius * 100
    voltage: uint,     ;; in mV
    timestamp: uint,
    charge-level: uint ;; percentage * 100
  }
)

(define-map health-scores
  { vehicle-id: (string-ascii 50) }
  {
    current-score: uint, ;; percentage * 100
    degradation-rate: uint, ;; capacity loss per cycle * 10000
    projected-lifespan: uint, ;; estimated cycles remaining
    last-calculated: uint
  }
)

(define-map authorized-updaters
  { updater: principal }
  { is-authorized: bool }
)

;; public functions

;; Register a new vehicle for battery monitoring
(define-public (register-vehicle (vehicle-id (string-ascii 50)) (initial-capacity uint) (owner principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (is-none (map-get? vehicle-registry { vehicle-id: vehicle-id })) ERR_VEHICLE_ALREADY_EXISTS)
    (asserts! (and (>= initial-capacity MIN_CAPACITY) (<= initial-capacity MAX_CAPACITY)) ERR_INVALID_DATA)
    (map-set vehicle-registry
      { vehicle-id: vehicle-id }
      {
        owner: owner,
        initial-capacity: initial-capacity,
        current-capacity: initial-capacity,
        total-cycles: u0,
        registration-time: stacks-block-height,
        last-update: stacks-block-height,
        is-active: true
      }
    )
    (map-set health-scores
      { vehicle-id: vehicle-id }
      {
        current-score: u10000, ;; 100%
        degradation-rate: u0,
        projected-lifespan: u2000, ;; estimated 2000 cycles
        last-calculated: stacks-block-height
      }
    )
    (var-set total-vehicles (+ (var-get total-vehicles) u1))
    (ok true)
  )
)

;; Update battery telemetry data
(define-public (update-battery-data 
    (vehicle-id (string-ascii 50))
    (current-capacity uint)
    (temperature uint)
    (voltage uint)
    (charge-level uint)
  )
  (let (
    (vehicle-data (unwrap! (map-get? vehicle-registry { vehicle-id: vehicle-id }) ERR_VEHICLE_NOT_FOUND))
    (current-cycles (get total-cycles vehicle-data))
    (new-cycle-number (+ current-cycles u1))
  )
    (asserts! (or (is-eq tx-sender CONTRACT_OWNER) 
                  (is-eq tx-sender (get owner vehicle-data))
                  (is-some (map-get? authorized-updaters { updater: tx-sender }))) ERR_UNAUTHORIZED)
    (asserts! (get is-active vehicle-data) ERR_INVALID_DATA)
    (asserts! (and (>= current-capacity u0) (<= current-capacity MAX_CAPACITY)) ERR_INVALID_DATA)
    (asserts! (<= temperature u8000) ERR_INVALID_DATA) ;; max 80C
    (asserts! (<= charge-level u10000) ERR_INVALID_DATA) ;; max 100%
    
    ;; Update vehicle registry
    (map-set vehicle-registry
      { vehicle-id: vehicle-id }
      (merge vehicle-data {
        current-capacity: current-capacity,
        total-cycles: new-cycle-number,
        last-update: stacks-block-height
      })
    )
    
    ;; Store battery history
    (map-set battery-history
      { vehicle-id: vehicle-id, cycle-number: new-cycle-number }
      {
        capacity: current-capacity,
        temperature: temperature,
        voltage: voltage,
        timestamp: stacks-block-height,
        charge-level: charge-level
      }
    )
    
    ;; Calculate and update health scores
    (try! (calculate-health-score vehicle-id))
    (ok true)
  )
)

;; Calculate battery health score and degradation rate
(define-public (calculate-health-score (vehicle-id (string-ascii 50)))
  (let (
    (vehicle-data (unwrap! (map-get? vehicle-registry { vehicle-id: vehicle-id }) ERR_VEHICLE_NOT_FOUND))
    (initial-capacity (get initial-capacity vehicle-data))
    (current-capacity (get current-capacity vehicle-data))
    (total-cycles (get total-cycles vehicle-data))
    (health-percentage (if (> initial-capacity u0)
                        (/ (* current-capacity u10000) initial-capacity)
                        u10000))
    (degradation-rate (if (> total-cycles u0)
                       (/ (* (- initial-capacity current-capacity) u10000) 
                          (* initial-capacity total-cycles))
                       u0))
    (projected-lifespan (if (> degradation-rate u0)
                         (/ (* (- health-percentage u8000) total-cycles) ;; until 80% health
                            (- u10000 health-percentage))
                         u2000)) ;; default 2000 cycles
  )
    (asserts! (>= total-cycles MIN_CYCLES_FOR_ANALYSIS) ERR_INSUFFICIENT_CYCLES)
    
    (map-set health-scores
      { vehicle-id: vehicle-id }
      {
        current-score: health-percentage,
        degradation-rate: degradation-rate,
        projected-lifespan: projected-lifespan,
        last-calculated: stacks-block-height
      }
    )
    (ok { 
      health-score: health-percentage,
      degradation-rate: degradation-rate,
      projected-lifespan: projected-lifespan 
    })
  )
)

;; Authorize data updater
(define-public (authorize-updater (updater principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (map-set authorized-updaters { updater: updater } { is-authorized: true })
    (ok true)
  )
)

;; Deactivate vehicle monitoring
(define-public (deactivate-vehicle (vehicle-id (string-ascii 50)))
  (let (
    (vehicle-data (unwrap! (map-get? vehicle-registry { vehicle-id: vehicle-id }) ERR_VEHICLE_NOT_FOUND))
  )
    (asserts! (or (is-eq tx-sender CONTRACT_OWNER)
                  (is-eq tx-sender (get owner vehicle-data))) ERR_UNAUTHORIZED)
    (map-set vehicle-registry
      { vehicle-id: vehicle-id }
      (merge vehicle-data { is-active: false })
    )
    (ok true)
  )
)

;; read only functions

;; Get vehicle information
(define-read-only (get-vehicle-info (vehicle-id (string-ascii 50)))
  (map-get? vehicle-registry { vehicle-id: vehicle-id })
)

;; Get current health score
(define-read-only (get-health-score (vehicle-id (string-ascii 50)))
  (map-get? health-scores { vehicle-id: vehicle-id })
)

;; Get battery history for specific cycle
(define-read-only (get-battery-history (vehicle-id (string-ascii 50)) (cycle-number uint))
  (map-get? battery-history { vehicle-id: vehicle-id, cycle-number: cycle-number })
)

;; Calculate degradation rate
(define-read-only (get-degradation-rate (vehicle-id (string-ascii 50)))
  (match (map-get? health-scores { vehicle-id: vehicle-id })
    health-data (ok (get degradation-rate health-data))
    ERR_VEHICLE_NOT_FOUND
  )
)

;; Check if vehicle needs attention (health below threshold)
(define-read-only (needs-attention (vehicle-id (string-ascii 50)))
  (match (map-get? health-scores { vehicle-id: vehicle-id })
    health-data (ok (< (get current-score health-data) (* DEGRADATION_THRESHOLD u100)))
    ERR_VEHICLE_NOT_FOUND
  )
)

;; Get total registered vehicles
(define-read-only (get-total-vehicles)
  (var-get total-vehicles)
)

;; Check if oracle is enabled
(define-read-only (is-oracle-enabled)
  (var-get oracle-enabled)
)

;; private functions

;; Validate battery data ranges
(define-private (is-valid-battery-data (capacity uint) (temperature uint) (voltage uint) (charge-level uint))
  (and
    (<= capacity MAX_CAPACITY)
    (<= temperature u8000)    ;; max 80C
    (>= voltage u2500)       ;; min 2.5V per cell
    (<= voltage u4200)       ;; max 4.2V per cell
    (<= charge-level u10000) ;; max 100%
  )
)

