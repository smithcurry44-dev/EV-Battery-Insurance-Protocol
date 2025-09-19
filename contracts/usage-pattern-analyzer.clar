;; title: usage-pattern-analyzer
;; version: 1.0.0
;; summary: Charging habits and driving pattern impact assessment system
;; description: Analyzes EV usage patterns to calculate risk scores and provide optimization recommendations

;; traits
;;

;; token definitions
;;

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_VEHICLE_NOT_FOUND (err u201))
(define-constant ERR_INVALID_DATA (err u202))
(define-constant ERR_INSUFFICIENT_DATA (err u203))
(define-constant MAX_CHARGING_POWER u350000) ;; 350kW max charging power
(define-constant OPTIMAL_CHARGE_TEMP u2500) ;; 25C optimal charging temperature
(define-constant FAST_CHARGE_THRESHOLD u50000) ;; 50kW threshold for fast charging
(define-constant HIGH_SPEED_THRESHOLD u120) ;; 120 km/h high speed threshold
(define-constant MIN_SESSIONS_FOR_ANALYSIS u5) ;; minimum sessions for pattern analysis
(define-constant RISK_MULTIPLIER u100) ;; risk calculation multiplier

;; data vars
(define-data-var total-sessions uint u0)
(define-data-var analysis-enabled bool true)

;; data maps
(define-map charging-sessions
  { vehicle-id: (string-ascii 50), session-id: uint }
  {
    start-charge-level: uint,    ;; percentage * 100
    end-charge-level: uint,      ;; percentage * 100
    charging-power: uint,        ;; watts
    ambient-temperature: uint,   ;; celsius * 100
    session-duration: uint,      ;; minutes
    timestamp: uint,
    location-type: (string-ascii 20) ;; home, public, work, etc.
  }
)

(define-map driving-sessions
  { vehicle-id: (string-ascii 50), trip-id: uint }
  {
    distance: uint,              ;; km * 100
    duration: uint,              ;; minutes
    average-speed: uint,         ;; km/h * 100
    max-speed: uint,             ;; km/h * 100
    energy-consumed: uint,       ;; wh
    regeneration-energy: uint,   ;; wh recovered
    ambient-temperature: uint,   ;; celsius * 100
    timestamp: uint
  }
)

(define-map usage-statistics
  { vehicle-id: (string-ascii 50) }
  {
    total-charging-sessions: uint,
    total-driving-sessions: uint,
    fast-charge-ratio: uint,     ;; percentage * 100
    average-charge-depth: uint,  ;; percentage * 100
    aggressive-driving-score: uint, ;; 0-10000
    energy-efficiency: uint,     ;; wh/km * 100
    last-updated: uint
  }
)

(define-map risk-scores
  { vehicle-id: (string-ascii 50) }
  {
    overall-risk: uint,          ;; 0-10000 (0 = low risk, 10000 = high risk)
    charging-risk: uint,         ;; fast charging frequency impact
    driving-risk: uint,          ;; aggressive driving impact
    temperature-risk: uint,      ;; extreme temperature exposure
    efficiency-score: uint,      ;; energy efficiency rating
    last-calculated: uint
  }
)

(define-map optimization-tips
  { vehicle-id: (string-ascii 50) }
  {
    primary-recommendation: (string-ascii 100),
    secondary-recommendation: (string-ascii 100),
    potential-improvement: uint, ;; percentage * 100
    last-generated: uint
  }
)

(define-map authorized-analyzers
  { analyzer: principal }
  { is-authorized: bool }
)

;; public functions

;; Record a charging session
(define-public (record-charging-session
    (vehicle-id (string-ascii 50))
    (start-charge uint)
    (end-charge uint)
    (power uint)
    (temperature uint)
    (duration uint)
    (location (string-ascii 20))
  )
  (let (
    (session-count (default-to u0 (get total-charging-sessions (map-get? usage-statistics { vehicle-id: vehicle-id }))))
    (new-session-id (+ session-count u1))
  )
    (asserts! (or (is-eq tx-sender CONTRACT_OWNER)
                  (is-some (map-get? authorized-analyzers { analyzer: tx-sender }))) ERR_UNAUTHORIZED)
    (asserts! (and (<= start-charge u10000) (<= end-charge u10000)) ERR_INVALID_DATA)
    (asserts! (<= power MAX_CHARGING_POWER) ERR_INVALID_DATA)
    (asserts! (< start-charge end-charge) ERR_INVALID_DATA)
    
    ;; Record charging session
    (map-set charging-sessions
      { vehicle-id: vehicle-id, session-id: new-session-id }
      {
        start-charge-level: start-charge,
        end-charge-level: end-charge,
        charging-power: power,
        ambient-temperature: temperature,
        session-duration: duration,
        timestamp: stacks-block-height,
        location-type: location
      }
    )
    
    ;; Update statistics
    (unwrap! (update-charging-statistics vehicle-id) ERR_INVALID_DATA)
    (var-set total-sessions (+ (var-get total-sessions) u1))
    (ok true)
  )
)

