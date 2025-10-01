;; title: contamination-alerting-and-escalation
;; version: 1.0.0
;; summary: Threshold-based alerts with automated escalation workflows to utilities
;; description: Monitors water quality thresholds and manages alert escalation based on contamination severity

;; constants
(define-constant ERR_NOT_AUTHORIZED (err u2001))
(define-constant ERR_ALERT_NOT_FOUND (err u2002))
(define-constant ERR_INVALID_SEVERITY (err u2003))
(define-constant ERR_INVALID_THRESHOLD (err u2004))
(define-constant ERR_UTILITY_NOT_FOUND (err u2005))
(define-constant ERR_ESCALATION_FAILED (err u2006))
(define-constant ERR_ALERT_ALREADY_RESOLVED (err u2007))

(define-constant CONTRACT_OWNER tx-sender)
(define-constant SEVERITY_LOW u1)
(define-constant SEVERITY_MEDIUM u2)
(define-constant SEVERITY_HIGH u3)
(define-constant SEVERITY_CRITICAL u4)

;; Threshold constants
(define-constant PH_MIN_SAFE u600) ;; pH 6.0
(define-constant PH_MAX_SAFE u900) ;; pH 9.0
(define-constant TURBIDITY_MAX_SAFE u400) ;; 4.0 NTU
(define-constant MICROBIAL_MAX_SAFE u0) ;; Zero tolerance for pathogens

;; Escalation timeouts (in blocks)
(define-constant ESCALATION_TIMEOUT_LOW u144) ;; ~24 hours
(define-constant ESCALATION_TIMEOUT_MEDIUM u72) ;; ~12 hours
(define-constant ESCALATION_TIMEOUT_HIGH u36) ;; ~6 hours
(define-constant ESCALATION_TIMEOUT_CRITICAL u6) ;; ~1 hour

;; data vars
(define-data-var alert-counter uint u0)
(define-data-var total-alerts uint u0)
(define-data-var active-alerts uint u0)
(define-data-var system-status (string-ascii 16) "operational")

;; data maps
(define-map alert-thresholds
  { parameter: (string-ascii 16) }
  {
    low-threshold: uint,
    medium-threshold: uint,
    high-threshold: uint,
    critical-threshold: uint,
    is-active: bool
  }
)

(define-map alerts
  { alert-id: uint }
  {
    sensor-id: (string-ascii 32),
    parameter: (string-ascii 16),
    severity: uint,
    reading-value: uint,
    threshold-breached: uint,
    location: (string-ascii 64),
    created-at: uint,
    updated-at: uint,
    status: (string-ascii 16), ;; "active", "acknowledged", "resolved", "escalated"
    assigned-utility: principal,
    escalation-level: uint,
    resolution-notes: (string-ascii 256)
  }
)

(define-map utilities
  { utility-address: principal }
  {
    utility-name: (string-ascii 64),
    contact-info: (string-ascii 128),
    coverage-areas: (list 10 (string-ascii 64)),
    is-active: bool,
    response-rating: uint, ;; 1-100 performance rating
    last-response-time: uint
  }
)

(define-map escalation-history
  { alert-id: uint, escalation-step: uint }
  {
    escalated-at: uint,
    escalated-to: principal,
    escalation-reason: (string-ascii 128),
    response-deadline: uint,
    was-responded: bool
  }
)

(define-map alert-responses
  { alert-id: uint }
  {
    responder: principal,
    response-time: uint,
    action-taken: (string-ascii 256),
    estimated-resolution: uint,
    follow-up-required: bool
  }
)

;; private functions
(define-private (is-authorized (user principal))
  (or (is-eq user CONTRACT_OWNER)
      (is-utility-authorized user))
)

(define-private (is-utility-authorized (user principal))
  (is-some (map-get? utilities { utility-address: user }))
)

(define-private (determine-severity (parameter (string-ascii 16)) (value uint))
  (let ((thresholds (unwrap-panic (map-get? alert-thresholds { parameter: parameter }))))
    (if (>= value (get critical-threshold thresholds))
      SEVERITY_CRITICAL
      (if (>= value (get high-threshold thresholds))
        SEVERITY_HIGH
        (if (>= value (get medium-threshold thresholds))
          SEVERITY_MEDIUM
          SEVERITY_LOW))))
)

