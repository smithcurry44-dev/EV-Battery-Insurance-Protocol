;; title: warranty-gap-processor
;; version: 1.0.0
;; summary: Coverage for battery issues not covered by manufacturer warranty
;; description: Manages parametric insurance policies and processes claims based on battery health data

;; traits
;;

;; token definitions
;;

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u300))
(define-constant ERR_POLICY_NOT_FOUND (err u301))
(define-constant ERR_INVALID_PREMIUM (err u302))
(define-constant ERR_INSUFFICIENT_FUNDS (err u303))
(define-constant ERR_CLAIM_ALREADY_PROCESSED (err u304))
(define-constant ERR_INVALID_CLAIM (err u305))
(define-constant ERR_POLICY_EXPIRED (err u306))
(define-constant ERR_POLICY_INACTIVE (err u307))
(define-constant MIN_PREMIUM u100000) ;; 0.1 STX minimum premium
(define-constant MAX_COVERAGE u100000000000) ;; 100,000 STX max coverage
(define-constant CLAIM_THRESHOLD u8000) ;; 80% health threshold for claims
(define-constant POLICY_DURATION u52560) ;; ~1 year in blocks
(define-constant PREMIUM_ADJUSTMENT_FACTOR u100) ;; for risk-based premium adjustments

;; data vars
(define-data-var total-policies uint u0)
(define-data-var total-claims uint u0)
(define-data-var total-premiums-collected uint u0)
(define-data-var total-claims-paid uint u0)
(define-data-var processor-enabled bool true)

;; data maps
(define-map insurance-policies
  { vehicle-id: (string-ascii 50) }
  {
    policy-holder: principal,
    coverage-amount: uint,       ;; in microSTX
    annual-premium: uint,        ;; in microSTX
    policy-start: uint,          ;; block height
    policy-end: uint,            ;; block height
    is-active: bool,
    claims-count: uint,
    last-premium-payment: uint,
    risk-multiplier: uint        ;; 10000 = 1.0x risk
  }
)

(define-map claim-history
  { vehicle-id: (string-ascii 50), claim-id: uint }
  {
    claim-amount: uint,
    battery-health: uint,        ;; health score at claim time
    claim-reason: (string-ascii 100),
    claim-timestamp: uint,
    is-approved: bool,
    is-paid: bool,
    processing-notes: (string-ascii 200)
  }
)

(define-map premium-payments
  { vehicle-id: (string-ascii 50), payment-id: uint }
  {
    payment-amount: uint,
    payment-timestamp: uint,
    period-covered: uint         ;; number of blocks covered
  }
)

(define-map payout-calculations
  { vehicle-id: (string-ascii 50) }
  {
    base-payout: uint,
    health-factor: uint,         ;; multiplier based on health degradation
    usage-factor: uint,          ;; multiplier based on usage patterns
    final-payout: uint,
    last-calculated: uint
  }
)

(define-map authorized-processors
  { processor: principal }
  { is-authorized: bool }
)

;; public functions

;; Create new insurance policy
(define-public (create-policy
    (vehicle-id (string-ascii 50))
    (policy-holder principal)
    (coverage-amount uint)
    (annual-premium uint)
  )
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (is-none (map-get? insurance-policies { vehicle-id: vehicle-id })) ERR_POLICY_NOT_FOUND)
    (asserts! (and (>= annual-premium MIN_PREMIUM) (<= coverage-amount MAX_COVERAGE)) ERR_INVALID_PREMIUM)
    
    (map-set insurance-policies
      { vehicle-id: vehicle-id }
      {
        policy-holder: policy-holder,
        coverage-amount: coverage-amount,
        annual-premium: annual-premium,
        policy-start: stacks-block-height,
        policy-end: (+ stacks-block-height POLICY_DURATION),
        is-active: true,
        claims-count: u0,
        last-premium-payment: stacks-block-height,
        risk-multiplier: u10000
      }
    )
    
    (var-set total-policies (+ (var-get total-policies) u1))
    (ok true)
  )
)

