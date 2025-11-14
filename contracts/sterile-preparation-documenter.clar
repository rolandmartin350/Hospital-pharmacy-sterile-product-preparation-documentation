;; title: sterile-preparation-documenter
;; version: 1.0.0
;; summary: Hospital pharmacy sterile product preparation documentation system
;; description: Document sterile preparations, assign beyond-use dates, track components, maintain batch records, and ensure USP <797> compliance

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-expired (err u105))
(define-constant err-invalid-bud (err u106))
(define-constant err-invalid-risk-level (err u107))
(define-constant err-batch-not-verified (err u108))

;; Risk level constants (USP 797)
(define-constant risk-low u1)
(define-constant risk-medium u2)
(define-constant risk-high u3)

;; Batch status constants
(define-constant status-in-preparation u1)
(define-constant status-pending-verification u2)
(define-constant status-verified u3)
(define-constant status-released u4)
(define-constant status-quarantined u5)
(define-constant status-expired u6)

;; Component status
(define-constant component-active u1)
(define-constant component-expired u2)
(define-constant component-recalled u3)

;; Data Variables
(define-data-var formula-id-nonce uint u0)
(define-data-var batch-id-nonce uint u0)
(define-data-var component-id-nonce uint u0)
(define-data-var qc-id-nonce uint u0)

;; Data Maps

;; Master Formulas
(define-map master-formulas
  { formula-id: uint }
  {
    formula-name: (string-ascii 200),
    risk-level: uint,
    standard-bud-days: uint,
    is-active: bool,
    created-at: uint,
    created-by: principal
  }
)

;; Components (Ingredients)
(define-map components
  { component-id: uint }
  {
    component-name: (string-ascii 200),
    lot-number: (string-ascii 100),
    expiration-date: uint,
    supplier: (string-ascii 150),
    ndc-code: (string-ascii 50),
    status: uint,
    registered-at: uint
  }
)

;; Batch Records
(define-map batch-records
  { batch-id: uint }
  {
    formula-id: uint,
    batch-number: (string-ascii 50),
    preparation-date: uint,
    beyond-use-date: uint,
    risk-level: uint,
    status: uint,
    prepared-by: principal,
    verified-by: (optional principal),
    storage-conditions: (string-ascii 200)
  }
)

;; Batch Components (Links batches to components used)
(define-map batch-components
  { batch-id: uint, component-id: uint }
  {
    quantity-used: uint,
    added-at: uint,
    added-by: principal
  }
)

;; Quality Control Records
(define-map quality-control-records
  { qc-id: uint }
  {
    batch-id: uint,
    test-type: (string-ascii 100),
    test-result: bool,
    test-date: uint,
    tested-by: principal,
    notes: (string-ascii 500)
  }
)

;; Environmental Monitoring
(define-map environmental-logs
  { batch-id: uint }
  {
    iso-class: (string-ascii 20),
    temperature: uint,
    humidity: uint,
    particle-count: uint,
    recorded-at: uint,
    recorded-by: principal
  }
)

;; Pharmacist Authorization
(define-map authorized-pharmacists
  { pharmacist: principal }
  {
    license-number: (string-ascii 50),
    authorized-at: uint,
    is-active: bool
  }
)

;; Batch counts per pharmacist (for tracking)
(define-map pharmacist-batch-counts
  { pharmacist: principal }
  { total-batches: uint }
)

;; Public Functions