(define-private (calculate-escalation-timeout (severity uint))
  (if (is-eq severity SEVERITY_CRITICAL)
    ESCALATION_TIMEOUT_CRITICAL
    (if (is-eq severity SEVERITY_HIGH)
      ESCALATION_TIMEOUT_HIGH
      (if (is-eq severity SEVERITY_MEDIUM)
        ESCALATION_TIMEOUT_MEDIUM
        ESCALATION_TIMEOUT_LOW)))
)

(define-private (find-responsible-utility (location (string-ascii 64)))
  ;; Simplified implementation - would normally search by coverage area
  ;; Return the first active utility for now
  CONTRACT_OWNER
)

(define-private (should-escalate (alert-id uint))
  (match (map-get? alerts { alert-id: alert-id })
    alert-data
    (let (
      (time-since-creation (- stacks-block-height (get created-at alert-data)))
      (escalation-timeout (calculate-escalation-timeout (get severity alert-data)))
    )
      (and (> time-since-creation escalation-timeout)
           (is-eq (get status alert-data) "active")))
    false)
)

(define-private (update-utility-rating (utility-address principal) (response-time uint))
  (match (map-get? utilities { utility-address: utility-address })
    utility-data
    (let (
      (expected-time (calculate-escalation-timeout SEVERITY_MEDIUM))
      (performance-score (if (<= response-time expected-time) u100 (/ (* u100 expected-time) response-time)))
      (current-rating (get response-rating utility-data))
      (new-rating (/ (+ current-rating performance-score) u2))
    )
      (map-set utilities
        { utility-address: utility-address }
        (merge utility-data { response-rating: new-rating, last-response-time: response-time })))
    false)
)

;; public functions
(define-public (initialize-thresholds)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    
    ;; Set pH thresholds
    (map-set alert-thresholds
      { parameter: "ph" }
      {
        low-threshold: u580,    ;; pH 5.8
        medium-threshold: u550, ;; pH 5.5
        high-threshold: u500,   ;; pH 5.0
        critical-threshold: u450, ;; pH 4.5
        is-active: true
      })
    
    ;; Set turbidity thresholds  
    (map-set alert-thresholds
      { parameter: "turbidity" }
      {
        low-threshold: u500,    ;; 5 NTU
        medium-threshold: u1000, ;; 10 NTU
        high-threshold: u2000,   ;; 20 NTU
        critical-threshold: u5000, ;; 50 NTU
        is-active: true
      })
    
    ;; Set microbial thresholds
    (map-set alert-thresholds
      { parameter: "microbial" }
      {
        low-threshold: u1,      ;; Any detection
        medium-threshold: u10,  ;; 10 CFU/ml
        high-threshold: u100,   ;; 100 CFU/ml
        critical-threshold: u1000, ;; 1000 CFU/ml
        is-active: true
      })
    
    (ok true)
  )
)

(define-public (register-utility (utility-name (string-ascii 64)) (contact-info (string-ascii 128)) 
                                 (coverage-areas (list 10 (string-ascii 64))))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    
    (map-set utilities
      { utility-address: tx-sender }
      {
        utility-name: utility-name,
        contact-info: contact-info,
        coverage-areas: coverage-areas,
        is-active: true,
        response-rating: u100,
        last-response-time: u0
      })
    
    (ok tx-sender)
  )
)

(define-public (create-alert (sensor-id (string-ascii 32)) (parameter (string-ascii 16)) 
                             (reading-value uint) (location (string-ascii 64)))
  (let (
    (alert-id (+ (var-get alert-counter) u1))
    (severity (determine-severity parameter reading-value))
    (assigned-utility (find-responsible-utility location))
    (threshold-breached (get low-threshold (unwrap! (map-get? alert-thresholds { parameter: parameter }) ERR_INVALID_THRESHOLD)))
  )
    (asserts! (is-authorized tx-sender) ERR_NOT_AUTHORIZED)
    
    (map-set alerts
      { alert-id: alert-id }
      {
        sensor-id: sensor-id,
        parameter: parameter,
        severity: severity,
        reading-value: reading-value,
        threshold-breached: threshold-breached,
        location: location,
        created-at: stacks-block-height,
        updated-at: stacks-block-height,
        status: "active",
        assigned-utility: assigned-utility,
        escalation-level: u1,
        resolution-notes: ""
      })
    
    (var-set alert-counter alert-id)
    (var-set total-alerts (+ (var-get total-alerts) u1))
    (var-set active-alerts (+ (var-get active-alerts) u1))
    
    (ok alert-id)
  )
)

