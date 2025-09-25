;; precious-item-tracker
;; High-value jewelry and gemstone handling monitoring system with chain of custody

;; constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u201))
(define-constant ERR-INVALID-ITEM (err u202))
(define-constant ERR-ITEM-EXISTS (err u203))
(define-constant ERR-INVALID-LOCATION (err u204))
(define-constant ERR-CUSTODY-VIOLATION (err u205))
(define-constant ERR-INVALID-THRESHOLD (err u206))
(define-constant ERR-ALERT-EXISTS (err u207))
(define-constant ERR-INSUFFICIENT-COLLATERAL (err u208))

;; Location status constants
(define-constant LOCATION-SECURE u0)
(define-constant LOCATION-IN-TRANSIT u1)
(define-constant LOCATION-AT-REPAIR u2)
(define-constant LOCATION-COMPROMISED u3)
(define-constant LOCATION-UNKNOWN u4)

;; Alert severity constants
(define-constant ALERT-INFO u1)
(define-constant ALERT-WARNING u2)
(define-constant ALERT-CRITICAL u3)
(define-constant ALERT-EMERGENCY u4)

;; data maps and vars
(define-map tracked-items
    uint ;; item-id
    {
        owner: principal,
        current-custodian: principal,
        item-name: (string-ascii 100),
        category: (string-ascii 50),
        base-value: uint,
        current-value: uint,
        weight-grams: uint,
        security-level: uint,
        insurance-coverage: uint,
        tracking-active: bool,
        creation-timestamp: uint,
        last-updated: uint
    }
)

(define-map location-history
    {item-id: uint, sequence: uint}
    {
        location-type: uint,
        coordinates: (optional (string-ascii 50)),
        facility-name: (string-ascii 100),
        custodian: principal,
        timestamp: uint,
        authorized: bool
    }
)

(define-map security-alerts
    uint ;; alert-id
    {
        item-id: uint,
        alert-type: (string-ascii 50),
        severity: uint,
        description: (string-ascii 200),
        trigger-timestamp: uint,
        resolved: bool
    }
)

(define-map authorized-custodians principal uint) ;; security clearance level
(define-map location-monitors principal bool)

(define-data-var item-counter uint u0)
(define-data-var location-sequence-counter uint u0)
(define-data-var alert-counter uint u0)
(define-data-var base-collateral-rate uint u500) ;; STX per 1000 of item value

;; private functions
(define-private (is-authorized-custodian (custodian principal) (required-level uint))
    (let (
        (custodian-level (default-to u0 (map-get? authorized-custodians custodian)))
    )
        (>= custodian-level required-level)
    )
)

(define-private (is-location-monitor (monitor principal))
    (default-to false (map-get? location-monitors monitor))
)

(define-private (calculate-required-collateral (item-value uint))
    (let (
        (base-collateral (* item-value (var-get base-collateral-rate)))
    )
        (/ base-collateral u1000)
    )
)

(define-private (is-valid-location-type (location-type uint))
    (and (>= location-type u0) (<= location-type u4))
)

(define-private (is-valid-alert-severity (severity uint))
    (and (>= severity u1) (<= severity u4))
)