;; Process insurance claim based on battery health
(define-public (process-claim
    (vehicle-id (string-ascii 50))
    (battery-health uint)
    (claim-reason (string-ascii 100))
  )
  (let (
    (policy (unwrap! (map-get? insurance-policies { vehicle-id: vehicle-id }) ERR_POLICY_NOT_FOUND))
    (claim-count (get claims-count policy))
    (new-claim-id (+ claim-count u1))
    (is-valid-claim (< battery-health CLAIM_THRESHOLD))
    (coverage-amount (get coverage-amount policy))
  )
    (asserts! (or (is-eq tx-sender CONTRACT_OWNER)
                  (is-eq tx-sender (get policy-holder policy))
                  (is-some (map-get? authorized-processors { processor: tx-sender }))) ERR_UNAUTHORIZED)
    (asserts! (get is-active policy) ERR_POLICY_INACTIVE)
    (asserts! (<= stacks-block-height (get policy-end policy)) ERR_POLICY_EXPIRED)
    (asserts! is-valid-claim ERR_INVALID_CLAIM)
    
    ;; Calculate payout amount
    (let ((payout-amount (try! (calculate-payout vehicle-id battery-health))))
      
      ;; Record claim
      (map-set claim-history
        { vehicle-id: vehicle-id, claim-id: new-claim-id }
        {
          claim-amount: payout-amount,
          battery-health: battery-health,
          claim-reason: claim-reason,
          claim-timestamp: stacks-block-height,
          is-approved: true,
          is-paid: false,
          processing-notes: "Automated parametric claim approval"
        }
      )
      
      ;; Update policy
      (map-set insurance-policies
        { vehicle-id: vehicle-id }
        (merge policy { claims-count: new-claim-id })
      )
      
      ;; Process payout (simplified - in real implementation would handle STX transfer)
      (unwrap! (execute-payout vehicle-id new-claim-id payout-amount) ERR_INVALID_CLAIM)
      
      (var-set total-claims (+ (var-get total-claims) u1))
      (var-set total-claims-paid (+ (var-get total-claims-paid) payout-amount))
      
      (ok { claim-id: new-claim-id, payout-amount: payout-amount })
    )
  )
)

;; Update policy premium based on risk assessment
(define-public (update-premium
    (vehicle-id (string-ascii 50))
    (risk-multiplier uint)
  )
  (let (
    (policy (unwrap! (map-get? insurance-policies { vehicle-id: vehicle-id }) ERR_POLICY_NOT_FOUND))
    (base-premium (get annual-premium policy))
    (new-premium (/ (* base-premium risk-multiplier) u10000))
  )
    (asserts! (or (is-eq tx-sender CONTRACT_OWNER)
                  (is-some (map-get? authorized-processors { processor: tx-sender }))) ERR_UNAUTHORIZED)
    (asserts! (get is-active policy) ERR_POLICY_INACTIVE)
    
    (map-set insurance-policies
      { vehicle-id: vehicle-id }
      (merge policy {
        annual-premium: new-premium,
        risk-multiplier: risk-multiplier
      })
    )
    
    (ok { old-premium: base-premium, new-premium: new-premium })
  )
)

;; Cancel insurance policy
(define-public (cancel-policy (vehicle-id (string-ascii 50)))
  (let (
    (policy (unwrap! (map-get? insurance-policies { vehicle-id: vehicle-id }) ERR_POLICY_NOT_FOUND))
  )
    (asserts! (or (is-eq tx-sender CONTRACT_OWNER)
                  (is-eq tx-sender (get policy-holder policy))) ERR_UNAUTHORIZED)
    
    (map-set insurance-policies
      { vehicle-id: vehicle-id }
      (merge policy { is-active: false })
    )
    
    (ok true)
  )
)

;; Process premium payment
(define-public (process-premium-payment
    (vehicle-id (string-ascii 50))
    (payment-amount uint)
  )
  (let (
    (policy (unwrap! (map-get? insurance-policies { vehicle-id: vehicle-id }) ERR_POLICY_NOT_FOUND))
    (premium-payments-count u0) ;; simplified for demo
    (new-payment-id (+ premium-payments-count u1))
  )
    (asserts! (is-eq tx-sender (get policy-holder policy)) ERR_UNAUTHORIZED)
    (asserts! (>= payment-amount (get annual-premium policy)) ERR_INSUFFICIENT_FUNDS)
    
    ;; Record payment
    (map-set premium-payments
      { vehicle-id: vehicle-id, payment-id: new-payment-id }
      {
        payment-amount: payment-amount,
        payment-timestamp: stacks-block-height,
        period-covered: POLICY_DURATION
      }
    )
    
    ;; Update policy
    (map-set insurance-policies
      { vehicle-id: vehicle-id }
      (merge policy {
        last-premium-payment: stacks-block-height,
        policy-end: (+ stacks-block-height POLICY_DURATION)
      })
    )
    
    (var-set total-premiums-collected (+ (var-get total-premiums-collected) payment-amount))
    (ok true)
  )
)

