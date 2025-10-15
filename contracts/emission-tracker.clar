;; Emissio Emission Tracker Contract
;; Tracks, validates, and manages corporate emission data submissions

;; Error codes
(define-constant err-not-authorized (err u100))
(define-constant err-emission-not-found (err u101))
(define-constant err-invalid-scope (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-already-verified (err u104))
(define-constant err-corporation-not-found (err u105))
(define-constant err-invalid-period (err u106))
(define-constant err-duplicate-submission (err u107))
(define-constant err-verification-expired (err u108))
(define-constant err-invalid-source (err u109))

;; Constants
(define-constant contract-owner tx-sender)
(define-constant verification-period u2160) ;; ~15 days in blocks

;; Emission scopes
(define-constant scope-1-direct u1)
(define-constant scope-2-indirect-energy u2)
(define-constant scope-3-other-indirect u3)

;; Verification levels
(define-constant verification-unverified u0)
(define-constant verification-pending u1)
(define-constant verification-verified u2)
(define-constant verification-rejected u3)

;; Reporting periods
(define-constant period-monthly u1)
(define-constant period-quarterly u2)
(define-constant period-annual u3)

;; Emission sources
(define-constant source-fuel-combustion u1)
(define-constant source-electricity u2)
(define-constant source-process-emissions u3)
(define-constant source-transport u4)
(define-constant source-supply-chain u5)
(define-constant source-waste u6)

;; Data variables
(define-data-var next-emission-id uint u1)
(define-data-var total-emissions-recorded uint u0)
(define-data-var total-verified-emissions uint u0)
(define-data-var contract-paused bool false)

;; Data maps
(define-map emission-records
  { emission-id: uint }
  {
    corporation-id: uint,
    scope: uint,
    source: uint,
    amount: uint, ;; in metric tons CO2 equivalent
    reporting-period: uint,
    period-start: uint,
    period-end: uint,
    submitted-at: uint,
    submitted-by: principal,
    verification-level: uint,
    verified-at: (optional uint),
    verified-by: (optional principal),
    methodology: (string-ascii 200),
    notes: (string-ascii 500)
  }
)

(define-map corporation-emissions
  { corporation-id: uint, year: uint, scope: uint }
  {
    total-emissions: uint,
    verified-emissions: uint,
    submission-count: uint,
    last-updated: uint
  }
)

(define-map authorized-verifiers
  { verifier: principal }
  {
    authorized: bool,
    specialization: uint, ;; scope specialization
    verifications-completed: uint,
    authorization-date: uint
  }
)

(define-map emission-methodologies
  { methodology-id: uint }
  {
    name: (string-ascii 100),
    description: (string-ascii 300),
    applicable-scopes: (list 3 uint),
    accuracy-level: uint, ;; 1-5 scale
    approved: bool
  }
)

(define-map period-submissions
  { corporation-id: uint, year: uint, period: uint }
  {
    submitted: bool,
    submission-count: uint,
    total-scope-1: uint,
    total-scope-2: uint,
    total-scope-3: uint,
    verification-status: uint
  }
)

(define-map verification-queue
  { queue-id: uint }
  {
    emission-id: uint,
    priority: uint, ;; 1-5 scale
    assigned-verifier: (optional principal),
    deadline: uint,
    created-at: uint
  }
)

(define-map audit-trail
  { trail-id: uint }
  {
    emission-id: uint,
    action: (string-ascii 50),
    actor: principal,
    timestamp: uint,
    old-value: (optional uint),
    new-value: (optional uint),
    reason: (string-ascii 500)
  }
)

;; Private functions
(define-private (is-valid-scope (scope uint))
  (or
    (is-eq scope scope-1-direct)
    (or
      (is-eq scope scope-2-indirect-energy)
      (is-eq scope scope-3-other-indirect)
    )
  )
)

(define-private (is-valid-source (source uint))
  (or
    (is-eq source source-fuel-combustion)
    (or
      (is-eq source source-electricity)
      (or
        (is-eq source source-process-emissions)
        (or
          (is-eq source source-transport)
          (or
            (is-eq source source-supply-chain)
            (is-eq source source-waste)
          )
        )
      )
    )
  )
)

(define-private (is-valid-period (period uint))
  (or
    (is-eq period period-monthly)
    (or
      (is-eq period period-quarterly)
      (is-eq period period-annual)
    )
  )
)

(define-private (is-authorized-verifier (verifier principal))
  (default-to false
    (get authorized
      (map-get? authorized-verifiers { verifier: verifier })
    )
  )
)

(define-private (calculate-year-from-timestamp (timestamp uint))
  ;; Simplified year calculation - in production, this would be more sophisticated
  (+ u2024 (/ (- timestamp u1000000) u52596)) ;; Approximate blocks per year
)

(define-private (update-corporation-totals (corporation-id uint) (year uint) (scope uint) (amount uint) (verified bool))
  (let (
    (current-totals (default-to
      { total-emissions: u0, verified-emissions: u0, submission-count: u0, last-updated: u0 }
      (map-get? corporation-emissions { corporation-id: corporation-id, year: year, scope: scope })
    ))
  )
    (map-set corporation-emissions
      { corporation-id: corporation-id, year: year, scope: scope }
      {
        total-emissions: (+ (get total-emissions current-totals) amount),
        verified-emissions: (+ (get verified-emissions current-totals) (if verified amount u0)),
        submission-count: (+ (get submission-count current-totals) u1),
        last-updated: stacks-block-height
      }
    )
  )
)

(define-private (create-audit-entry (emission-id uint) (action (string-ascii 50)) (old-val (optional uint)) (new-val (optional uint)) (reason (string-ascii 500)))
  (let ((trail-id (+ (var-get next-emission-id) u10000)))
    (map-set audit-trail
      { trail-id: trail-id }
      {
        emission-id: emission-id,
        action: action,
        actor: tx-sender,
        timestamp: stacks-block-height,
        old-value: old-val,
        new-value: new-val,
        reason: reason
      }
    )
  )
)

;; Public functions

;; Administrative functions
(define-public (authorize-verifier (verifier principal) (specialization uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (asserts! (not (var-get contract-paused)) err-not-authorized)
    (asserts! (is-valid-scope specialization) err-invalid-scope)
    
    (map-set authorized-verifiers
      { verifier: verifier }
      {
        authorized: true,
        specialization: specialization,
        verifications-completed: u0,
        authorization-date: stacks-block-height
      }
    )
    (ok true)
  )
)

(define-public (deauthorize-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (let ((verifier-info (map-get? authorized-verifiers { verifier: verifier })))
      (match verifier-info
        info (map-set authorized-verifiers
               { verifier: verifier }
               (merge info { authorized: false })
             )
        false
      )
    )
    (ok true)
  )
)

;; Emission data submission
(define-public (submit-emission-data
  (corporation-id uint)
  (scope uint)
  (source uint)
  (amount uint)
  (reporting-period uint)
  (period-start uint)
  (period-end uint)
  (methodology (string-ascii 200))
  (notes (string-ascii 500))
)
  (let (
    (emission-id (var-get next-emission-id))
    (year (calculate-year-from-timestamp period-end))
  )
    (asserts! (not (var-get contract-paused)) err-not-authorized)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (is-valid-scope scope) err-invalid-scope)
    (asserts! (is-valid-source source) err-invalid-source)
    (asserts! (is-valid-period reporting-period) err-invalid-period)
    (asserts! (> period-end period-start) err-invalid-period)
    
    ;; Create emission record
    (map-set emission-records
      { emission-id: emission-id }
      {
        corporation-id: corporation-id,
        scope: scope,
        source: source,
        amount: amount,
        reporting-period: reporting-period,
        period-start: period-start,
        period-end: period-end,
        submitted-at: stacks-block-height,
        submitted-by: tx-sender,
        verification-level: verification-unverified,
        verified-at: none,
        verified-by: none,
        methodology: methodology,
        notes: notes
      }
    )
    
    ;; Update totals
    (update-corporation-totals corporation-id year scope amount false)
    
    ;; Update counters
    (var-set next-emission-id (+ emission-id u1))
    (var-set total-emissions-recorded (+ (var-get total-emissions-recorded) u1))
    
    ;; Create audit entry
    (create-audit-entry emission-id "SUBMITTED" none (some amount) "Initial emission data submission")
    
    (ok emission-id)
  )
)

;; Verification functions
(define-public (verify-emission-data (emission-id uint) (approved bool) (notes (string-ascii 500)))
  (let (
    (emission (unwrap! (map-get? emission-records { emission-id: emission-id }) err-emission-not-found))
    (corporation-id (get corporation-id emission))
    (scope (get scope emission))
    (amount (get amount emission))
    (year (calculate-year-from-timestamp (get period-end emission)))
  )
    (asserts! (is-authorized-verifier tx-sender) err-not-authorized)
    (asserts! (not (var-get contract-paused)) err-not-authorized)
    (asserts! (is-eq (get verification-level emission) verification-unverified) err-already-verified)
    
    ;; Update emission record
    (map-set emission-records
      { emission-id: emission-id }
      (merge emission {
        verification-level: (if approved verification-verified verification-rejected),
        verified-at: (some stacks-block-height),
        verified-by: (some tx-sender),
        notes: notes
      })
    )
    
    ;; Update verifier stats
    (let ((verifier-info (unwrap-panic (map-get? authorized-verifiers { verifier: tx-sender }))))
      (map-set authorized-verifiers
        { verifier: tx-sender }
        (merge verifier-info { verifications-completed: (+ (get verifications-completed verifier-info) u1) })
      )
    )
    
    ;; Update totals if verified
    (if approved
      (begin
        (update-corporation-totals corporation-id year scope u0 true) ;; Add to verified total
        (var-set total-verified-emissions (+ (var-get total-verified-emissions) u1))
      )
      true
    )
    
    ;; Create audit entry
    (create-audit-entry emission-id "VERIFIED" 
      (some (get verification-level emission))
      (some (if approved verification-verified verification-rejected))
      notes
    )
    
    (ok approved)
  )
)

(define-public (update-emission-record 
  (emission-id uint)
  (amount uint)
  (methodology (string-ascii 200))
  (notes (string-ascii 500))
)
  (let (
    (emission (unwrap! (map-get? emission-records { emission-id: emission-id }) err-emission-not-found))
    (old-amount (get amount emission))
  )
    (asserts! (is-eq tx-sender (get submitted-by emission)) err-not-authorized)
    (asserts! (not (var-get contract-paused)) err-not-authorized)
    (asserts! (is-eq (get verification-level emission) verification-unverified) err-already-verified)
    (asserts! (> amount u0) err-invalid-amount)
    
    ;; Update emission record
    (map-set emission-records
      { emission-id: emission-id }
      (merge emission {
        amount: amount,
        methodology: methodology,
        notes: notes
      })
    )
    
    ;; Create audit entry
    (create-audit-entry emission-id "UPDATED" (some old-amount) (some amount) "Emission data updated before verification")
    
    (ok true)
  )
)

(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (var-set contract-paused true)
    (ok true)
  )
)

