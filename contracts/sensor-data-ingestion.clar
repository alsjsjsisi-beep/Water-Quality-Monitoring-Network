;; title: sensor-data-ingestion
;; version: 1.0.0
;; summary: Ingests and normalizes readings from turbidity, pH, and microbial sensors
;; description: Deployed throughout the water distribution network to provide real-time monitoring

;; constants
(define-constant ERR_NOT_AUTHORIZED (err u1001))
(define-constant ERR_SENSOR_NOT_FOUND (err u1002))
(define-constant ERR_INVALID_READING (err u1003))
(define-constant ERR_SENSOR_ALREADY_EXISTS (err u1004))
(define-constant ERR_INVALID_SENSOR_TYPE (err u1005))
(define-constant ERR_READING_TOO_OLD (err u1006))
(define-constant ERR_INVALID_LOCATION (err u1007))

(define-constant CONTRACT_OWNER tx-sender)
(define-constant MAX_READING_AGE u86400) ;; 24 hours in seconds
(define-constant MIN_PH_VALUE u0)
(define-constant MAX_PH_VALUE u1400) ;; pH 14.00 in hundredths
(define-constant MAX_TURBIDITY_VALUE u10000) ;; 100 NTU in hundredths
(define-constant MAX_MICROBIAL_COUNT u100000) ;; CFU/ml

;; data vars
(define-data-var total-sensors uint u0)
(define-data-var total-readings uint u0)
(define-data-var system-status (string-ascii 16) "active")

;; data maps
(define-map sensors
  { sensor-id: (string-ascii 32) }
  {
    sensor-type: (string-ascii 16), ;; "ph", "turbidity", "microbial"
    location: (string-ascii 64),
    latitude: int,
    longitude: int,
    is-active: bool,
    registered-at: uint,
    last-maintenance: uint,
    calibration-date: uint,
    operator: principal
  }
)

(define-map readings
  { sensor-id: (string-ascii 32), timestamp: uint }
  {
    raw-value: uint,
    normalized-value: uint,
    quality-score: uint, ;; 0-100 quality assessment
    temperature: uint, ;; Celsius in tenths
    validation-status: (string-ascii 16), ;; "valid", "suspect", "invalid"
    processed-at: uint,
    metadata: (string-ascii 256)
  }
)

(define-map sensor-stats
  { sensor-id: (string-ascii 32) }
  {
    total-readings: uint,
    last-reading-time: uint,
    average-value: uint,
    min-value: uint,
    max-value: uint,
    valid-readings: uint,
    invalid-readings: uint
  }
)

;; private functions
(define-private (is-authorized (user principal))
  (or (is-eq user CONTRACT_OWNER)
      (is-sensor-operator user))
)

(define-private (is-sensor-operator (user principal))
  ;; Check if user operates any sensor - simplified implementation
  false
)

(define-private (validate-ph-reading (value uint))
  (and (>= value MIN_PH_VALUE) (<= value MAX_PH_VALUE))
)

(define-private (validate-turbidity-reading (value uint))
  (<= value MAX_TURBIDITY_VALUE)
)

(define-private (validate-microbial-reading (value uint))
  (<= value MAX_MICROBIAL_COUNT)
)

(define-private (normalize-ph-value (raw-value uint))
  ;; Normalize pH to standard scale (0-1400 representing 0.00-14.00)
  raw-value
)

(define-private (normalize-turbidity-value (raw-value uint))
  ;; Normalize turbidity to NTU * 100 (for decimal precision)
  raw-value
)

(define-private (normalize-microbial-value (raw-value uint))
  ;; Normalize microbial count (CFU/ml)
  raw-value
)

(define-private (calculate-quality-score (sensor-type (string-ascii 16)) (normalized-value uint) (temperature uint))
  ;; Calculate quality score based on sensor type and environmental factors
  (if (is-eq sensor-type "ph")
    (if (and (>= normalized-value u650) (<= normalized-value u850))
      u100  ;; Perfect pH range
      (if (and (>= normalized-value u600) (<= normalized-value u900))
        u80   ;; Good pH range
        u40)) ;; Poor pH range
    (if (is-eq sensor-type "turbidity")
      (if (<= normalized-value u400)
        u100  ;; Low turbidity is good
        (if (<= normalized-value u1000)
          u60   ;; Moderate turbidity
          u20)) ;; High turbidity is poor
      u75)) ;; Default for microbial
)

(define-private (update-sensor-stats (sensor-id (string-ascii 32)) (reading-value uint) (is-valid bool))
  (let ((current-stats (default-to
                        { total-readings: u0, last-reading-time: u0, average-value: u0,
                          min-value: u99999999, max-value: u0, valid-readings: u0, invalid-readings: u0 }
                        (map-get? sensor-stats { sensor-id: sensor-id }))))
    (map-set sensor-stats
      { sensor-id: sensor-id }
      {
        total-readings: (+ (get total-readings current-stats) u1),
        last-reading-time: stacks-block-height,
        average-value: (/ (+ (* (get average-value current-stats) (get total-readings current-stats)) reading-value)
                          (+ (get total-readings current-stats) u1)),
        min-value: (if (< reading-value (get min-value current-stats)) reading-value (get min-value current-stats)),
        max-value: (if (> reading-value (get max-value current-stats)) reading-value (get max-value current-stats)),
        valid-readings: (if is-valid (+ (get valid-readings current-stats) u1) (get valid-readings current-stats)),
        invalid-readings: (if (not is-valid) (+ (get invalid-readings current-stats) u1) (get invalid-readings current-stats))
      })
    true)
)

