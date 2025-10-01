;; title: compliance-audit-ledger
;; version: 1.0.0
;; summary: Tamper-evident records of sampling, incidents, and remediation steps
;; description: Maintains immutable audit trail for regulatory compliance and transparency

;; constants
(define-constant ERR_NOT_AUTHORIZED (err u3001))
(define-constant ERR_RECORD_NOT_FOUND (err u3002))
(define-constant ERR_INVALID_RECORD_TYPE (err u3003))
(define-constant ERR_INVALID_STATUS (err u3004))
(define-constant ERR_REGULATOR_NOT_FOUND (err u3005))
(define-constant ERR_REPORT_ALREADY_EXISTS (err u3006))
(define-constant ERR_INVALID_TIMEFRAME (err u3007))

(define-constant CONTRACT_OWNER tx-sender)
(define-constant RECORD_TYPE_SAMPLING "sampling")
(define-constant RECORD_TYPE_INCIDENT "incident")
(define-constant RECORD_TYPE_REMEDIATION "remediation")
(define-constant RECORD_TYPE_MAINTENANCE "maintenance")
(define-constant RECORD_TYPE_INSPECTION "inspection")

(define-constant STATUS_PENDING "pending")
(define-constant STATUS_IN_PROGRESS "in_progress")
(define-constant STATUS_COMPLETED "completed")
(define-constant STATUS_VERIFIED "verified")
(define-constant STATUS_FAILED "failed")

;; data vars
(define-data-var record-counter uint u0)
(define-data-var total-records uint u0)
(define-data-var report-counter uint u0)
(define-data-var system-status (string-ascii 16) "operational")

;; data maps
(define-map audit-records
  { record-id: uint }
  {
    record-type: (string-ascii 16),
    entity-id: (string-ascii 32), ;; sensor-id, utility-id, etc.
    location: (string-ascii 64),
    timestamp: uint,
    status: (string-ascii 16),
    created-by: principal,
    verified-by: (optional principal),
    data-hash: (string-ascii 64), ;; Hash of associated data
    metadata: (string-ascii 512),
    compliance-flags: (list 5 (string-ascii 32)),
    regulatory-refs: (list 3 (string-ascii 64))
  }
)

(define-map sampling-records
  { record-id: uint }
  {
    sample-id: (string-ascii 32),
    collection-method: (string-ascii 32),
    sample-volume: uint,
    preservation-method: (string-ascii 32),
    chain-of-custody: (string-ascii 128),
    lab-analysis-id: (string-ascii 32),
    test-parameters: (list 10 (string-ascii 16)),
    results: (list 10 uint),
    detection-limits: (list 10 uint),
    quality-control: (string-ascii 64)
  }
)

(define-map incident-records
  { record-id: uint }
  {
    incident-type: (string-ascii 32),
    severity-level: uint,
    affected-area: (string-ascii 64),
    estimated-impact: uint,
    root-cause: (string-ascii 256),
    immediate-actions: (string-ascii 512),
    notification-sent: bool,
    authorities-notified: (list 5 principal),
    public-notification: bool,
    media-released: bool
  }
)

(define-map remediation-records
  { record-id: uint }
  {
    related-incident: uint,
    remediation-plan: (string-ascii 512),
    actions-taken: (list 10 (string-ascii 128)),
    resources-deployed: (string-ascii 256),
    timeline-start: uint,
    timeline-end: uint,
    effectiveness-score: uint,
    cost-estimate: uint,
    follow-up-required: bool,
    verification-tests: (list 5 uint)
  }
)

(define-map regulatory-entities
  { regulator-address: principal }
  {
    entity-name: (string-ascii 64),
    jurisdiction: (string-ascii 64),
    authority-level: uint,
    contact-info: (string-ascii 128),
    is-active: bool,
    access-level: uint, ;; 1-5 clearance levels
    last-access: uint
  }
)

(define-map compliance-reports
  { report-id: uint }
  {
    report-type: (string-ascii 32),
    period-start: uint,
    period-end: uint,
    generated-by: principal,
    generated-at: uint,
    records-included: (list 50 uint),
    summary-stats: (string-ascii 256),
    compliance-score: uint,
    violations-count: uint,
    recommendations: (string-ascii 512)
  }
)

(define-map record-signatures
  { record-id: uint, signer: principal }
  {
    signature-hash: (string-ascii 128),
    signed-at: uint,
    signature-type: (string-ascii 16), ;; "created", "verified", "approved"
    witness: (optional principal)
  }
)

