;; title: citizen-reporting-rewards
;; version: 1.0.0
;; summary: Token rewards for verified issue reports and community testing contributions
;; description: Manages community reporting system and distributes rewards for water quality contributions

;; constants
(define-constant ERR_NOT_AUTHORIZED (err u4001))
(define-constant ERR_REPORT_NOT_FOUND (err u4002))
(define-constant ERR_INVALID_REPORT_TYPE (err u4003))
(define-constant ERR_INSUFFICIENT_BALANCE (err u4004))
(define-constant ERR_ALREADY_VERIFIED (err u4005))
(define-constant ERR_VERIFICATION_FAILED (err u4006))
(define-constant ERR_REWARD_ALREADY_CLAIMED (err u4007))
(define-constant ERR_INVALID_COORDINATES (err u4008))

(define-constant CONTRACT_OWNER tx-sender)
(define-constant TOKEN_SUPPLY u1000000000000) ;; 1 trillion micro-tokens

;; Report types
(define-constant REPORT_TYPE_TASTE "taste")
(define-constant REPORT_TYPE_ODOR "odor")
(define-constant REPORT_TYPE_COLOR "color")
(define-constant REPORT_TYPE_TESTING "testing")
(define-constant REPORT_TYPE_CONTAMINATION "contamination")
(define-constant REPORT_TYPE_INFRASTRUCTURE "infrastructure")

;; Reward tiers
(define-constant REWARD_BASIC u100000) ;; 100k micro-tokens
(define-constant REWARD_VERIFIED u500000) ;; 500k micro-tokens
(define-constant REWARD_CRITICAL u1000000) ;; 1M micro-tokens
(define-constant REWARD_TESTING u2000000) ;; 2M micro-tokens for lab testing

;; Verification requirements
(define-constant MIN_VERIFICATIONS u2)
(define-constant VERIFICATION_TIMEOUT u1440) ;; ~10 days

;; data vars
(define-data-var report-counter uint u0)
(define-data-var total-reports uint u0)
(define-data-var total-rewards-distributed uint u0)
(define-data-var contract-balance uint TOKEN_SUPPLY)
(define-data-var verification-required-threshold uint u3)

;; data maps
(define-map citizen-reports
  { report-id: uint }
  {
    reporter: principal,
    report-type: (string-ascii 16),
    location: (string-ascii 64),
    coordinates: { latitude: int, longitude: int },
    description: (string-ascii 512),
    evidence-hash: (string-ascii 64),
    severity-estimate: uint, ;; 1-5 scale
    timestamp: uint,
    verification-status: (string-ascii 16), ;; "pending", "verified", "disputed", "rejected"
    verification-count: uint,
    reward-amount: uint,
    reward-claimed: bool,
    follow-up-required: bool,
    related-sensor: (optional (string-ascii 32))
  }
)

(define-map citizen-profiles
  { citizen-address: principal }
  {
    reputation-score: uint, ;; 0-100 reputation rating
    reports-submitted: uint,
    verified-reports: uint,
    rejected-reports: uint,
    total-rewards-earned: uint,
    last-activity: uint,
    is-trusted-reporter: bool,
    specialization: (string-ascii 32), ;; "testing", "visual", "general"
    location-preference: (string-ascii 64)
  }
)

(define-map report-verifications
  { report-id: uint, verifier: principal }
  {
    verification-type: (string-ascii 16), ;; "support", "dispute", "expert"
    verification-notes: (string-ascii 256),
    verification-timestamp: uint,
    confidence-level: uint, ;; 1-5 confidence scale
    evidence-provided: bool
  }
)

(define-map community-testing
  { test-id: uint }
  {
    tester: principal,
    test-type: (string-ascii 32),
    location: (string-ascii 64),
    test-results: (list 5 uint),
    methodology: (string-ascii 128),
    equipment-used: (string-ascii 64),
    timestamp: uint,
    verification-status: (string-ascii 16),
    reward-amount: uint,
    reward-claimed: bool
  }
)

(define-map token-balances
  { holder: principal }
  { balance: uint }
)

(define-map reward-history
  { recipient: principal, transaction-id: uint }
  {
    reward-type: (string-ascii 16),
    amount: uint,
    earned-at: uint,
    reason: (string-ascii 128),
    related-report: (optional uint)
  }
)

(define-map leaderboard
  { period: uint } ;; monthly periods
  {
    top-reporters: (list 10 principal),
    top-scores: (list 10 uint),
    period-start: uint,
    period-end: uint,
    total-participants: uint
  }
)

;; private functions
(define-private (is-authorized (user principal))
  (is-eq user CONTRACT_OWNER)
)