(define-public (acknowledge-alert (alert-id uint) (responder principal))
  (let ((alert-data (unwrap! (map-get? alerts { alert-id: alert-id }) ERR_ALERT_NOT_FOUND)))
    (asserts! (is-utility-authorized responder) ERR_NOT_AUTHORIZED)
    (asserts! (not (is-eq (get status alert-data) "resolved")) ERR_ALERT_ALREADY_RESOLVED)
    
    (map-set alerts
      { alert-id: alert-id }
      (merge alert-data {
        status: "acknowledged",
        updated-at: stacks-block-height
      }))
    
    (map-set alert-responses
      { alert-id: alert-id }
      {
        responder: responder,
        response-time: (- stacks-block-height (get created-at alert-data)),
        action-taken: "Alert acknowledged",
        estimated-resolution: (+ stacks-block-height u144),
        follow-up-required: true
      })
    
    (update-utility-rating responder (- stacks-block-height (get created-at alert-data)))
    (ok true)
  )
)

(define-public (resolve-alert (alert-id uint) (resolution-notes (string-ascii 256)))
  (let ((alert-data (unwrap! (map-get? alerts { alert-id: alert-id }) ERR_ALERT_NOT_FOUND)))
    (asserts! (is-utility-authorized tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (not (is-eq (get status alert-data) "resolved")) ERR_ALERT_ALREADY_RESOLVED)
    
    (map-set alerts
      { alert-id: alert-id }
      (merge alert-data {
        status: "resolved",
        updated-at: stacks-block-height,
        resolution-notes: resolution-notes
      }))
    
    (var-set active-alerts (- (var-get active-alerts) u1))
    (ok true)
  )
)

(define-public (escalate-alert (alert-id uint) (escalation-reason (string-ascii 128)))
  (let (
    (alert-data (unwrap! (map-get? alerts { alert-id: alert-id }) ERR_ALERT_NOT_FOUND))
    (current-escalation (get escalation-level alert-data))
    (new-escalation-level (+ current-escalation u1))
  )
    (asserts! (is-authorized tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (should-escalate alert-id) ERR_ESCALATION_FAILED)
    
    (map-set alerts
      { alert-id: alert-id }
      (merge alert-data {
        status: "escalated",
        escalation-level: new-escalation-level,
        updated-at: stacks-block-height
      }))
    
    (map-set escalation-history
      { alert-id: alert-id, escalation-step: new-escalation-level }
      {
        escalated-at: stacks-block-height,
        escalated-to: (get assigned-utility alert-data),
        escalation-reason: escalation-reason,
        response-deadline: (+ stacks-block-height (calculate-escalation-timeout (get severity alert-data))),
        was-responded: false
      })
    
    (ok new-escalation-level)
  )
)

;; read only functions
(define-read-only (get-alert (alert-id uint))
  (map-get? alerts { alert-id: alert-id })
)

(define-read-only (get-threshold (parameter (string-ascii 16)))
  (map-get? alert-thresholds { parameter: parameter })
)

(define-read-only (get-utility-info (utility-address principal))
  (map-get? utilities { utility-address: utility-address })
)

(define-read-only (get-alert-response (alert-id uint))
  (map-get? alert-responses { alert-id: alert-id })
)

(define-read-only (get-escalation-history (alert-id uint) (escalation-step uint))
  (map-get? escalation-history { alert-id: alert-id, escalation-step: escalation-step })
)

(define-read-only (get-system-status)
  {
    total-alerts: (var-get total-alerts),
    active-alerts: (var-get active-alerts),
    system-status: (var-get system-status),
    alert-counter: (var-get alert-counter)
  }
)