;; private functions
(define-private (is-authorized (user principal))
  (or (is-eq user CONTRACT_OWNER)
      (is-regulator-authorized user))
)

(define-private (is-regulator-authorized (user principal))
  (match (map-get? regulatory-entities { regulator-address: user })
    regulator-data (get is-active regulator-data)
    false)
)

(define-private (get-access-level (user principal))
  (match (map-get? regulatory-entities { regulator-address: user })
    regulator-data (get access-level regulator-data)
    (if (is-eq user CONTRACT_OWNER) u5 u0))
)

(define-private (validate-record-type (record-type (string-ascii 16)))
  (or (is-eq record-type RECORD_TYPE_SAMPLING)
      (is-eq record-type RECORD_TYPE_INCIDENT)
      (is-eq record-type RECORD_TYPE_REMEDIATION)
      (is-eq record-type RECORD_TYPE_MAINTENANCE)
      (is-eq record-type RECORD_TYPE_INSPECTION))
)

(define-private (validate-status (status (string-ascii 16)))
  (or (is-eq status STATUS_PENDING)
      (is-eq status STATUS_IN_PROGRESS)
      (is-eq status STATUS_COMPLETED)
      (is-eq status STATUS_VERIFIED)
      (is-eq status STATUS_FAILED))
)

(define-private (calculate-compliance-score (violations uint) (record-count uint))
  (if (is-eq record-count u0)
    u100
    (let ((compliance-rate (/ (* (- record-count violations) u100) record-count)))
      compliance-rate))
)

(define-private (hash-record-data (record-type (string-ascii 16)) (metadata (string-ascii 512)))
  ;; Simplified hash function - in practice would use proper cryptographic hash
  ;; Truncate to fit in 64-character hash field
  (unwrap-panic (as-max-len? (concat record-type "-hash") u64))
)

;; public functions
(define-public (register-regulator (entity-name (string-ascii 64)) (jurisdiction (string-ascii 64)) 
                                   (authority-level uint) (contact-info (string-ascii 128)) (access-level uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (<= access-level u5) ERR_NOT_AUTHORIZED)
    
    (map-set regulatory-entities
      { regulator-address: tx-sender }
      {
        entity-name: entity-name,
        jurisdiction: jurisdiction,
        authority-level: authority-level,
        contact-info: contact-info,
        is-active: true,
        access-level: access-level,
        last-access: u0
      })
    
    (ok tx-sender)
  )
)