(define-private (validate-report-type (report-type (string-ascii 16)))
  (or (is-eq report-type REPORT_TYPE_TASTE)
      (is-eq report-type REPORT_TYPE_ODOR)
      (is-eq report-type REPORT_TYPE_COLOR)
      (is-eq report-type REPORT_TYPE_TESTING)
      (is-eq report-type REPORT_TYPE_CONTAMINATION)
      (is-eq report-type REPORT_TYPE_INFRASTRUCTURE))
)

(define-private (calculate-reward-amount (report-type (string-ascii 16)) (severity uint) (is-verified bool))
  (let (
    (base-reward (if (is-eq report-type REPORT_TYPE_TESTING)
                   REWARD_TESTING
                   (if (>= severity u4)
                     REWARD_CRITICAL
                     (if is-verified
                       REWARD_VERIFIED
                       REWARD_BASIC))))
  )
    base-reward)
)


(define-private (transfer-tokens (from principal) (to principal) (amount uint))
  (let (
    (from-balance (default-to u0 (get balance (map-get? token-balances { holder: from }))))
    (to-balance (default-to u0 (get balance (map-get? token-balances { holder: to }))))
  )
    (asserts! (>= from-balance amount) ERR_INSUFFICIENT_BALANCE)
    
    (map-set token-balances { holder: from } { balance: (- from-balance amount) })
    (map-set token-balances { holder: to } { balance: (+ to-balance amount) })
    
    (ok amount))
)

(define-private (mint-tokens (recipient principal) (amount uint))
  (let (
    (current-balance (default-to u0 (get balance (map-get? token-balances { holder: recipient }))))
    (current-contract-balance (var-get contract-balance))
  )
    (asserts! (>= current-contract-balance amount) ERR_INSUFFICIENT_BALANCE)
    
    (map-set token-balances { holder: recipient } { balance: (+ current-balance amount) })
    (var-set contract-balance (- current-contract-balance amount))
    
    (ok amount))
)

;; public functions
(define-public (submit-report (report-type (string-ascii 16)) (location (string-ascii 64)) 
                              (coordinates { latitude: int, longitude: int }) (description (string-ascii 512))
                              (evidence-hash (string-ascii 64)) (severity-estimate uint))
  (let (
    (report-id (+ (var-get report-counter) u1))
    (reward-amount (calculate-reward-amount report-type severity-estimate false))
  )
    (asserts! (validate-report-type report-type) ERR_INVALID_REPORT_TYPE)
    (asserts! (and (<= severity-estimate u5) (> severity-estimate u0)) ERR_INVALID_REPORT_TYPE)
    (asserts! (and (>= (get latitude coordinates) -90000000) (<= (get latitude coordinates) 90000000)) ERR_INVALID_COORDINATES)
    (asserts! (and (>= (get longitude coordinates) -180000000) (<= (get longitude coordinates) 180000000)) ERR_INVALID_COORDINATES)
    
    (map-set citizen-reports
      { report-id: report-id }
      {
        reporter: tx-sender,
        report-type: report-type,
        location: location,
        coordinates: coordinates,
        description: description,
        evidence-hash: evidence-hash,
        severity-estimate: severity-estimate,
        timestamp: stacks-block-height,
        verification-status: "pending",
        verification-count: u0,
        reward-amount: reward-amount,
        reward-claimed: false,
        follow-up-required: (>= severity-estimate u3),
        related-sensor: none
      })
    
    ;; Update citizen profile
    (let (
      (current-profile (default-to
                        { reputation-score: u50, reports-submitted: u0, verified-reports: u0,
                          rejected-reports: u0, total-rewards-earned: u0, last-activity: u0,
                          is-trusted-reporter: false, specialization: "general", location-preference: "" }
                        (map-get? citizen-profiles { citizen-address: tx-sender })))
    )
      (map-set citizen-profiles
        { citizen-address: tx-sender }
        (merge current-profile {
          reports-submitted: (+ (get reports-submitted current-profile) u1),
        last-activity: stacks-block-height,
          location-preference: location
        })))
    
    (var-set report-counter report-id)
    (var-set total-reports (+ (var-get total-reports) u1))
    
    (ok report-id)
  )
)

