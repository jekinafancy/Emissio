;; Emissio Corporate Registry Contract
;; Manages corporate registration, verification, and compliance tracking

;; Error codes
(define-constant err-not-authorized (err u200))
(define-constant err-corporation-not-found (err u201))
(define-constant err-corporation-already-registered (err u202))
(define-constant err-invalid-industry-code (err u203))
(define-constant err-verification-pending (err u204))
(define-constant err-already-verified (err u205))
(define-constant err-auditor-not-found (err u206))
(define-constant err-invalid-compliance-level (err u207))
(define-constant err-registration-expired (err u208))
(define-constant err-insufficient-privileges (err u209))

;; Constants
(define-constant contract-owner tx-sender)
(define-constant registration-validity-period u52596) ;; ~1 year in blocks
(define-constant verification-period u2160) ;; ~15 days in blocks

;; Industry codes (simplified - in production would use standard codes like NAICS)
(define-constant industry-manufacturing u1)
(define-constant industry-energy u2)
(define-constant industry-transport u3)
(define-constant industry-agriculture u4)
(define-constant industry-construction u5)
(define-constant industry-technology u6)
(define-constant industry-finance u7)
(define-constant industry-retail u8)

;; Verification levels
(define-constant verification-unverified u0)
(define-constant verification-pending u1)
(define-constant verification-basic u2)
(define-constant verification-standard u3)
(define-constant verification-premium u4)

;; Compliance levels
(define-constant compliance-non-compliant u0)
(define-constant compliance-basic u1)
(define-constant compliance-intermediate u2)
(define-constant compliance-advanced u3)
(define-constant compliance-exemplary u4)

;; Corporation sizes
(define-constant size-small u1)    ;; < 250 employees
(define-constant size-medium u2)   ;; 250-999 employees
(define-constant size-large u3)    ;; 1000+ employees

;; Data variables
(define-data-var next-corporation-id uint u1)
(define-data-var total-corporations uint u0)
(define-data-var total-verified-corporations uint u0)
(define-data-var contract-paused bool false)

;; Data maps
(define-map corporations
  { corporation-id: uint }
  {
    name: (string-ascii 200),
    legal-entity: (string-ascii 100),
    tax-identifier: (string-ascii 50),
    industry-code: uint,
    corporation-size: uint,
    headquarters-country: (string-ascii 50),
    registered-by: principal,
    registration-date: uint,
    expires-at: uint,
    verification-level: uint,
    compliance-level: uint,
    is-active: bool,
    annual-revenue: uint, ;; in millions USD
    employee-count: uint,
    website: (string-ascii 200),
    description: (string-ascii 500)
  }
)

(define-map corporation-contacts
  { corporation-id: uint }
  {
    primary-contact: principal,
    sustainability-officer: (optional principal),
    compliance-officer: (optional principal),
    contact-email: (string-ascii 100),
    phone: (string-ascii 20),
    address: (string-ascii 300)
  }
)

(define-map authorized-auditors
  { auditor: principal }
  {
    authorized: bool,
    name: (string-ascii 100),
    certification: (string-ascii 100),
    specialization: uint, ;; industry code
    corporations-audited: uint,
    authorization-date: uint,
    rating: uint ;; 1-5 scale
  }
)

(define-map verification-requests
  { request-id: uint }
  {
    corporation-id: uint,
    requested-level: uint,
    assigned-auditor: (optional principal),
    requested-at: uint,
    deadline: uint,
    status: uint, ;; pending, in-progress, completed, rejected
    documentation: (string-ascii 500),
    auditor-notes: (string-ascii 500)
  }
)

(define-map compliance-standards
  { standard-id: uint }
  {
    name: (string-ascii 100),
    description: (string-ascii 300),
    industry-codes: (list 8 uint),
    requirements: (string-ascii 500),
    minimum-verification-level: uint
  }
)

