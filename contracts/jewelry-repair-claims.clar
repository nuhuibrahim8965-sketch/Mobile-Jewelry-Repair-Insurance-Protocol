;; jewelry-repair-claims
;; Automated compensation system for jewelry damage and stone loss incidents

;; constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u301))
(define-constant ERR-INVALID-CLAIM (err u302))
(define-constant ERR-CLAIM-EXISTS (err u303))
(define-constant ERR-INSUFFICIENT-FUNDS (err u304))
(define-constant ERR-CLAIM-REJECTED (err u305))
(define-constant ERR-ALREADY-PROCESSED (err u306))
(define-constant ERR-INVALID-EVIDENCE (err u307))
(define-constant ERR-DISPUTE-ACTIVE (err u308))
(define-constant ERR-PAYOUT-FAILED (err u309))

;; Claim status constants
(define-constant STATUS-SUBMITTED u0)
(define-constant STATUS-UNDER-REVIEW u1)
(define-constant STATUS-APPROVED u2)
(define-constant STATUS-REJECTED u3)
(define-constant STATUS-PAID u4)
(define-constant STATUS-DISPUTED u5)
(define-constant STATUS-CANCELLED u6)

;; Damage type constants
(define-constant DAMAGE-MINOR u1)
(define-constant DAMAGE-MODERATE u2)
(define-constant DAMAGE-SEVERE u3)
(define-constant DAMAGE-TOTAL-LOSS u4)
(define-constant DAMAGE-STONE-LOSS u5)
(define-constant DAMAGE-THEFT u6)

;; data maps and vars
(define-map insurance-claims
    uint ;; claim-id
    {
        claimant: principal,
        repairer: principal,
        session-id: uint,
        item-id: uint,
        damage-type: uint,
        incident-description: (string-ascii 500),
        estimated-loss-value: uint,
        claim-amount: uint,
        status: uint,
        submission-timestamp: uint,
        reviewer: (optional principal),
        final-payout: uint
    }
)

(define-map claim-evidence
    {claim-id: uint, evidence-id: uint}
    {
        evidence-type: uint,
        evidence-hash: (buff 32),
        description: (string-ascii 200),
        submitted-by: principal,
        submission-timestamp: uint,
        verified: bool
    }
)

(define-map authorized-reviewers principal uint) ;; review level
(define-map insurance-pool principal uint) ;; contributor and amount
(define-map coverage-limits
    uint ;; coverage-tier
    {
        max-claim-amount: uint,
        deductible: uint,
        coverage-types: (list 10 uint)
    }
)

(define-data-var claim-counter uint u0)
(define-data-var evidence-counter uint u0)
(define-data-var total-pool-funds uint u0)
(define-data-var total-paid-claims uint u0)
(define-data-var claim-processing-fee uint u25) ;; STX

;; private functions
(define-private (is-authorized-reviewer (reviewer principal) (required-level uint))
    (let (
        (reviewer-level (default-to u0 (map-get? authorized-reviewers reviewer)))
    )
        (>= reviewer-level required-level)
    )
)

(define-private (calculate-claim-amount (estimated-loss uint) (damage-type uint) (coverage-tier uint))
    (let (
        (coverage-data (default-to {max-claim-amount: u10000, deductible: u100, coverage-types: (list)} 
                                   (map-get? coverage-limits coverage-tier)))
        (max-claim (get max-claim-amount coverage-data))
        (deductible (get deductible coverage-data))
        (base-amount (if (> estimated-loss deductible) 
                        (- estimated-loss deductible) 
                        u0))
        (damage-multiplier (if (is-eq damage-type DAMAGE-MINOR) u50
                           (if (is-eq damage-type DAMAGE-MODERATE) u75
                           (if (is-eq damage-type DAMAGE-SEVERE) u90
                           (if (is-eq damage-type DAMAGE-TOTAL-LOSS) u100
                           (if (is-eq damage-type DAMAGE-STONE-LOSS) u95
                           (if (is-eq damage-type DAMAGE-THEFT) u100
                           u50)))))))
        (calculated-amount (/ (* base-amount damage-multiplier) u100))
    )
        (if (<= calculated-amount max-claim)
            calculated-amount
            max-claim
        )
    )
)

(define-private (is-valid-damage-type (damage-type uint))
    (and (>= damage-type u1) (<= damage-type u6))
)

(define-private (is-valid-status (status uint))
    (and (>= status u0) (<= status u6))
)

;; public functions
(define-public (authorize-reviewer (reviewer principal) (review-level uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (asserts! (and (>= review-level u1) (<= review-level u5)) ERR-INVALID-CLAIM)
        (ok (map-set authorized-reviewers reviewer review-level))
    )
)

(define-public (contribute-to-pool (amount uint))
    (let (
        (current-contribution (default-to u0 (map-get? insurance-pool tx-sender)))
    )
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        
        (map-set insurance-pool tx-sender (+ current-contribution amount))
        (var-set total-pool-funds (+ (var-get total-pool-funds) amount))
        (ok true)
    )
)

(define-public (set-coverage-limits
    (tier uint)
    (max-claim-amount uint)
    (deductible uint)
    (coverage-types (list 10 uint))
)
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        
        (map-set coverage-limits tier {
            max-claim-amount: max-claim-amount,
            deductible: deductible,
            coverage-types: coverage-types
        })
        (ok true)
    )
)