(define-public (unpause-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (var-set contract-paused false)
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-emission-record (emission-id uint))
  (map-get? emission-records { emission-id: emission-id })
)

(define-read-only (get-corporation-emissions (corporation-id uint) (year uint) (scope uint))
  (map-get? corporation-emissions { corporation-id: corporation-id, year: year, scope: scope })
)

(define-read-only (get-total-emissions (corporation-id uint) (year uint))
  (let (
    (scope1 (default-to { total-emissions: u0, verified-emissions: u0, submission-count: u0, last-updated: u0 }
              (map-get? corporation-emissions { corporation-id: corporation-id, year: year, scope: scope-1-direct })))
    (scope2 (default-to { total-emissions: u0, verified-emissions: u0, submission-count: u0, last-updated: u0 }
              (map-get? corporation-emissions { corporation-id: corporation-id, year: year, scope: scope-2-indirect-energy })))
    (scope3 (default-to { total-emissions: u0, verified-emissions: u0, submission-count: u0, last-updated: u0 }
              (map-get? corporation-emissions { corporation-id: corporation-id, year: year, scope: scope-3-other-indirect })))
  )
    (some {
      total-all-scopes: (+ (+ (get total-emissions scope1) (get total-emissions scope2)) (get total-emissions scope3)),
      verified-all-scopes: (+ (+ (get verified-emissions scope1) (get verified-emissions scope2)) (get verified-emissions scope3)),
      scope-1-total: (get total-emissions scope1),
      scope-2-total: (get total-emissions scope2),
      scope-3-total: (get total-emissions scope3)
    })
  )
)

(define-read-only (get-verifier-info (verifier principal))
  (map-get? authorized-verifiers { verifier: verifier })
)

(define-read-only (get-contract-stats)
  {
    total-emissions-recorded: (var-get total-emissions-recorded),
    total-verified-emissions: (var-get total-verified-emissions),
    next-emission-id: (var-get next-emission-id),
    contract-paused: (var-get contract-paused)
  }
)

(define-read-only (is-emission-verified (emission-id uint))
  (match (map-get? emission-records { emission-id: emission-id })
    emission (is-eq (get verification-level emission) verification-verified)
    false
  )
)

(define-read-only (get-audit-trail (trail-id uint))
  (map-get? audit-trail { trail-id: trail-id })
)
