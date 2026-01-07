;; MindAid - Blockchain Mental Health Support Fund
;; A decentralized system for verified funding and support for mental health therapy services

;; Constants for system configuration
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_PROVIDER (err u101))
(define-constant ERR_INSUFFICIENT_FUNDS (err u102))
(define-constant ERR_INVALID_REQUEST (err u103))
(define-constant ERR_ALREADY_EXISTS (err u104))
(define-constant ERR_NOT_FOUND (err u105))
(define-constant ERR_SESSION_COMPLETE (err u106))
(define-constant ERR_INVALID_AMOUNT (err u107))
(define-constant ERR_INVALID_STATUS (err u108))

;; Minimum funding amount in microSTX
(define-constant MIN_FUNDING_AMOUNT u100000)
(define-constant MAX_SESSIONS_PER_REQUEST u10)
(define-constant PROVIDER_DEPOSIT_AMOUNT u500000)

;; Data Variables
(define-data-var total-fund-balance uint u0)
(define-data-var next-provider-id uint u1)
(define-data-var next-request-id uint u1)
(define-data-var next-session-id uint u1)
(define-data-var contract-paused bool false)

;; Provider status enumeration
(define-constant PROVIDER_STATUS_PENDING u0)
(define-constant PROVIDER_STATUS_VERIFIED u1)
(define-constant PROVIDER_STATUS_SUSPENDED u2)

;; Request status enumeration  
(define-constant REQUEST_STATUS_OPEN u0)
(define-constant REQUEST_STATUS_MATCHED u1)
(define-constant REQUEST_STATUS_IN_PROGRESS u2)
(define-constant REQUEST_STATUS_COMPLETED u3)
(define-constant REQUEST_STATUS_CANCELLED u4)

;; Session status enumeration
(define-constant SESSION_STATUS_SCHEDULED u0)
(define-constant SESSION_STATUS_COMPLETED u1)
(define-constant SESSION_STATUS_CANCELLED u2)

;; Data Maps for core system entities
(define-map providers 
    { provider-id: uint }
    {
        owner: principal,
        name: (string-ascii 100),
        specialty: (string-ascii 50),
        license-number: (string-ascii 50),
        hourly-rate: uint,
        status: uint,
        total-sessions: uint,
        rating-sum: uint,
        rating-count: uint,
        created-at: uint,
        deposit-amount: uint
    }
)

(define-map support-requests
    { request-id: uint }
    {
        requester: principal,
        urgency-level: uint,
        session-count: uint,
        max-hourly-rate: uint,
        preferred-specialty: (string-ascii 50),
        status: uint,
        matched-provider-id: (optional uint),
        total-allocated: uint,
        created-at: uint,
        description-hash: (buff 32)
    }
)

(define-map therapy-sessions
    { session-id: uint }
    {
        request-id: uint,
        provider-id: uint,
        scheduled-time: uint,
        duration-minutes: uint,
        session-cost: uint,
        status: uint,
        completion-notes-hash: (optional (buff 32)),
        rating: (optional uint),
        created-at: uint
    }
)

(define-map funding-contributions
    { contributor: principal }
    {
        total-contributed: uint,
        contribution-count: uint,
        last-contribution: uint
    }
)

(define-map provider-lookup 
    { owner: principal }
    { provider-id: uint }
)

;; Private Helper Functions

;; Calculate average rating for a provider
(define-private (calculate-provider-rating (provider-id uint))
    (let ((provider-data (unwrap! (map-get? providers { provider-id: provider-id }) u0)))
        (if (> (get rating-count provider-data) u0)
            (/ (get rating-sum provider-data) (get rating-count provider-data))
            u0
        )
    )
)

;; Validate provider exists and is verified
(define-private (is-verified-provider (provider-id uint))
    (match (map-get? providers { provider-id: provider-id })
        provider-data (is-eq (get status provider-data) PROVIDER_STATUS_VERIFIED)
        false
    )
)

;; Calculate funding allocation for a request
(define-private (calculate-funding-allocation (session-count uint) (hourly-rate uint) (duration uint))
    (* (* session-count hourly-rate) duration)
)

;; Validate session parameters
(define-private (validate-session-params (duration uint) (cost uint))
    (and 
        (>= duration u30) ;; Minimum 30 minutes
        (<= duration u180) ;; Maximum 3 hours
        (> cost u0)
    )
)

;; Public Functions for Fund Management