(define-map corporation-subsidiaries
  { parent-id: uint, subsidiary-id: uint }
  {
    relationship-type: uint, ;; wholly-owned, majority, minority
    ownership-percentage: uint,
    consolidate-emissions: bool,
    registered-at: uint
  }
)

(define-map regulatory-filings
  { filing-id: uint }
  {
    corporation-id: uint,
    filing-type: (string-ascii 50),
    regulatory-body: (string-ascii 100),
    filing-date: uint,
    compliance-period: uint,
    status: uint, ;; filed, accepted, rejected
    reference-number: (string-ascii 50)
  }
)

;; Private functions
(define-private (is-valid-industry-code (industry uint))
  (or
    (is-eq industry industry-manufacturing)
    (or
      (is-eq industry industry-energy)
      (or
        (is-eq industry industry-transport)
        (or
          (is-eq industry industry-agriculture)
          (or
            (is-eq industry industry-construction)
            (or
              (is-eq industry industry-technology)
              (or
                (is-eq industry industry-finance)
                (is-eq industry industry-retail)
              )
            )
          )
        )
      )
    )
  )
)

(define-private (is-valid-verification-level (level uint))
  (and (>= level verification-unverified) (<= level verification-premium))
)

(define-private (is-valid-compliance-level (level uint))
  (and (>= level compliance-non-compliant) (<= level compliance-exemplary))
)

(define-private (is-authorized-auditor (auditor principal))
  (default-to false
    (get authorized
      (map-get? authorized-auditors { auditor: auditor })
    )
  )
)

(define-private (calculate-corporation-size (employee-count uint))
  (if (< employee-count u250)
    size-small
    (if (< employee-count u1000)
      size-medium
      size-large
    )
  )
)

(define-private (is-corporation-expired (corporation-id uint))
  (match (map-get? corporations { corporation-id: corporation-id })
    corp (> stacks-block-height (get expires-at corp))
    true
  )
)

;; Public functions

;; Administrative functions
(define-public (authorize-auditor 
  (auditor principal)
  (name (string-ascii 100))
  (certification (string-ascii 100))
  (specialization uint)
)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (asserts! (not (var-get contract-paused)) err-not-authorized)
    (asserts! (is-valid-industry-code specialization) err-invalid-industry-code)
    
    (map-set authorized-auditors
      { auditor: auditor }
      {
        authorized: true,
        name: name,
        certification: certification,
        specialization: specialization,
        corporations-audited: u0,
        authorization-date: stacks-block-height,
        rating: u3 ;; Default rating
      }
    )
    (ok true)
  )
)