;; public functions
(define-public (authorize-custodian (custodian principal) (clearance-level uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (asserts! (and (>= clearance-level u1) (<= clearance-level u5)) ERR-INVALID-THRESHOLD)
        (ok (map-set authorized-custodians custodian clearance-level))
    )
)

(define-public (authorize-location-monitor (monitor principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (ok (map-set location-monitors monitor true))
    )
)

(define-public (register-precious-item
    (item-name (string-ascii 100))
    (category (string-ascii 50))
    (base-value uint)
    (weight-grams uint)
    (security-level uint)
    (insurance-coverage uint)
)
    (let (
        (new-item-id (+ (var-get item-counter) u1))
    )
        (asserts! (and (>= security-level u1) (<= security-level u5)) ERR-INVALID-THRESHOLD)
        
        (map-set tracked-items new-item-id {
            owner: tx-sender,
            current-custodian: tx-sender,
            item-name: item-name,
            category: category,
            base-value: base-value,
            current-value: base-value,
            weight-grams: weight-grams,
            security-level: security-level,
            insurance-coverage: insurance-coverage,
            tracking-active: true,
            creation-timestamp: stacks-block-height,
            last-updated: stacks-block-height
        })
        
        (var-set item-counter new-item-id)
        (ok new-item-id)
    )
)

(define-public (update-location
    (item-id uint)
    (location-type uint)
    (coordinates (optional (string-ascii 50)))
    (facility-name (string-ascii 100))
)
    (let (
        (item-data (unwrap! (map-get? tracked-items item-id) ERR-INVALID-ITEM))
        (new-sequence (+ (var-get location-sequence-counter) u1))
    )
        (asserts! (or (is-eq tx-sender (get current-custodian item-data))
                     (is-location-monitor tx-sender)) ERR-NOT-AUTHORIZED)
        (asserts! (is-valid-location-type location-type) ERR-INVALID-LOCATION)
        (asserts! (get tracking-active item-data) ERR-INVALID-ITEM)
        
        (map-set location-history {item-id: item-id, sequence: new-sequence} {
            location-type: location-type,
            coordinates: coordinates,
            facility-name: facility-name,
            custodian: tx-sender,
            timestamp: stacks-block-height,
            authorized: (is-authorized-custodian tx-sender u1)
        })
        
        (var-set location-sequence-counter new-sequence)
        (ok new-sequence)
    )
)

(define-public (trigger-security-alert
    (item-id uint)
    (alert-type (string-ascii 50))
    (severity uint)
    (description (string-ascii 200))
)
    (let (
        (item-data (unwrap! (map-get? tracked-items item-id) ERR-INVALID-ITEM))
        (new-alert-id (+ (var-get alert-counter) u1))
    )
        (asserts! (or (is-eq tx-sender (get owner item-data))
                     (is-eq tx-sender (get current-custodian item-data))
                     (is-location-monitor tx-sender)
                     (is-eq tx-sender CONTRACT-OWNER)) ERR-NOT-AUTHORIZED)
        (asserts! (is-valid-alert-severity severity) ERR-INVALID-THRESHOLD)
        
        (map-set security-alerts new-alert-id {
            item-id: item-id,
            alert-type: alert-type,
            severity: severity,
            description: description,
            trigger-timestamp: stacks-block-height,
            resolved: false
        })
        
        (var-set alert-counter new-alert-id)
        (ok new-alert-id)
    )
)

(define-public (resolve-security-alert (alert-id uint))
    (let (
        (alert-data (unwrap! (map-get? security-alerts alert-id) ERR-INVALID-ITEM))
    )
        (asserts! (or (is-location-monitor tx-sender)
                     (is-eq tx-sender CONTRACT-OWNER)) ERR-NOT-AUTHORIZED)
        (asserts! (not (get resolved alert-data)) ERR-INVALID-ITEM)
        
        (map-set security-alerts alert-id 
            (merge alert-data {
                resolved: true
            })
        )
        (ok true)
    )
)

(define-public (transfer-custody (item-id uint) (new-custodian principal))
    (let (
        (item-data (unwrap! (map-get? tracked-items item-id) ERR-INVALID-ITEM))
    )
        (asserts! (is-eq tx-sender (get current-custodian item-data)) ERR-NOT-AUTHORIZED)
        (asserts! (is-authorized-custodian new-custodian u1) ERR-NOT-AUTHORIZED)
        
        (map-set tracked-items item-id 
            (merge item-data {
                current-custodian: new-custodian,
                last-updated: stacks-block-height
            })
        )
        (ok true)
    )
)

(define-public (update-item-value (item-id uint) (new-value uint))
    (let (
        (item-data (unwrap! (map-get? tracked-items item-id) ERR-INVALID-ITEM))
    )
        (asserts! (or (is-eq tx-sender (get owner item-data))
                     (is-authorized-custodian tx-sender u3)) ERR-NOT-AUTHORIZED)
        
        (map-set tracked-items item-id 
            (merge item-data {
                current-value: new-value,
                last-updated: stacks-block-height
            })
        )
        (ok true)
    )
)

;; read-only functions
(define-read-only (get-item-details (item-id uint))
    (map-get? tracked-items item-id)
)

(define-read-only (get-location-history (item-id uint) (sequence uint))
    (map-get? location-history {item-id: item-id, sequence: sequence})
)

(define-read-only (get-security-alert (alert-id uint))
    (map-get? security-alerts alert-id)
)

(define-read-only (is-custodian-authorized (custodian principal) (required-level uint))
    (is-authorized-custodian custodian required-level)
)

(define-read-only (get-required-collateral (item-value uint))
    (calculate-required-collateral item-value)
)

(define-read-only (get-item-counter)
    (var-get item-counter)
)

(define-read-only (get-alert-counter)
    (var-get alert-counter)
)