(define-public (verify-report (report-id uint) (verification-type (string-ascii 16)) 
                              (verification-notes (string-ascii 256)) (confidence-level uint))
  (let (
    (report-data (unwrap! (map-get? citizen-reports { report-id: report-id }) ERR_REPORT_NOT_FOUND))
    (current-verifications (get verification-count report-data))
  )
    (asserts! (not (is-eq tx-sender (get reporter report-data))) ERR_NOT_AUTHORIZED)
    (asserts! (and (<= confidence-level u5) (> confidence-level u0)) ERR_VERIFICATION_FAILED)
    (asserts! (is-none (map-get? report-verifications { report-id: report-id, verifier: tx-sender })) ERR_ALREADY_VERIFIED)
    
    (map-set report-verifications
      { report-id: report-id, verifier: tx-sender }
      {
        verification-type: verification-type,
        verification-notes: verification-notes,
        verification-timestamp: stacks-block-height,
        confidence-level: confidence-level,
        evidence-provided: (> (len verification-notes) u50)
      })
    
    (let (
      (new-verification-count (+ current-verifications u1))
      (verification-status (if (>= new-verification-count MIN_VERIFICATIONS) "verified" "pending"))
    )
      (map-set citizen-reports
        { report-id: report-id }
        (merge report-data {
          verification-count: new-verification-count,
          verification-status: verification-status
        }))
      
      ;; Update reporter reputation if verified - simplified to avoid circular dependency
      true
    )
    
    (ok true)
  )
)

(define-public (claim-reward (report-id uint))
  (let (
    (report-data (unwrap! (map-get? citizen-reports { report-id: report-id }) ERR_REPORT_NOT_FOUND))
  )
    (asserts! (is-eq tx-sender (get reporter report-data)) ERR_NOT_AUTHORIZED)
    (asserts! (not (get reward-claimed report-data)) ERR_REWARD_ALREADY_CLAIMED)
    (asserts! (is-eq (get verification-status report-data) "verified") ERR_VERIFICATION_FAILED)
    
    (let (
      (reward-amount (get reward-amount report-data))
      (final-amount reward-amount) ;; Full reward for verified reports
    )
      (unwrap! (mint-tokens tx-sender final-amount) ERR_INSUFFICIENT_BALANCE)
      
      (map-set citizen-reports
        { report-id: report-id }
        (merge report-data { reward-claimed: true }))
      
      ;; Update citizen profile
      (let (
        (current-profile (unwrap-panic (map-get? citizen-profiles { citizen-address: tx-sender })))
      )
        (map-set citizen-profiles
          { citizen-address: tx-sender }
          (merge current-profile {
            total-rewards-earned: (+ (get total-rewards-earned current-profile) final-amount)
          })))
      
      (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) final-amount))
      
      (ok final-amount)
    )
  )
)

(define-public (submit-community-test (test-type (string-ascii 32)) (location (string-ascii 64)) 
                                      (test-results (list 5 uint)) (methodology (string-ascii 128)))
  (let (
    (test-id (+ (var-get report-counter) u1))
    (reward-amount REWARD_TESTING)
  )
    (map-set community-testing
      { test-id: test-id }
      {
        tester: tx-sender,
        test-type: test-type,
        location: location,
        test-results: test-results,
        methodology: methodology,
        equipment-used: "citizen-kit",
        timestamp: stacks-block-height,
        verification-status: "pending",
        reward-amount: reward-amount,
        reward-claimed: false
      })
    
    ;; Award immediate partial reward for testing participation
    (unwrap! (mint-tokens tx-sender (/ reward-amount u4)) ERR_INSUFFICIENT_BALANCE)
    
    (ok test-id)
  )
)

(define-public (update-trusted-status (citizen principal) (is-trusted bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    
    (let (
      (current-profile (default-to
                        { reputation-score: u50, reports-submitted: u0, verified-reports: u0,
                          rejected-reports: u0, total-rewards-earned: u0, last-activity: u0,
                          is-trusted-reporter: false, specialization: "general", location-preference: "" }
                        (map-get? citizen-profiles { citizen-address: citizen })))
    )
      (map-set citizen-profiles
        { citizen-address: citizen }
        (merge current-profile { is-trusted-reporter: is-trusted }))
    )
    
    (ok is-trusted)
  )
)

;; read only functions
(define-read-only (get-report (report-id uint))
  (map-get? citizen-reports { report-id: report-id })
)

(define-read-only (get-citizen-profile (citizen-address principal))
  (map-get? citizen-profiles { citizen-address: citizen-address })
)

(define-read-only (get-token-balance (holder principal))
  (default-to u0 (get balance (map-get? token-balances { holder: holder })))
)

(define-read-only (get-verification (report-id uint) (verifier principal))
  (map-get? report-verifications { report-id: report-id, verifier: verifier })
)

(define-read-only (get-community-test (test-id uint))
  (map-get? community-testing { test-id: test-id })
)

(define-read-only (get-system-stats)
  {
    total-reports: (var-get total-reports),
    report-counter: (var-get report-counter),
    total-rewards-distributed: (var-get total-rewards-distributed),
    contract-balance: (var-get contract-balance)
  }
)