;; Record a driving session
(define-public (record-driving-session
    (vehicle-id (string-ascii 50))
    (distance uint)
    (duration uint)
    (avg-speed uint)
    (max-speed uint)
    (energy-used uint)
    (regen-energy uint)
    (temperature uint)
  )
  (let (
    (trip-count (default-to u0 (get total-driving-sessions (map-get? usage-statistics { vehicle-id: vehicle-id }))))
    (new-trip-id (+ trip-count u1))
  )
    (asserts! (or (is-eq tx-sender CONTRACT_OWNER)
                  (is-some (map-get? authorized-analyzers { analyzer: tx-sender }))) ERR_UNAUTHORIZED)
    (asserts! (and (> distance u0) (> duration u0)) ERR_INVALID_DATA)
    (asserts! (<= regen-energy energy-used) ERR_INVALID_DATA)
    
    ;; Record driving session
    (map-set driving-sessions
      { vehicle-id: vehicle-id, trip-id: new-trip-id }
      {
        distance: distance,
        duration: duration,
        average-speed: avg-speed,
        max-speed: max-speed,
        energy-consumed: energy-used,
        regeneration-energy: regen-energy,
        ambient-temperature: temperature,
        timestamp: stacks-block-height
      }
    )
    
    ;; Update statistics
    (unwrap! (update-driving-statistics vehicle-id) ERR_INVALID_DATA)
    (var-set total-sessions (+ (var-get total-sessions) u1))
    (ok true)
  )
)

;; Calculate comprehensive usage risk score
(define-public (calculate-usage-risk (vehicle-id (string-ascii 50)))
  (let (
    (stats (unwrap! (map-get? usage-statistics { vehicle-id: vehicle-id }) ERR_VEHICLE_NOT_FOUND))
    (charging-session-count (get total-charging-sessions stats))
    (driving-session-count (get total-driving-sessions stats))
    (fast-charge-ratio (get fast-charge-ratio stats))
    (aggressive-score (get aggressive-driving-score stats))
    (efficiency (get energy-efficiency stats))
    
    ;; Calculate individual risk components
    (charging-risk (/ (* fast-charge-ratio RISK_MULTIPLIER) u100))
    (driving-risk (/ (* aggressive-score RISK_MULTIPLIER) u100))
    (temperature-risk (calculate-temperature-risk vehicle-id))
    (efficiency-risk (if (> efficiency u20000) ;; > 200 wh/km is inefficient
                       (- efficiency u20000)
                       u0))
    
    ;; Calculate overall risk (weighted average)
    (overall-risk (/ (+ (* charging-risk u25)
                        (* driving-risk u35)
                        (* temperature-risk u20)
                        (* efficiency-risk u20))
                     u100))
  )
    (asserts! (>= (+ charging-session-count driving-session-count) MIN_SESSIONS_FOR_ANALYSIS) ERR_INSUFFICIENT_DATA)
    
    (map-set risk-scores
      { vehicle-id: vehicle-id }
      {
        overall-risk: overall-risk,
        charging-risk: charging-risk,
        driving-risk: driving-risk,
        temperature-risk: temperature-risk,
        efficiency-score: (- u10000 efficiency-risk),
        last-calculated: stacks-block-height
      }
    )
    
    ;; Generate optimization tips based on risk analysis
    (unwrap! (generate-optimization-tips vehicle-id) ERR_INVALID_DATA)
    
    (ok {
      overall-risk: overall-risk,
      charging-risk: charging-risk,
      driving-risk: driving-risk,
      temperature-risk: temperature-risk
    })
  )
)

;; Generate optimization recommendations
(define-public (generate-optimization-tips (vehicle-id (string-ascii 50)))
  (let (
    (risk-data (unwrap! (map-get? risk-scores { vehicle-id: vehicle-id }) ERR_VEHICLE_NOT_FOUND))
    (stats (unwrap! (map-get? usage-statistics { vehicle-id: vehicle-id }) ERR_VEHICLE_NOT_FOUND))
    (charging-risk (get charging-risk risk-data))
    (driving-risk (get driving-risk risk-data))
    (temperature-risk (get temperature-risk risk-data))
    
    ;; Determine primary recommendation based on highest risk
    (primary-tip (if (>= charging-risk driving-risk)
                   (if (>= charging-risk temperature-risk)
                     "Reduce fast charging frequency, prefer AC charging when possible"
                     "Avoid charging in extreme temperatures, use preconditioning")
                   (if (>= driving-risk temperature-risk)
                     "Moderate acceleration and maintain steady speeds for efficiency"
                     "Park in shaded areas and precondition battery before trips")))
    
    ;; Secondary recommendation
    (secondary-tip (if (> (get fast-charge-ratio stats) u7000) ;; > 70% fast charging
                     "Consider installing home charger for daily charging needs"
                     "Monitor tire pressure and reduce unnecessary weight for efficiency"))
    
    ;; Potential improvement calculation
    (risk-reduction (/ (get overall-risk risk-data) u3))
    (improvement (if (< risk-reduction u3000) risk-reduction u3000)) ;; max 30% improvement
  )
    (map-set optimization-tips
      { vehicle-id: vehicle-id }
      {
        primary-recommendation: primary-tip,
        secondary-recommendation: secondary-tip,
        potential-improvement: improvement,
        last-generated: stacks-block-height
      }
    )
    (ok true)
  )
)

