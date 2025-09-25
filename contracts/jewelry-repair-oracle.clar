;; jewelry-repair-oracle
;; Real-time monitoring and tracking of jewelry repair processes with condition assessment

;; constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u101))
(define-constant ERR-INVALID-SESSION (err u102))
(define-constant ERR-SESSION-EXISTS (err u103))
(define-constant ERR-INVALID-STATUS (err u104))
(define-constant ERR-SESSION-COMPLETED (err u105))
(define-constant ERR-INVALID-ITEM-ID (err u106))
(define-constant ERR-INSUFFICIENT-PAYMENT (err u107))

;; Session status constants
(define-constant STATUS-PENDING u0)
(define-constant STATUS-IN-PROGRESS u1)
(define-constant STATUS-QUALITY-CHECK u2)
(define-constant STATUS-COMPLETED u3)
(define-constant STATUS-DAMAGED u4)
(define-constant STATUS-CANCELLED u5)

;; Item condition constants
(define-constant CONDITION-EXCELLENT u5)
(define-constant CONDITION-GOOD u4)
(define-constant CONDITION-FAIR u3)
(define-constant CONDITION-POOR u2)
(define-constant CONDITION-DAMAGED u1)

;; data maps and vars
(define-map repair-sessions 
    uint ;; session-id
    {
        customer: principal,
        repairer: principal,
        item-id: uint,
        item-type: (string-ascii 50),
        initial-condition: uint,
        current-condition: uint,
        repair-type: (string-ascii 100),
        estimated-value: uint,
        session-status: uint,
        start-block: uint,
        completion-block: (optional uint),
        insurance-premium: uint,
        total-cost: uint,
        quality-checkpoints: (list 10 uint),
        incident-reports: (list 5 uint),
        verification-hash: (buff 32)
    }
)

(define-map item-details
    uint ;; item-id
    {
        owner: principal,
        item-name: (string-ascii 100),
        material-type: (string-ascii 50),
        weight-grams: uint,
        gemstone-count: uint,
        appraisal-value: uint,
        certification-hash: (buff 32),
        creation-block: uint,
        last-updated: uint
    }
)

(define-map authorized-repairers principal bool)
(define-map quality-inspectors principal bool)
(define-map incident-logs
    uint ;; incident-id
    {
        session-id: uint,
        incident-type: (string-ascii 50),
        severity: uint,
        description: (string-ascii 200),
        reported-by: principal,
        reported-at: uint,
        resolved: bool
    }
)

(define-data-var session-counter uint u0)
(define-data-var item-counter uint u0)
(define-data-var incident-counter uint u0)
(define-data-var base-insurance-rate uint u100) ;; per 1000 STX of value
(define-data-var minimum-premium uint u50) ;; minimum STX

;; private functions
(define-private (is-authorized-repairer (repairer principal))
    (default-to false (map-get? authorized-repairers repairer))
)

(define-private (is-quality-inspector (inspector principal))
    (default-to false (map-get? quality-inspectors inspector))
)

(define-private (calculate-insurance-premium (estimated-value uint))
    (let (
        (base-premium (* estimated-value (var-get base-insurance-rate)))
        (calculated-premium (/ base-premium u1000))
    )
        (if (>= calculated-premium (var-get minimum-premium))
            calculated-premium
            (var-get minimum-premium)
        )
    )
)

(define-private (is-valid-condition (condition uint))
    (and (>= condition u1) (<= condition u5))
)

(define-private (is-valid-status (status uint))
    (and (>= status u0) (<= status u5))
)

(define-private (generate-verification-hash (session-id uint) (customer principal) (item-id uint))
    (keccak256 (concat 
        (unwrap-panic (to-consensus-buff? session-id))
        (concat 
            (unwrap-panic (to-consensus-buff? customer))
            (unwrap-panic (to-consensus-buff? item-id))
        )
    ))
)