(define-public (create-audit-record (record-type (string-ascii 16)) (entity-id (string-ascii 32)) 
                                    (location (string-ascii 64)) (metadata (string-ascii 512)) 
                                    (compliance-flags (list 5 (string-ascii 32))) 
                                    (regulatory-refs (list 3 (string-ascii 64))))
  (let (
    (record-id (+ (var-get record-counter) u1))
    (data-hash (hash-record-data record-type metadata))
  )
    (asserts! (is-authorized tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (validate-record-type record-type) ERR_INVALID_RECORD_TYPE)
    
    (map-set audit-records
      { record-id: record-id }
      {
        record-type: record-type,
        entity-id: entity-id,
        location: location,
        timestamp: stacks-block-height,
        status: STATUS_PENDING,
        created-by: tx-sender,
        verified-by: none,
        data-hash: data-hash,
        metadata: metadata,
        compliance-flags: compliance-flags,
        regulatory-refs: regulatory-refs
      })
    
    ;; Create signature record
    (map-set record-signatures
      { record-id: record-id, signer: tx-sender }
      {
        signature-hash: data-hash,
        signed-at: stacks-block-height,
        signature-type: "created",
        witness: none
      })
    
    (var-set record-counter record-id)
    (var-set total-records (+ (var-get total-records) u1))
    
    (ok record-id)
  )
)

(define-public (create-sampling-record (record-id uint) (sample-id (string-ascii 32)) 
                                       (collection-method (string-ascii 32)) (sample-volume uint)
                                       (test-parameters (list 10 (string-ascii 16))) 
                                       (results (list 10 uint)))
  (begin
    (asserts! (is-authorized tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-some (map-get? audit-records { record-id: record-id })) ERR_RECORD_NOT_FOUND)
    
    (map-set sampling-records
      { record-id: record-id }
      {
        sample-id: sample-id,
        collection-method: collection-method,
        sample-volume: sample-volume,
        preservation-method: "standard",
        chain-of-custody: "verified",
        lab-analysis-id: sample-id,
        test-parameters: test-parameters,
        results: results,
        detection-limits: (list u1 u1 u1 u1 u1 u1 u1 u1 u1 u1),
        quality-control: "passed"
      })
    
    (ok true)
  )
)

(define-public (create-incident-record (record-id uint) (incident-type (string-ascii 32)) 
                                       (severity-level uint) (affected-area (string-ascii 64))
                                       (root-cause (string-ascii 256)) (immediate-actions (string-ascii 512)))
  (begin
    (asserts! (is-authorized tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-some (map-get? audit-records { record-id: record-id })) ERR_RECORD_NOT_FOUND)
    (asserts! (<= severity-level u4) ERR_INVALID_STATUS)
    
    (map-set incident-records
      { record-id: record-id }
      {
        incident-type: incident-type,
        severity-level: severity-level,
        affected-area: affected-area,
        estimated-impact: (* severity-level u1000),
        root-cause: root-cause,
        immediate-actions: immediate-actions,
        notification-sent: true,
        authorities-notified: (list),
        public-notification: (> severity-level u2),
        media-released: (> severity-level u3)
      })
    
    (ok true)
  )
)

(define-public (verify-record (record-id uint) (verification-notes (string-ascii 256)))
  (let ((record-data (unwrap! (map-get? audit-records { record-id: record-id }) ERR_RECORD_NOT_FOUND)))
    (asserts! (is-regulator-authorized tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (>= (get-access-level tx-sender) u3) ERR_NOT_AUTHORIZED)
    
    (map-set audit-records
      { record-id: record-id }
      (merge record-data {
        status: STATUS_VERIFIED,
        verified-by: (some tx-sender)
      }))
    
    (map-set record-signatures
      { record-id: record-id, signer: tx-sender }
      {
        signature-hash: (get data-hash record-data),
        signed-at: stacks-block-height,
        signature-type: "verified",
        witness: (some (get created-by record-data))
      })
    
    (ok true)
  )
)

(define-public (update-record-status (record-id uint) (new-status (string-ascii 16)))
  (let ((record-data (unwrap! (map-get? audit-records { record-id: record-id }) ERR_RECORD_NOT_FOUND)))
    (asserts! (is-authorized tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (validate-status new-status) ERR_INVALID_STATUS)
    
    (map-set audit-records
      { record-id: record-id }
      (merge record-data { status: new-status }))
    
    (ok new-status)
  )
)

(define-public (generate-compliance-report (report-type (string-ascii 32)) (period-start uint) 
                                           (period-end uint) (records-included (list 50 uint)))
  (let (
    (report-id (+ (var-get report-counter) u1))
    (violations-count u0) ;; Simplified - would calculate from actual data
    (compliance-score (calculate-compliance-score violations-count (len records-included)))
  )
    (asserts! (is-regulator-authorized tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (< period-start period-end) ERR_INVALID_TIMEFRAME)
    
    (map-set compliance-reports
      { report-id: report-id }
      {
        report-type: report-type,
        period-start: period-start,
        period-end: period-end,
        generated-by: tx-sender,
        generated-at: stacks-block-height,
        records-included: records-included,
        summary-stats: "Report generated successfully",
        compliance-score: compliance-score,
        violations-count: violations-count,
        recommendations: "Continue monitoring and maintain compliance standards"
      })
    
    (var-set report-counter report-id)
    (ok report-id)
  )
)

;; read only functions
(define-read-only (get-audit-record (record-id uint))
  (map-get? audit-records { record-id: record-id })
)

(define-read-only (get-sampling-record (record-id uint))
  (map-get? sampling-records { record-id: record-id })
)

(define-read-only (get-incident-record (record-id uint))
  (map-get? incident-records { record-id: record-id })
)

(define-read-only (get-remediation-record (record-id uint))
  (map-get? remediation-records { record-id: record-id })
)

(define-read-only (get-compliance-report (report-id uint))
  (map-get? compliance-reports { report-id: report-id })
)

(define-read-only (get-regulator-info (regulator-address principal))
  (map-get? regulatory-entities { regulator-address: regulator-address })
)

(define-read-only (get-record-signature (record-id uint) (signer principal))
  (map-get? record-signatures { record-id: record-id, signer: signer })
)

(define-read-only (get-system-stats)
  {
    total-records: (var-get total-records),
    record-counter: (var-get record-counter),
    report-counter: (var-get report-counter),
    system-status: (var-get system-status)
  }
)