;; Authorize pattern analyzer
(define-public (authorize-analyzer (analyzer principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (map-set authorized-analyzers { analyzer: analyzer } { is-authorized: true })
    (ok true)
  )
)

;; read only functions

;; Get charging session data
(define-read-only (get-charging-session (vehicle-id (string-ascii 50)) (session-id uint))
  (map-get? charging-sessions { vehicle-id: vehicle-id, session-id: session-id })
)

;; Get driving session data
(define-read-only (get-driving-session (vehicle-id (string-ascii 50)) (trip-id uint))
  (map-get? driving-sessions { vehicle-id: vehicle-id, trip-id: trip-id })
)

;; Get usage statistics
(define-read-only (get-usage-statistics (vehicle-id (string-ascii 50)))
  (map-get? usage-statistics { vehicle-id: vehicle-id })
)

;; Get risk scores
(define-read-only (get-risk-scores (vehicle-id (string-ascii 50)))
  (map-get? risk-scores { vehicle-id: vehicle-id })
)

;; Get optimization recommendations
(define-read-only (get-optimization-tips (vehicle-id (string-ascii 50)))
  (map-get? optimization-tips { vehicle-id: vehicle-id })
)

;; Check if usage pattern needs attention
(define-read-only (needs-pattern-optimization (vehicle-id (string-ascii 50)))
  (match (map-get? risk-scores { vehicle-id: vehicle-id })
    risk-data (ok (> (get overall-risk risk-data) u7000)) ;; > 70% risk
    ERR_VEHICLE_NOT_FOUND
  )
)

;; Get total analysis sessions
(define-read-only (get-total-sessions)
  (var-get total-sessions)
)

;; private functions

;; Update charging statistics
(define-private (update-charging-statistics (vehicle-id (string-ascii 50)))
  (let (
    (current-stats (default-to 
      { total-charging-sessions: u0, total-driving-sessions: u0, 
        fast-charge-ratio: u0, average-charge-depth: u0, 
        aggressive-driving-score: u0, energy-efficiency: u0, 
        last-updated: stacks-block-height } 
      (map-get? usage-statistics { vehicle-id: vehicle-id })))
    (new-session-count (+ (get total-charging-sessions current-stats) u1))
    ;; Calculate fast charge ratio (simplified)
    (fast-ratio (calculate-fast-charge-ratio vehicle-id new-session-count))
  )
    (map-set usage-statistics
      { vehicle-id: vehicle-id }
      (merge current-stats {
        total-charging-sessions: new-session-count,
        fast-charge-ratio: fast-ratio,
        last-updated: stacks-block-height
      })
    )
    (ok true)
  )
)

;; Update driving statistics
(define-private (update-driving-statistics (vehicle-id (string-ascii 50)))
  (let (
    (current-stats (default-to 
      { total-charging-sessions: u0, total-driving-sessions: u0, 
        fast-charge-ratio: u0, average-charge-depth: u0, 
        aggressive-driving-score: u0, energy-efficiency: u0, 
        last-updated: stacks-block-height } 
      (map-get? usage-statistics { vehicle-id: vehicle-id })))
    (new-trip-count (+ (get total-driving-sessions current-stats) u1))
    ;; Calculate aggressive driving score (simplified)
    (aggressive-score (calculate-aggressive-score vehicle-id new-trip-count))
  )
    (map-set usage-statistics
      { vehicle-id: vehicle-id }
      (merge current-stats {
        total-driving-sessions: new-trip-count,
        aggressive-driving-score: aggressive-score,
        last-updated: stacks-block-height
      })
    )
    (ok true)
  )
)

;; Calculate fast charging ratio
(define-private (calculate-fast-charge-ratio (vehicle-id (string-ascii 50)) (session-count uint))
  ;; Simplified calculation - in real implementation would analyze actual session data
  (if (> session-count u5)
    u5000 ;; assume 50% fast charging for demo
    u0)
)

;; Calculate aggressive driving score
(define-private (calculate-aggressive-score (vehicle-id (string-ascii 50)) (total-trips uint))
  ;; Simplified calculation - in real implementation would analyze speed patterns
  (if (> total-trips u3)
    u3000 ;; assume moderate aggressive score for demo
    u0)
)

;; Calculate temperature-related risk
(define-private (calculate-temperature-risk (vehicle-id (string-ascii 50)))
  ;; Simplified calculation - would analyze temperature exposure patterns
  u2000 ;; assume moderate temperature risk for demo
)

