;; title: materials-provenance-tracker
;; version: 1.0.0
;; summary: Tracks construction materials from source to building site
;; description: Records material certifications and test results, tracks custody chain, validates compliance with specifications, and generates audit trails

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-data (err u104))
(define-constant err-not-certified (err u105))
(define-constant err-compliance-failed (err u106))
(define-constant err-invalid-custody (err u107))

;; Material status constants
(define-constant status-manufactured u1)
(define-constant status-certified u2)
(define-constant status-in-transit u3)
(define-constant status-delivered u4)
(define-constant status-installed u5)

;; Material type constants
(define-constant type-structural u1)
(define-constant type-lumber u2)
(define-constant type-electrical u3)
(define-constant type-plumbing u4)
(define-constant type-finishing u5)

;; data vars
(define-data-var material-nonce uint u0)
(define-data-var custody-event-nonce uint u0)
(define-data-var certification-nonce uint u0)
(define-data-var total-materials-tracked uint u0)

;; data maps

;; Core material information
(define-map materials
  { material-id: uint }
  {
    manufacturer: principal,
    material-type: uint,
    grade: (string-ascii 50),
    specifications: (string-ascii 200),
    manufactured-date: uint,
    status: uint,
    current-holder: principal,
    project-id: (optional uint),
    is-compliant: bool
  }
)

;; Material certifications
(define-map certifications
  { cert-id: uint }
  {
    material-id: uint,
    certifying-authority: principal,
    certification-type: (string-ascii 50),
    standard: (string-ascii 100),
    issue-date: uint,
    expiry-date: uint,
    test-results: (string-ascii 300),
    is-valid: bool
  }
)

;; Custody chain tracking
(define-map custody-events
  { event-id: uint }
  {
    material-id: uint,
    from-holder: principal,
    to-holder: principal,
    transfer-date: uint,
    location: (string-ascii 100),
    notes: (string-ascii 200)
  }
)

;; Project specifications for compliance checking
(define-map project-specifications
  { project-id: uint }
  {
    project-owner: principal,
    required-grade: (string-ascii 50),
    required-standards: (string-ascii 200),
    location: (string-ascii 100)
  }
)

;; Material to certification mapping
(define-map material-certifications
  { material-id: uint, cert-index: uint }
  { cert-id: uint }
)

;; Certified authorities registry
(define-map certified-authorities
  { authority: principal }
  { is-authorized: bool, authority-name: (string-ascii 100) }
)

;; Manufacturer registry
(define-map registered-manufacturers
  { manufacturer: principal }
  { is-registered: bool, company-name: (string-ascii 100), certification-count: uint }
)

;; Material audit trail count
(define-map material-audit-counts
  { material-id: uint }
  { custody-events: uint, certifications: uint }
)

;; public functions

;; Register a new material
(define-public (register-material (material-type uint) (grade (string-ascii 50)) (specifications (string-ascii 200)) (manufactured-date uint))
  (let
    (
      (material-id (+ (var-get material-nonce) u1))
      (manufacturer tx-sender)
    )
    (asserts! (> material-type u0) err-invalid-data)
    (asserts! (<= material-type u5) err-invalid-data)
    
    (map-set materials
      { material-id: material-id }
      {
        manufacturer: manufacturer,
        material-type: material-type,
        grade: grade,
        specifications: specifications,
        manufactured-date: manufactured-date,
        status: status-manufactured,
        current-holder: manufacturer,
        project-id: none,
        is-compliant: false
      }
    )
    
    ;; Initialize audit count
    (map-set material-audit-counts
      { material-id: material-id }
      { custody-events: u0, certifications: u0 }
    )
    
    ;; Update manufacturer record
    (map-set registered-manufacturers
      { manufacturer: manufacturer }
      (merge 
        (default-to { is-registered: true, company-name: "", certification-count: u0 }
                    (map-get? registered-manufacturers { manufacturer: manufacturer }))
        { is-registered: true }
      )
    )
    
    (var-set material-nonce material-id)
    (var-set total-materials-tracked (+ (var-get total-materials-tracked) u1))
    (ok material-id)
  )
)

;; Add certification for a material
(define-public (add-certification 
    (material-id uint) 
    (certification-type (string-ascii 50)) 
    (standard (string-ascii 100)) 
    (expiry-date uint)
    (test-results (string-ascii 300)))
  (let
    (
      (cert-id (+ (var-get certification-nonce) u1))
      (material (unwrap! (map-get? materials { material-id: material-id }) err-not-found))
      (certifying-authority tx-sender)
      (authority-record (unwrap! (map-get? certified-authorities { authority: certifying-authority }) err-unauthorized))
      (audit-count (unwrap! (map-get? material-audit-counts { material-id: material-id }) err-not-found))
    )
    (asserts! (get is-authorized authority-record) err-unauthorized)
    
    (map-set certifications
      { cert-id: cert-id }
      {
        material-id: material-id,
        certifying-authority: certifying-authority,
        certification-type: certification-type,
        standard: standard,
        issue-date: burn-block-height,
        expiry-date: expiry-date,
        test-results: test-results,
        is-valid: true
      }
    )
    
    ;; Link certification to material
    (map-set material-certifications
      { material-id: material-id, cert-index: (get certifications audit-count) }
      { cert-id: cert-id }
    )
    
    ;; Update material status
    (map-set materials
      { material-id: material-id }
      (merge material { status: status-certified })
    )
    
    ;; Update audit count
    (map-set material-audit-counts
      { material-id: material-id }
      (merge audit-count { certifications: (+ (get certifications audit-count) u1) })
    )
    
    (var-set certification-nonce cert-id)
    (ok cert-id)
  )
)