;; Register a master formula
(define-public (register-master-formula (formula-name (string-ascii 200)) (risk-level uint) (standard-bud-days uint))
  (let
    (
      (new-formula-id (+ (var-get formula-id-nonce) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (or (is-eq risk-level risk-low) (or (is-eq risk-level risk-medium) (is-eq risk-level risk-high))) err-invalid-risk-level)
    (asserts! (> standard-bud-days u0) err-invalid-bud)
    
    (map-set master-formulas
      { formula-id: new-formula-id }
      {
        formula-name: formula-name,
        risk-level: risk-level,
        standard-bud-days: standard-bud-days,
        is-active: true,
        created-at: block-height,
        created-by: tx-sender
      }
    )
    (var-set formula-id-nonce new-formula-id)
    (ok new-formula-id)
  )
)

;; Register a component
(define-public (register-component 
    (component-name (string-ascii 200)) 
    (lot-number (string-ascii 100)) 
    (expiration-date uint)
    (supplier (string-ascii 150))
    (ndc-code (string-ascii 50)))
  (let
    (
      (new-component-id (+ (var-get component-id-nonce) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> expiration-date block-height) err-expired)
    
    (map-set components
      { component-id: new-component-id }
      {
        component-name: component-name,
        lot-number: lot-number,
        expiration-date: expiration-date,
        supplier: supplier,
        ndc-code: ndc-code,
        status: component-active,
        registered-at: block-height
      }
    )
    (var-set component-id-nonce new-component-id)
    (ok new-component-id)
  )
)

;; Authorize a pharmacist
(define-public (authorize-pharmacist (pharmacist principal) (license-number (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-pharmacists
      { pharmacist: pharmacist }
      {
        license-number: license-number,
        authorized-at: block-height,
        is-active: true
      }
    )
    (ok true)
  )
)

;; Create a batch record
(define-public (create-batch-record 
    (formula-id uint) 
    (batch-number (string-ascii 50))
    (storage-conditions (string-ascii 200)))
  (let
    (
      (new-batch-id (+ (var-get batch-id-nonce) u1))
      (formula (unwrap! (map-get? master-formulas { formula-id: formula-id }) err-not-found))
      (pharmacist-auth (map-get? authorized-pharmacists { pharmacist: tx-sender }))
      (bud (+ block-height (get standard-bud-days formula)))
    )
    (asserts! (get is-active formula) err-invalid-status)
    (asserts! (is-some pharmacist-auth) err-unauthorized)
    
    (map-set batch-records
      { batch-id: new-batch-id }
      {
        formula-id: formula-id,
        batch-number: batch-number,
        preparation-date: block-height,
        beyond-use-date: bud,
        risk-level: (get risk-level formula),
        status: status-in-preparation,
        prepared-by: tx-sender,
        verified-by: none,
        storage-conditions: storage-conditions
      }
    )
    
    ;; Update pharmacist batch count
    (match (map-get? pharmacist-batch-counts { pharmacist: tx-sender })
      counts (map-set pharmacist-batch-counts { pharmacist: tx-sender } { total-batches: (+ (get total-batches counts) u1) })
      (map-set pharmacist-batch-counts { pharmacist: tx-sender } { total-batches: u1 })
    )
    
    (var-set batch-id-nonce new-batch-id)
    (ok new-batch-id)
  )
)

;; Add component to batch
(define-public (add-component-to-batch (batch-id uint) (component-id uint) (quantity-used uint))
  (let
    (
      (batch (unwrap! (map-get? batch-records { batch-id: batch-id }) err-not-found))
      (component (unwrap! (map-get? components { component-id: component-id }) err-not-found))
    )
    (asserts! (is-eq (get prepared-by batch) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status batch) status-in-preparation) err-invalid-status)
    (asserts! (is-eq (get status component) component-active) err-invalid-status)
    (asserts! (> (get expiration-date component) block-height) err-expired)
    
    (map-set batch-components
      { batch-id: batch-id, component-id: component-id }
      {
        quantity-used: quantity-used,
        added-at: block-height,
        added-by: tx-sender
      }
    )
    (ok true)
  )
)

;; Update batch status to pending verification
(define-public (submit-for-verification (batch-id uint))
  (let
    (
      (batch (unwrap! (map-get? batch-records { batch-id: batch-id }) err-not-found))
    )
    (asserts! (is-eq (get prepared-by batch) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status batch) status-in-preparation) err-invalid-status)
    
    (map-set batch-records
      { batch-id: batch-id }
      (merge batch { status: status-pending-verification })
    )
    (ok true)
  )
)

;; Verify batch (by another pharmacist)
(define-public (verify-batch (batch-id uint))
  (let
    (
      (batch (unwrap! (map-get? batch-records { batch-id: batch-id }) err-not-found))
      (pharmacist-auth (map-get? authorized-pharmacists { pharmacist: tx-sender }))
    )
    (asserts! (is-some pharmacist-auth) err-unauthorized)
    (asserts! (not (is-eq (get prepared-by batch) tx-sender)) err-unauthorized)
    (asserts! (is-eq (get status batch) status-pending-verification) err-invalid-status)
    
    (map-set batch-records
      { batch-id: batch-id }
      (merge batch { status: status-verified, verified-by: (some tx-sender) })
    )
    (ok true)
  )
)

;; Release batch for use
(define-public (release-batch (batch-id uint))
  (let
    (
      (batch (unwrap! (map-get? batch-records { batch-id: batch-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status batch) status-verified) err-batch-not-verified)
    (asserts! (> (get beyond-use-date batch) block-height) err-expired)
    
    (map-set batch-records
      { batch-id: batch-id }
      (merge batch { status: status-released })
    )
    (ok true)
  )
)

;; Record quality control test
(define-public (record-qc-test 
    (batch-id uint) 
    (test-type (string-ascii 100)) 
    (test-result bool)
    (notes (string-ascii 500)))
  (let
    (
      (new-qc-id (+ (var-get qc-id-nonce) u1))
      (batch (unwrap! (map-get? batch-records { batch-id: batch-id }) err-not-found))
      (pharmacist-auth (map-get? authorized-pharmacists { pharmacist: tx-sender }))
    )
    (asserts! (is-some pharmacist-auth) err-unauthorized)
    
    (map-set quality-control-records
      { qc-id: new-qc-id }
      {
        batch-id: batch-id,
        test-type: test-type,
        test-result: test-result,
        test-date: block-height,
        tested-by: tx-sender,
        notes: notes
      }
    )
    (var-set qc-id-nonce new-qc-id)
    (ok new-qc-id)
  )
)

;; Log environmental conditions
(define-public (log-environmental-data
    (batch-id uint)
    (iso-class (string-ascii 20))
    (temperature uint)
    (humidity uint)
    (particle-count uint))
  (let
    (
      (batch (unwrap! (map-get? batch-records { batch-id: batch-id }) err-not-found))
    )
    (asserts! (is-eq (get prepared-by batch) tx-sender) err-unauthorized)
    
    (map-set environmental-logs
      { batch-id: batch-id }
      {
        iso-class: iso-class,
        temperature: temperature,
        humidity: humidity,
        particle-count: particle-count,
        recorded-at: block-height,
        recorded-by: tx-sender
      }
    )
    (ok true)
  )
)

;; Quarantine batch
(define-public (quarantine-batch (batch-id uint))
  (let
    (
      (batch (unwrap! (map-get? batch-records { batch-id: batch-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set batch-records
      { batch-id: batch-id }
      (merge batch { status: status-quarantined })
    )
    (ok true)
  )
)

;; Update component status (for recalls)
(define-public (update-component-status (component-id uint) (new-status uint))
  (let
    (
      (component (unwrap! (map-get? components { component-id: component-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set components
      { component-id: component-id }
      (merge component { status: new-status })
    )
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-master-formula (formula-id uint))
  (map-get? master-formulas { formula-id: formula-id })
)

(define-read-only (get-component (component-id uint))
  (map-get? components { component-id: component-id })
)

(define-read-only (get-batch-record (batch-id uint))
  (map-get? batch-records { batch-id: batch-id })
)

(define-read-only (get-batch-component (batch-id uint) (component-id uint))
  (map-get? batch-components { batch-id: batch-id, component-id: component-id })
)

(define-read-only (get-qc-record (qc-id uint))
  (map-get? quality-control-records { qc-id: qc-id })
)

(define-read-only (get-environmental-log (batch-id uint))
  (map-get? environmental-logs { batch-id: batch-id })
)

(define-read-only (is-pharmacist-authorized (pharmacist principal))
  (match (map-get? authorized-pharmacists { pharmacist: pharmacist })
    auth (get is-active auth)
    false
  )
)

(define-read-only (is-batch-valid (batch-id uint))
  (match (map-get? batch-records { batch-id: batch-id })
    batch (and
            (is-eq (get status batch) status-released)
            (> (get beyond-use-date batch) block-height)
          )
    false
  )
)

(define-read-only (get-pharmacist-batch-count (pharmacist principal))
  (match (map-get? pharmacist-batch-counts { pharmacist: pharmacist })
    counts (get total-batches counts)
    u0
  )
)

(define-read-only (get-total-formulas)
  (ok (var-get formula-id-nonce))
)

(define-read-only (get-total-batches)
  (ok (var-get batch-id-nonce))
)

(define-read-only (get-total-components)
  (ok (var-get component-id-nonce))
)