;; Contribute funds to the mental health support pool
(define-public (contribute-to-fund (amount uint))
    (begin
        (asserts! (not (var-get contract-paused)) ERR_UNAUTHORIZED)
        (asserts! (>= amount MIN_FUNDING_AMOUNT) ERR_INVALID_AMOUNT)
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        (var-set total-fund-balance (+ (var-get total-fund-balance) amount))
        (match (map-get? funding-contributions { contributor: tx-sender })
            existing-contribution
                (map-set funding-contributions 
                    { contributor: tx-sender }
                    {
                        total-contributed: (+ (get total-contributed existing-contribution) amount),
                        contribution-count: (+ (get contribution-count existing-contribution) u1),
                        last-contribution: burn-block-height
                    }
                )
                (map-insert funding-contributions
                    { contributor: tx-sender }
                    {
                        total-contributed: amount,
                        contribution-count: u1,
                        last-contribution: burn-block-height
                    }
                )
        )
        (print { event: "fund-contribution", contributor: tx-sender, amount: amount, total-balance: (var-get total-fund-balance) })
        (ok amount)
    )
)

;; Register as a mental health therapy provider
(define-public (register-provider (name (string-ascii 100)) (specialty (string-ascii 50)) 
                                 (license-number (string-ascii 50)) (hourly-rate uint))
    (let ((provider-id (var-get next-provider-id)))
        (asserts! (not (var-get contract-paused)) ERR_UNAUTHORIZED)
        (asserts! (is-none (map-get? provider-lookup { owner: tx-sender })) ERR_ALREADY_EXISTS)
        (asserts! (> hourly-rate u0) ERR_INVALID_AMOUNT)
        (asserts! (>= (len name) u3) ERR_INVALID_PROVIDER)
        (try! (stx-transfer? PROVIDER_DEPOSIT_AMOUNT tx-sender (as-contract tx-sender)))
        (map-insert providers
            { provider-id: provider-id }
            {
                owner: tx-sender,
                name: name,
                specialty: specialty,
                license-number: license-number,
                hourly-rate: hourly-rate,
                status: PROVIDER_STATUS_PENDING,
                total-sessions: u0,
                rating-sum: u0,
                rating-count: u0,
                created-at: burn-block-height,
                deposit-amount: PROVIDER_DEPOSIT_AMOUNT
            }
        )
        (map-insert provider-lookup { owner: tx-sender } { provider-id: provider-id })
        (var-set next-provider-id (+ provider-id u1))
        (print { event: "provider-registered", provider-id: provider-id, owner: tx-sender, name: name })
        (ok provider-id)
    )
)

;; Verify a provider (admin only)
(define-public (verify-provider (provider-id uint))
    (let ((provider-data (unwrap! (map-get? providers { provider-id: provider-id }) ERR_NOT_FOUND)))
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (is-eq (get status provider-data) PROVIDER_STATUS_PENDING) ERR_INVALID_STATUS)
        (map-set providers
            { provider-id: provider-id }
            (merge provider-data { status: PROVIDER_STATUS_VERIFIED })
        )
        (print { event: "provider-verified", provider-id: provider-id })
        (ok true)
    )
)

;; Submit a support request for mental health therapy
(define-public (submit-support-request (urgency-level uint) (session-count uint) (max-hourly-rate uint)
                                      (preferred-specialty (string-ascii 50)) (description-hash (buff 32)))
    (let ((request-id (var-get next-request-id)))
        (asserts! (not (var-get contract-paused)) ERR_UNAUTHORIZED)
        (asserts! (<= urgency-level u3) ERR_INVALID_REQUEST)
        (asserts! (and (> session-count u0) (<= session-count MAX_SESSIONS_PER_REQUEST)) ERR_INVALID_REQUEST)
        (asserts! (> max-hourly-rate u0) ERR_INVALID_AMOUNT)
        (map-insert support-requests
            { request-id: request-id }
            {
                requester: tx-sender,
                urgency-level: urgency-level,
                session-count: session-count,
                max-hourly-rate: max-hourly-rate,
                preferred-specialty: preferred-specialty,
                status: REQUEST_STATUS_OPEN,
                matched-provider-id: none,
                total-allocated: u0,
                created-at: burn-block-height,
                description-hash: description-hash
            }
        )
        (var-set next-request-id (+ request-id u1))
        (print { event: "support-request-submitted", request-id: request-id, requester: tx-sender, urgency: urgency-level })
        (ok request-id)
    )
)