(define-public (deauthorize-auditor (auditor principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (let ((auditor-info (map-get? authorized-auditors { auditor: auditor })))
      (match auditor-info
        info (map-set authorized-auditors
               { auditor: auditor }
               (merge info { authorized: false })
             )
        false
      )
    )
    (ok true)
  )
)

;; Corporation registration
(define-public (register-corporation
  (name (string-ascii 200))
  (legal-entity (string-ascii 100))
  (tax-identifier (string-ascii 50))
  (industry-code uint)
  (headquarters-country (string-ascii 50))
  (annual-revenue uint)
  (employee-count uint)
  (website (string-ascii 200))
  (description (string-ascii 500))
)
  (let (
    (corporation-id (var-get next-corporation-id))
    (expires-at (+ stacks-block-height registration-validity-period))
    (corp-size (calculate-corporation-size employee-count))
  )
    (asserts! (not (var-get contract-paused)) err-not-authorized)
    (asserts! (is-valid-industry-code industry-code) err-invalid-industry-code)
    (asserts! (> employee-count u0) err-invalid-industry-code)
    
    ;; Create corporation record
    (map-set corporations
      { corporation-id: corporation-id }
      {
        name: name,
        legal-entity: legal-entity,
        tax-identifier: tax-identifier,
        industry-code: industry-code,
        corporation-size: corp-size,
        headquarters-country: headquarters-country,
        registered-by: tx-sender,
        registration-date: stacks-block-height,
        expires-at: expires-at,
        verification-level: verification-unverified,
        compliance-level: compliance-basic,
        is-active: true,
        annual-revenue: annual-revenue,
        employee-count: employee-count,
        website: website,
        description: description
      }
    )
    
    ;; Initialize contact information
    (map-set corporation-contacts
      { corporation-id: corporation-id }
      {
        primary-contact: tx-sender,
        sustainability-officer: none,
        compliance-officer: none,
        contact-email: "",
        phone: "",
        address: ""
      }
    )
    
    ;; Update counters
    (var-set next-corporation-id (+ corporation-id u1))
    (var-set total-corporations (+ (var-get total-corporations) u1))
    
    (ok corporation-id)
  )
)

(define-public (update-corporation-profile
  (corporation-id uint)
  (annual-revenue uint)
  (employee-count uint)
  (website (string-ascii 200))
  (description (string-ascii 500))
)
  (let (
    (corporation (unwrap! (map-get? corporations { corporation-id: corporation-id }) err-corporation-not-found))
    (corp-size (calculate-corporation-size employee-count))
  )
    (asserts! (is-eq tx-sender (get registered-by corporation)) err-not-authorized)
    (asserts! (not (var-get contract-paused)) err-not-authorized)
    (asserts! (get is-active corporation) err-corporation-not-found)
    (asserts! (not (is-corporation-expired corporation-id)) err-registration-expired)
    
    (map-set corporations
      { corporation-id: corporation-id }
      (merge corporation {
        corporation-size: corp-size,
        annual-revenue: annual-revenue,
        employee-count: employee-count,
        website: website,
        description: description
      })
    )
    
    (ok true)
  )
)

(define-public (update-contact-information
  (corporation-id uint)
  (sustainability-officer (optional principal))
  (compliance-officer (optional principal))
  (contact-email (string-ascii 100))
  (phone (string-ascii 20))
  (address (string-ascii 300))
)
  (let (
    (corporation (unwrap! (map-get? corporations { corporation-id: corporation-id }) err-corporation-not-found))
    (contacts (unwrap-panic (map-get? corporation-contacts { corporation-id: corporation-id })))
  )
    (asserts! (is-eq tx-sender (get registered-by corporation)) err-not-authorized)
    (asserts! (not (var-get contract-paused)) err-not-authorized)
    (asserts! (get is-active corporation) err-corporation-not-found)
    
    (map-set corporation-contacts
      { corporation-id: corporation-id }
      (merge contacts {
        sustainability-officer: sustainability-officer,
        compliance-officer: compliance-officer,
        contact-email: contact-email,
        phone: phone,
        address: address
      })
    )
    
    (ok true)
  )
)

;; Verification system
(define-public (request-verification (corporation-id uint) (requested-level uint) (documentation (string-ascii 500)))
  (let (
    (corporation (unwrap! (map-get? corporations { corporation-id: corporation-id }) err-corporation-not-found))
    (request-id (+ (var-get next-corporation-id) u10000))
  )
    (asserts! (is-eq tx-sender (get registered-by corporation)) err-not-authorized)
    (asserts! (not (var-get contract-paused)) err-not-authorized)
    (asserts! (is-valid-verification-level requested-level) err-invalid-compliance-level)
    (asserts! (> requested-level (get verification-level corporation)) err-already-verified)
    (asserts! (get is-active corporation) err-corporation-not-found)
    
    (map-set verification-requests
      { request-id: request-id }
      {
        corporation-id: corporation-id,
        requested-level: requested-level,
        assigned-auditor: none,
        requested-at: stacks-block-height,
        deadline: (+ stacks-block-height verification-period),
        status: verification-pending,
        documentation: documentation,
        auditor-notes: ""
      }
    )
    
    (ok request-id)
  )
)

(define-public (assign-auditor (request-id uint) (auditor principal))
  (let ((request (unwrap! (map-get? verification-requests { request-id: request-id }) err-corporation-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (asserts! (is-authorized-auditor auditor) err-auditor-not-found)
    (asserts! (is-eq (get status request) verification-pending) err-verification-pending)
    
    (map-set verification-requests
      { request-id: request-id }
      (merge request {
        assigned-auditor: (some auditor),
        status: u2 ;; in-progress
      })
    )
    
    (ok true)
  )
)

(define-public (complete-verification 
  (request-id uint)
  (approved bool)
  (auditor-notes (string-ascii 500))
)
  (let (
    (request (unwrap! (map-get? verification-requests { request-id: request-id }) err-corporation-not-found))
    (corporation-id (get corporation-id request))
    (corporation (unwrap-panic (map-get? corporations { corporation-id: corporation-id })))
  )
    (asserts! (is-some (get assigned-auditor request)) err-auditor-not-found)
    (asserts! (is-eq tx-sender (unwrap-panic (get assigned-auditor request))) err-not-authorized)
    (asserts! (not (var-get contract-paused)) err-not-authorized)
    (asserts! (is-eq (get status request) u2) err-verification-pending) ;; in-progress
    
    ;; Update verification request
    (map-set verification-requests
      { request-id: request-id }
      (merge request {
        status: (if approved u3 u4), ;; completed or rejected
        auditor-notes: auditor-notes
      })
    )
    
    ;; Update corporation if approved
    (if approved
      (begin
        (map-set corporations
          { corporation-id: corporation-id }
          (merge corporation { verification-level: (get requested-level request) })
        )
        (var-set total-verified-corporations (+ (var-get total-verified-corporations) u1))
      )
      true
    )
    
    ;; Update auditor stats
    (let ((auditor-info (unwrap-panic (map-get? authorized-auditors { auditor: tx-sender }))))
      (map-set authorized-auditors
        { auditor: tx-sender }
        (merge auditor-info { corporations-audited: (+ (get corporations-audited auditor-info) u1) })
      )
    )
    
    (ok approved)
  )
)

(define-public (renew-registration (corporation-id uint))
  (let ((corporation (unwrap! (map-get? corporations { corporation-id: corporation-id }) err-corporation-not-found)))
    (asserts! (is-eq tx-sender (get registered-by corporation)) err-not-authorized)
    (asserts! (not (var-get contract-paused)) err-not-authorized)
    (asserts! (get is-active corporation) err-corporation-not-found)
    
    (map-set corporations
      { corporation-id: corporation-id }
      (merge corporation { expires-at: (+ stacks-block-height registration-validity-period) })
    )
    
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
(define-read-only (get-corporation-info (corporation-id uint))
  (map-get? corporations { corporation-id: corporation-id })
)

(define-read-only (get-corporation-contacts (corporation-id uint))
  (map-get? corporation-contacts { corporation-id: corporation-id })
)

(define-read-only (get-auditor-info (auditor principal))
  (map-get? authorized-auditors { auditor: auditor })
)

(define-read-only (get-verification-request (request-id uint))
  (map-get? verification-requests { request-id: request-id })
)

(define-read-only (get-registry-stats)
  {
    total-corporations: (var-get total-corporations),
    total-verified-corporations: (var-get total-verified-corporations),
    next-corporation-id: (var-get next-corporation-id),
    contract-paused: (var-get contract-paused)
  }
)

(define-read-only (is-corporation-verified (corporation-id uint))
  (match (map-get? corporations { corporation-id: corporation-id })
    corp (> (get verification-level corp) verification-unverified)
    false
  )
)

(define-read-only (is-corporation-active (corporation-id uint))
  (match (map-get? corporations { corporation-id: corporation-id })
    corp (and (get is-active corp) (not (is-corporation-expired corporation-id)))
    false
  )
)