;; public functions
(define-public (authorize-repairer (repairer principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (ok (map-set authorized-repairers repairer true))
    )
)

(define-public (revoke-repairer (repairer principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (ok (map-set authorized-repairers repairer false))
    )
)

(define-public (authorize-inspector (inspector principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (ok (map-set quality-inspectors inspector true))
    )
)

(define-public (register-item 
    (item-name (string-ascii 100))
    (material-type (string-ascii 50))
    (weight-grams uint)
    (gemstone-count uint)
    (appraisal-value uint)
    (certification-hash (buff 32))
)
    (let (
        (new-item-id (+ (var-get item-counter) u1))
    )
        (map-set item-details new-item-id {
            owner: tx-sender,
            item-name: item-name,
            material-type: material-type,
            weight-grams: weight-grams,
            gemstone-count: gemstone-count,
            appraisal-value: appraisal-value,
            certification-hash: certification-hash,
            creation-block: stacks-block-height,
            last-updated: stacks-block-height
        })
        (var-set item-counter new-item-id)
        (ok new-item-id)
    )
)

(define-public (register-repair-session
    (customer principal)
    (item-id uint)
    (repair-type (string-ascii 100))
    (estimated-value uint)
    (initial-condition uint)
)
    (let (
        (new-session-id (+ (var-get session-counter) u1))
        (insurance-premium (calculate-insurance-premium estimated-value))
        (verification-hash (generate-verification-hash new-session-id customer item-id))
        (item-data (unwrap! (map-get? item-details item-id) ERR-INVALID-ITEM-ID))
    )
        (asserts! (is-authorized-repairer tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (is-valid-condition initial-condition) ERR-INVALID-STATUS)
        (asserts! (is-eq (get owner item-data) customer) ERR-NOT-AUTHORIZED)
        
        ;; Collect insurance premium from customer
        (try! (stx-transfer? insurance-premium customer (as-contract tx-sender)))
        
        (map-set repair-sessions new-session-id {
            customer: customer,
            repairer: tx-sender,
            item-id: item-id,
            item-type: (get material-type item-data),
            initial-condition: initial-condition,
            current-condition: initial-condition,
            repair-type: repair-type,
            estimated-value: estimated-value,
            session-status: STATUS-PENDING,
            start-block: stacks-block-height,
            completion-block: none,
            insurance-premium: insurance-premium,
            total-cost: u0,
            quality-checkpoints: (list),
            incident-reports: (list),
            verification-hash: verification-hash
        })
        
        (var-set session-counter new-session-id)
        (ok new-session-id)
    )
)

(define-public (update-session-status (session-id uint) (new-status uint))
    (let (
        (session-data (unwrap! (map-get? repair-sessions session-id) ERR-INVALID-SESSION))
    )
        (asserts! (is-eq tx-sender (get repairer session-data)) ERR-NOT-AUTHORIZED)
        (asserts! (is-valid-status new-status) ERR-INVALID-STATUS)
        (asserts! (< (get session-status session-data) STATUS-COMPLETED) ERR-SESSION-COMPLETED)
        
        (map-set repair-sessions session-id 
            (merge session-data {
                session-status: new-status,
                completion-block: (if (is-eq new-status STATUS-COMPLETED) 
                                    (some stacks-block-height) 
                                    (get completion-block session-data))
            })
        )
        (ok true)
    )
)

(define-public (update-item-condition (session-id uint) (new-condition uint))
    (let (
        (session-data (unwrap! (map-get? repair-sessions session-id) ERR-INVALID-SESSION))
    )
        (asserts! (or (is-eq tx-sender (get repairer session-data)) 
                     (is-quality-inspector tx-sender)) ERR-NOT-AUTHORIZED)
        (asserts! (is-valid-condition new-condition) ERR-INVALID-STATUS)
        (asserts! (< (get session-status session-data) STATUS-COMPLETED) ERR-SESSION-COMPLETED)
        
        (map-set repair-sessions session-id 
            (merge session-data { current-condition: new-condition })
        )
        (ok true)
    )
)

(define-public (add-quality-checkpoint (session-id uint) (checkpoint-score uint))
    (let (
        (session-data (unwrap! (map-get? repair-sessions session-id) ERR-INVALID-SESSION))
        (current-checkpoints (get quality-checkpoints session-data))
    )
        (asserts! (is-quality-inspector tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (and (>= checkpoint-score u1) (<= checkpoint-score u10)) ERR-INVALID-STATUS)
        (asserts! (< (get session-status session-data) STATUS-COMPLETED) ERR-SESSION-COMPLETED)
        
        (map-set repair-sessions session-id 
            (merge session-data {
                quality-checkpoints: (unwrap-panic (as-max-len? 
                                                   (append current-checkpoints checkpoint-score) 
                                                   u10))
            })
        )
        (ok true)
    )
)

(define-public (report-incident 
    (session-id uint)
    (incident-type (string-ascii 50))
    (severity uint)
    (description (string-ascii 200))
)
    (let (
        (session-data (unwrap! (map-get? repair-sessions session-id) ERR-INVALID-SESSION))
        (new-incident-id (+ (var-get incident-counter) u1))
        (current-incidents (get incident-reports session-data))
    )
        (asserts! (or (is-eq tx-sender (get repairer session-data))
                     (is-eq tx-sender (get customer session-data))
                     (is-quality-inspector tx-sender)) ERR-NOT-AUTHORIZED)
        (asserts! (and (>= severity u1) (<= severity u5)) ERR-INVALID-STATUS)
        
        (map-set incident-logs new-incident-id {
            session-id: session-id,
            incident-type: incident-type,
            severity: severity,
            description: description,
            reported-by: tx-sender,
            reported-at: stacks-block-height,
            resolved: false
        })
        
        (map-set repair-sessions session-id 
            (merge session-data {
                incident-reports: (unwrap-panic (as-max-len? 
                                               (append current-incidents new-incident-id) 
                                               u5))
            })
        )
        
        (var-set incident-counter new-incident-id)
        (ok new-incident-id)
    )
)

(define-public (verify-completion (session-id uint) (final-cost uint))
    (let (
        (session-data (unwrap! (map-get? repair-sessions session-id) ERR-INVALID-SESSION))
    )
        (asserts! (is-quality-inspector tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get session-status session-data) STATUS-QUALITY-CHECK) ERR-INVALID-STATUS)
        
        (map-set repair-sessions session-id 
            (merge session-data {
                session-status: STATUS-COMPLETED,
                total-cost: final-cost,
                completion-block: (some stacks-block-height)
            })
        )
        (ok true)
    )
)

;; read-only functions
(define-read-only (get-session-details (session-id uint))
    (map-get? repair-sessions session-id)
)

(define-read-only (get-item-details (item-id uint))
    (map-get? item-details item-id)
)

(define-read-only (get-incident-details (incident-id uint))
    (map-get? incident-logs incident-id)
)

(define-read-only (is-repairer-authorized (repairer principal))
    (is-authorized-repairer repairer)
)

(define-read-only (is-inspector-authorized (inspector principal))
    (is-quality-inspector inspector)
)

(define-read-only (get-session-counter)
    (var-get session-counter)
)

(define-read-only (get-item-counter)
    (var-get item-counter)
)

(define-read-only (calculate-premium (estimated-value uint))
    (calculate-insurance-premium estimated-value)
)