;; Transfer custody of material
(define-public (transfer-custody (material-id uint) (to-holder principal) (location (string-ascii 100)) (notes (string-ascii 200)))
  (let
    (
      (event-id (+ (var-get custody-event-nonce) u1))
      (material (unwrap! (map-get? materials { material-id: material-id }) err-not-found))
      (from-holder tx-sender)
      (audit-count (unwrap! (map-get? material-audit-counts { material-id: material-id }) err-not-found))
    )
    (asserts! (is-eq (get current-holder material) from-holder) err-unauthorized)
    
    ;; Record custody event
    (map-set custody-events
      { event-id: event-id }
      {
        material-id: material-id,
        from-holder: from-holder,
        to-holder: to-holder,
        transfer-date: burn-block-height,
        location: location,
        notes: notes
      }
    )
    
    ;; Update material holder and status
    (map-set materials
      { material-id: material-id }
      (merge material { 
        current-holder: to-holder,
        status: status-in-transit
      })
    )
    
    ;; Update audit count
    (map-set material-audit-counts
      { material-id: material-id }
      (merge audit-count { custody-events: (+ (get custody-events audit-count) u1) })
    )
    
    (var-set custody-event-nonce event-id)
    (ok event-id)
  )
)

;; Validate material compliance with project specifications
(define-public (validate-compliance (material-id uint) (project-id uint))
  (let
    (
      (material (unwrap! (map-get? materials { material-id: material-id }) err-not-found))
      (project-spec (unwrap! (map-get? project-specifications { project-id: project-id }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender (get project-owner project-spec))
                  (is-eq tx-sender contract-owner)) err-unauthorized)
    (asserts! (is-eq (get status material) status-certified) err-not-certified)
    
    ;; Check if grade matches
    (let
      (
        (is-compliant (is-eq (get grade material) (get required-grade project-spec)))
      )
      (map-set materials
        { material-id: material-id }
        (merge material { 
          is-compliant: is-compliant,
          project-id: (some project-id),
          status: (if is-compliant status-delivered status-certified)
        })
      )
      
      (if is-compliant
          (ok true)
          err-compliance-failed)
    )
  )
)

;; Mark material as installed
(define-public (mark-installed (material-id uint))
  (let
    (
      (material (unwrap! (map-get? materials { material-id: material-id }) err-not-found))
    )
    (asserts! (is-eq (get current-holder material) tx-sender) err-unauthorized)
    (asserts! (get is-compliant material) err-compliance-failed)
    
    (map-set materials
      { material-id: material-id }
      (merge material { status: status-installed })
    )
    (ok true)
  )
)

;; Register a certifying authority (owner only)
(define-public (register-authority (authority principal) (authority-name (string-ascii 100)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set certified-authorities
      { authority: authority }
      { is-authorized: true, authority-name: authority-name }
    )
    (ok true)
  )
)

;; Create project specification
(define-public (create-project-spec 
    (project-id uint)
    (required-grade (string-ascii 50))
    (required-standards (string-ascii 200))
    (location (string-ascii 100)))
  (let
    (
      (project-owner tx-sender)
    )
    (asserts! (is-none (map-get? project-specifications { project-id: project-id })) err-already-exists)
    
    (map-set project-specifications
      { project-id: project-id }
      {
        project-owner: project-owner,
        required-grade: required-grade,
        required-standards: required-standards,
        location: location
      }
    )
    (ok true)
  )
)

;; read only functions

;; Get material details
(define-read-only (get-material (material-id uint))
  (map-get? materials { material-id: material-id })
)

;; Get certification details
(define-read-only (get-certification (cert-id uint))
  (map-get? certifications { cert-id: cert-id })
)

;; Get custody event details
(define-read-only (get-custody-event (event-id uint))
  (map-get? custody-events { event-id: event-id })
)

;; Get project specifications
(define-read-only (get-project-spec (project-id uint))
  (map-get? project-specifications { project-id: project-id })
)

;; Get material audit trail count
(define-read-only (get-audit-count (material-id uint))
  (map-get? material-audit-counts { material-id: material-id })
)

;; Check if authority is certified
(define-read-only (is-certified-authority (authority principal))
  (default-to false (get is-authorized (map-get? certified-authorities { authority: authority })))
)

;; Get manufacturer info
(define-read-only (get-manufacturer-info (manufacturer principal))
  (map-get? registered-manufacturers { manufacturer: manufacturer })
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  {
    total-materials: (var-get material-nonce),
    total-tracked: (var-get total-materials-tracked),
    total-certifications: (var-get certification-nonce),
    total-custody-events: (var-get custody-event-nonce)
  }
)

;; Get material certification by index
(define-read-only (get-material-cert (material-id uint) (cert-index uint))
  (map-get? material-certifications { material-id: material-id, cert-index: cert-index })
)