;; Match a provider with a support request
(define-public (match-request-with-provider (request-id uint) (provider-id uint))
    (let ((request-data (unwrap! (map-get? support-requests { request-id: request-id }) ERR_NOT_FOUND))
          (provider-data (unwrap! (map-get? providers { provider-id: provider-id }) ERR_NOT_FOUND))
          (funding-needed (calculate-funding-allocation (get session-count request-data) 
                                                        (get hourly-rate provider-data) u60)))
        (asserts! (is-verified-provider provider-id) ERR_INVALID_PROVIDER)
        (asserts! (is-eq (get status request-data) REQUEST_STATUS_OPEN) ERR_INVALID_STATUS)
        (asserts! (<= (get hourly-rate provider-data) (get max-hourly-rate request-data)) ERR_INVALID_AMOUNT)
        (asserts! (>= (var-get total-fund-balance) funding-needed) ERR_INSUFFICIENT_FUNDS)
        (map-set support-requests
            { request-id: request-id }
            (merge request-data 
                {
                    status: REQUEST_STATUS_MATCHED,
                    matched-provider-id: (some provider-id),
                    total-allocated: funding-needed
                }
            )
        )
        (var-set total-fund-balance (- (var-get total-fund-balance) funding-needed))
        (print { event: "request-matched", request-id: request-id, provider-id: provider-id, allocated: funding-needed })
        (ok true)
    )
)

;; Schedule a therapy session
(define-public (schedule-session (request-id uint) (scheduled-time uint) (duration-minutes uint))
    (let ((request-data (unwrap! (map-get? support-requests { request-id: request-id }) ERR_NOT_FOUND))
          (provider-id (unwrap! (get matched-provider-id request-data) ERR_INVALID_REQUEST))
          (provider-data (unwrap! (map-get? providers { provider-id: provider-id }) ERR_NOT_FOUND))
          (session-id (var-get next-session-id))
          (session-cost (* (get hourly-rate provider-data) (/ duration-minutes u60))))
        (asserts! (is-eq (get status request-data) REQUEST_STATUS_MATCHED) ERR_INVALID_STATUS)
        (asserts! (validate-session-params duration-minutes session-cost) ERR_INVALID_REQUEST)
        (asserts! (>= scheduled-time (+ burn-block-height u1)) ERR_INVALID_REQUEST)
        (map-insert therapy-sessions
            { session-id: session-id }
            {
                request-id: request-id,
                provider-id: provider-id,
                scheduled-time: scheduled-time,
                duration-minutes: duration-minutes,
                session-cost: session-cost,
                status: SESSION_STATUS_SCHEDULED,
                completion-notes-hash: none,
                rating: none,
                created-at: burn-block-height
            }
        )
        (var-set next-session-id (+ session-id u1))
        (print { event: "session-scheduled", session-id: session-id, request-id: request-id, provider-id: provider-id })
        (ok session-id)
    )
)

;; Complete a therapy session
(define-public (complete-session (session-id uint) (completion-notes-hash (buff 32)) (rating uint))
    (let ((session-data (unwrap! (map-get? therapy-sessions { session-id: session-id }) ERR_NOT_FOUND))
          (provider-data (unwrap! (map-get? providers { provider-id: (get provider-id session-data) }) ERR_NOT_FOUND)))
        (asserts! (is-eq (get status session-data) SESSION_STATUS_SCHEDULED) ERR_INVALID_STATUS)
        (asserts! (and (>= rating u1) (<= rating u5)) ERR_INVALID_REQUEST)
        (try! (as-contract (stx-transfer? (get session-cost session-data) tx-sender (get owner provider-data))))
        (map-set therapy-sessions
            { session-id: session-id }
            (merge session-data
                {
                    status: SESSION_STATUS_COMPLETED,
                    completion-notes-hash: (some completion-notes-hash),
                    rating: (some rating)
                }
            )
        )
        (map-set providers
            { provider-id: (get provider-id session-data) }
            (merge provider-data
                {
                    total-sessions: (+ (get total-sessions provider-data) u1),
                    rating-sum: (+ (get rating-sum provider-data) rating),
                    rating-count: (+ (get rating-count provider-data) u1)
                }
            )
        )
        (print { event: "session-completed", session-id: session-id, rating: rating })
        (ok true)
    )
)

;; Read-only functions for data access

(define-read-only (get-fund-balance)
    (var-get total-fund-balance)
)

(define-read-only (get-provider-info (provider-id uint))
    (map-get? providers { provider-id: provider-id })
)

(define-read-only (get-support-request (request-id uint))
    (map-get? support-requests { request-id: request-id })
)

(define-read-only (get-session-info (session-id uint))
    (map-get? therapy-sessions { session-id: session-id })
)

(define-read-only (get-provider-rating (provider-id uint))
    (calculate-provider-rating provider-id)
)

(define-read-only (get-contributor-stats (contributor principal))
    (map-get? funding-contributions { contributor: contributor })
)

;; Emergency pause function (admin only)
(define-public (pause-contract)
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (var-set contract-paused true)
        (ok true)
    )
)