;; public functions
(define-public (register-sensor (sensor-id (string-ascii 32)) (sensor-type (string-ascii 16)) 
                                (location (string-ascii 64)) (latitude int) (longitude int))
  (begin
    (asserts! (is-authorized tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-none (map-get? sensors { sensor-id: sensor-id })) ERR_SENSOR_ALREADY_EXISTS)
    (asserts! (or (is-eq sensor-type "ph") (is-eq sensor-type "turbidity") (is-eq sensor-type "microbial")) ERR_INVALID_SENSOR_TYPE)
    (asserts! (and (> (len location) u0) (<= (len location) u64)) ERR_INVALID_LOCATION)
    
    (map-set sensors
      { sensor-id: sensor-id }
      {
        sensor-type: sensor-type,
        location: location,
        latitude: latitude,
        longitude: longitude,
        is-active: true,
        registered-at: stacks-block-height,
        last-maintenance: stacks-block-height,
        calibration-date: stacks-block-height,
        operator: tx-sender
      })
    
    (var-set total-sensors (+ (var-get total-sensors) u1))
    (ok sensor-id)
  )
)

(define-public (submit-reading (sensor-id (string-ascii 32)) (raw-value uint) 
                               (temperature uint) (metadata (string-ascii 256)))
  (let (
    (sensor-info (unwrap! (map-get? sensors { sensor-id: sensor-id }) ERR_SENSOR_NOT_FOUND))
    (sensor-type (get sensor-type sensor-info))
    (reading-timestamp stacks-block-height)
  )
    (asserts! (get is-active sensor-info) ERR_SENSOR_NOT_FOUND)
    (asserts! (< (- stacks-block-height (get last-maintenance sensor-info)) MAX_READING_AGE) ERR_READING_TOO_OLD)
    
    ;; Validate reading based on sensor type
    (asserts! (if (is-eq sensor-type "ph")
                (validate-ph-reading raw-value)
                (if (is-eq sensor-type "turbidity")
                  (validate-turbidity-reading raw-value)
                  (validate-microbial-reading raw-value))) ERR_INVALID_READING)
    
    (let (
      (normalized-value (if (is-eq sensor-type "ph")
                          (normalize-ph-value raw-value)
                          (if (is-eq sensor-type "turbidity")
                            (normalize-turbidity-value raw-value)
                            (normalize-microbial-value raw-value))))
      (quality-score (calculate-quality-score sensor-type normalized-value temperature))
      (validation-status (if (>= quality-score u70) "valid" (if (>= quality-score u40) "suspect" "invalid")))
    )
      
      (map-set readings
        { sensor-id: sensor-id, timestamp: reading-timestamp }
        {
          raw-value: raw-value,
          normalized-value: normalized-value,
          quality-score: quality-score,
          temperature: temperature,
          validation-status: validation-status,
          processed-at: stacks-block-height,
          metadata: metadata
        })
      
      (update-sensor-stats sensor-id normalized-value (is-eq validation-status "valid"))
      (var-set total-readings (+ (var-get total-readings) u1))
      
      (ok {
        reading-id: reading-timestamp,
        normalized-value: normalized-value,
        quality-score: quality-score,
        validation-status: validation-status
      })
    )
  )
)

(define-public (update-sensor-status (sensor-id (string-ascii 32)) (is-active bool))
  (begin
    (asserts! (is-authorized tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-some (map-get? sensors { sensor-id: sensor-id })) ERR_SENSOR_NOT_FOUND)
    
    (map-set sensors
      { sensor-id: sensor-id }
      (merge (unwrap-panic (map-get? sensors { sensor-id: sensor-id }))
             { is-active: is-active }))
    
    (ok is-active)
  )
)

(define-public (perform-maintenance (sensor-id (string-ascii 32)))
  (begin
    (asserts! (is-authorized tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-some (map-get? sensors { sensor-id: sensor-id })) ERR_SENSOR_NOT_FOUND)
    
    (map-set sensors
      { sensor-id: sensor-id }
      (merge (unwrap-panic (map-get? sensors { sensor-id: sensor-id }))
             { last-maintenance: stacks-block-height }))
    
    (ok stacks-block-height)
  )
)

;; read only functions
(define-read-only (get-sensor-info (sensor-id (string-ascii 32)))
  (map-get? sensors { sensor-id: sensor-id })
)

(define-read-only (get-reading (sensor-id (string-ascii 32)) (timestamp uint))
  (map-get? readings { sensor-id: sensor-id, timestamp: timestamp })
)

(define-read-only (get-sensor-stats (sensor-id (string-ascii 32)))
  (map-get? sensor-stats { sensor-id: sensor-id })
)

(define-read-only (get-system-stats)
  {
    total-sensors: (var-get total-sensors),
    total-readings: (var-get total-readings),
    system-status: (var-get system-status)
  }
)