;; Authorize claim processor
(define-public (authorize-processor (processor principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (map-set authorized-processors { processor: processor } { is-authorized: true })
    (ok true)
  )
)

;; read only functions

;; Get policy information
(define-read-only (get-policy (vehicle-id (string-ascii 50)))
  (map-get? insurance-policies { vehicle-id: vehicle-id })
)

;; Get claim history
(define-read-only (get-claim (vehicle-id (string-ascii 50)) (claim-id uint))
  (map-get? claim-history { vehicle-id: vehicle-id, claim-id: claim-id })
)

;; Get premium payment history
(define-read-only (get-payment (vehicle-id (string-ascii 50)) (payment-id uint))
  (map-get? premium-payments { vehicle-id: vehicle-id, payment-id: payment-id })
)

;; Check if policy is active and valid
(define-read-only (is-policy-active (vehicle-id (string-ascii 50)))
  (match (map-get? insurance-policies { vehicle-id: vehicle-id })
    policy (ok (and (get is-active policy) (<= stacks-block-height (get policy-end policy))))
    ERR_POLICY_NOT_FOUND
  )
)

;; Calculate premium based on risk factors
(define-read-only (calculate-risk-premium (base-premium uint) (health-score uint) (usage-risk uint))
  (let (
    (health-factor (if (< health-score u9000) ;; < 90% health increases premium
                     (+ u10000 (/ (* (- u10000 health-score) u2000) u10000))
                     u10000))
    (usage-factor (+ u10000 (/ (* usage-risk u1000) u10000))) ;; usage risk adds to premium
    (total-multiplier (/ (* health-factor usage-factor) u10000))
  )
    (/ (* base-premium total-multiplier) u10000)
  )
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-policies: (var-get total-policies),
    total-claims: (var-get total-claims),
    total-premiums-collected: (var-get total-premiums-collected),
    total-claims-paid: (var-get total-claims-paid),
    loss-ratio: (if (> (var-get total-premiums-collected) u0)
                  (/ (* (var-get total-claims-paid) u10000) (var-get total-premiums-collected))
                  u0)
  }
)

;; Check if claim is eligible
(define-read-only (is-claim-eligible (vehicle-id (string-ascii 50)) (battery-health uint))
  (match (map-get? insurance-policies { vehicle-id: vehicle-id })
    policy (ok (and (get is-active policy)
                   (<= stacks-block-height (get policy-end policy))
                   (< battery-health CLAIM_THRESHOLD)))
    ERR_POLICY_NOT_FOUND
  )
)

;; private functions

;; Calculate payout amount based on battery health and policy terms
(define-private (calculate-payout (vehicle-id (string-ascii 50)) (battery-health uint))
  (let (
    (policy (unwrap! (map-get? insurance-policies { vehicle-id: vehicle-id }) ERR_POLICY_NOT_FOUND))
    (coverage-amount (get coverage-amount policy))
    (health-degradation (- u10000 battery-health)) ;; how much below 100%
    (severity-factor (if (< battery-health u6000) ;; < 60% health
                       u10000 ;; full coverage
                       (/ (* health-degradation u10000) u4000))) ;; proportional to degradation
    (base-payout (/ (* coverage-amount severity-factor) u10000))
  )
    ;; Store calculation for audit trail
    (map-set payout-calculations
      { vehicle-id: vehicle-id }
      {
        base-payout: base-payout,
        health-factor: severity-factor,
        usage-factor: u10000, ;; simplified for now
        final-payout: base-payout,
        last-calculated: stacks-block-height
      }
    )
    (ok base-payout)
  )
)

;; Execute payout (simplified implementation)
(define-private (execute-payout (vehicle-id (string-ascii 50)) (claim-id uint) (amount uint))
  (begin
    ;; Update claim as paid
    (match (map-get? claim-history { vehicle-id: vehicle-id, claim-id: claim-id })
      claim-data (map-set claim-history
                   { vehicle-id: vehicle-id, claim-id: claim-id }
                   (merge claim-data { is-paid: true }))
      false ;; claim not found
    )
    ;; In real implementation, would transfer STX to policy holder
    ;; (stx-transfer? amount tx-sender policy-holder)
    (ok true)
  )
)

;; Validate policy terms
(define-private (is-valid-policy-terms (coverage-amount uint) (premium uint))
  (and
    (>= premium MIN_PREMIUM)
    (<= coverage-amount MAX_COVERAGE)
    (> coverage-amount (* premium u10)) ;; coverage should be at least 10x premium
  )
)