(define-public (submit-claim
    (repairer principal)
    (session-id uint)
    (item-id uint)
    (damage-type uint)
    (incident-description (string-ascii 500))
    (estimated-loss-value uint)
    (coverage-tier uint)
)
    (let (
        (new-claim-id (+ (var-get claim-counter) u1))
        (calculated-claim-amount (calculate-claim-amount estimated-loss-value damage-type coverage-tier))
    )
        (asserts! (is-valid-damage-type damage-type) ERR-INVALID-CLAIM)
        (asserts! (> estimated-loss-value u0) ERR-INVALID-CLAIM)
        
        ;; Collect processing fee
        (try! (stx-transfer? (var-get claim-processing-fee) tx-sender (as-contract tx-sender)))
        
        (map-set insurance-claims new-claim-id {
            claimant: tx-sender,
            repairer: repairer,
            session-id: session-id,
            item-id: item-id,
            damage-type: damage-type,
            incident-description: incident-description,
            estimated-loss-value: estimated-loss-value,
            claim-amount: calculated-claim-amount,
            status: STATUS-SUBMITTED,
            submission-timestamp: stacks-block-height,
            reviewer: none,
            final-payout: u0
        })
        
        (var-set claim-counter new-claim-id)
        (ok new-claim-id)
    )
)

(define-public (submit-evidence
    (claim-id uint)
    (evidence-type uint)
    (evidence-hash (buff 32))
    (description (string-ascii 200))
)
    (let (
        (claim-data (unwrap! (map-get? insurance-claims claim-id) ERR-INVALID-CLAIM))
        (new-evidence-id (+ (var-get evidence-counter) u1))
    )
        (asserts! (or (is-eq tx-sender (get claimant claim-data))
                     (is-eq tx-sender (get repairer claim-data))) ERR-NOT-AUTHORIZED)
        (asserts! (< (get status claim-data) STATUS-APPROVED) ERR-ALREADY-PROCESSED)
        
        (map-set claim-evidence {claim-id: claim-id, evidence-id: new-evidence-id} {
            evidence-type: evidence-type,
            evidence-hash: evidence-hash,
            description: description,
            submitted-by: tx-sender,
            submission-timestamp: stacks-block-height,
            verified: false
        })
        
        (var-set evidence-counter new-evidence-id)
        (ok new-evidence-id)
    )
)

(define-public (review-claim (claim-id uint) (decision uint))
    (let (
        (claim-data (unwrap! (map-get? insurance-claims claim-id) ERR-INVALID-CLAIM))
    )
        (asserts! (is-authorized-reviewer tx-sender u3) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status claim-data) STATUS-SUBMITTED) ERR-ALREADY-PROCESSED)
        (asserts! (or (is-eq decision STATUS-APPROVED) 
                     (is-eq decision STATUS-REJECTED) 
                     (is-eq decision STATUS-UNDER-REVIEW)) ERR-INVALID-CLAIM)
        
        (map-set insurance-claims claim-id 
            (merge claim-data {
                status: decision,
                reviewer: (some tx-sender)
            })
        )
        (ok true)
    )
)

(define-public (process-payout (claim-id uint))
    (let (
        (claim-data (unwrap! (map-get? insurance-claims claim-id) ERR-INVALID-CLAIM))
        (payout-amount (get claim-amount claim-data))
    )
        (asserts! (is-authorized-reviewer tx-sender u4) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status claim-data) STATUS-APPROVED) ERR-CLAIM-REJECTED)
        (asserts! (<= payout-amount (var-get total-pool-funds)) ERR-INSUFFICIENT-FUNDS)
        
        ;; Process payout
        (try! (as-contract (stx-transfer? payout-amount tx-sender (get claimant claim-data))))
        
        ;; Update claim status and tracking
        (map-set insurance-claims claim-id 
            (merge claim-data {
                status: STATUS-PAID,
                final-payout: payout-amount
            })
        )
        
        ;; Update pool funds and statistics
        (var-set total-pool-funds (- (var-get total-pool-funds) payout-amount))
        (var-set total-paid-claims (+ (var-get total-paid-claims) payout-amount))
        
        (ok payout-amount)
    )
)

(define-public (cancel-claim (claim-id uint))
    (let (
        (claim-data (unwrap! (map-get? insurance-claims claim-id) ERR-INVALID-CLAIM))
    )
        (asserts! (is-eq tx-sender (get claimant claim-data)) ERR-NOT-AUTHORIZED)
        (asserts! (< (get status claim-data) STATUS-APPROVED) ERR-ALREADY-PROCESSED)
        
        (map-set insurance-claims claim-id 
            (merge claim-data {
                status: STATUS-CANCELLED
            })
        )
        (ok true)
    )
)

;; read-only functions
(define-read-only (get-claim-details (claim-id uint))
    (map-get? insurance-claims claim-id)
)

(define-read-only (get-evidence-details (claim-id uint) (evidence-id uint))
    (map-get? claim-evidence {claim-id: claim-id, evidence-id: evidence-id})
)

(define-read-only (get-coverage-limits (tier uint))
    (map-get? coverage-limits tier)
)

(define-read-only (is-reviewer-authorized (reviewer principal) (required-level uint))
    (is-authorized-reviewer reviewer required-level)
)

(define-read-only (get-pool-balance)
    (var-get total-pool-funds)
)

(define-read-only (get-total-paid-claims)
    (var-get total-paid-claims)
)

(define-read-only (get-claim-counter)
    (var-get claim-counter)
)

(define-read-only (calculate-payout (estimated-loss uint) (damage-type uint) (coverage-tier uint))
    (calculate-claim-amount estimated-loss damage-type coverage-tier)
)
