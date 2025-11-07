;; Prescription Prior Authorization Processor
;; Healthcare administrative platform for managing insurance authorization requests

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-already-processed (err u104))
(define-constant err-expired (err u105))
(define-constant err-invalid-input (err u106))
(define-constant err-not-provider (err u107))
(define-constant err-not-insurer (err u108))

;; Status constants
(define-constant status-pending "pending")
(define-constant status-under-review "under-review")
(define-constant status-approved "approved")
(define-constant status-denied "denied")
(define-constant status-appealed "appealed")
(define-constant status-expired "expired")

;; Data Variables
(define-data-var request-nonce uint u0)
(define-data-var appeal-nonce uint u0)

;; Data Maps

;; Authorization Requests
(define-map authorization-requests
    { request-id: uint }
    {
        patient: principal,
        provider: principal,
        insurer: principal,
        medication-or-procedure: (string-ascii 200),
        medical-justification: (string-ascii 500),
        diagnosis-code: (string-ascii 50),
        is-urgent: bool,
        submitted-at: uint,
        status: (string-ascii 20)
    }
)

;; Request Status Tracking
(define-map request-status-history
    { request-id: uint, status: (string-ascii 20) }
    {
        updated-at: uint,
        updated-by: principal,
        notes: (string-ascii 300)
    }
)

;; Authorizations (Approvals)
(define-map authorizations
    { request-id: uint }
    {
        authorization-number: (string-ascii 50),
        approved-by: principal,
        approved-at: uint,
        valid-from: uint,
        valid-until: uint,
        approved-quantity: uint,
        usage-limitations: (string-ascii 200),
        is-active: bool
    }
)

;; Denials
(define-map denials
    { request-id: uint }
    {
        denied-by: principal,
        denied-at: uint,
        denial-reason: (string-ascii 300),
        alternative-suggested: (string-ascii 200),
        can-appeal: bool
    }
)

;; Appeals
(define-map appeals
    { appeal-id: uint }
    {
        original-request-id: uint,
        filed-by: principal,
        filed-at: uint,
        appeal-reason: (string-ascii 500),
        additional-evidence: (string-ascii 500),
        appeal-status: (string-ascii 20),
        escalation-level: uint
    }
)

;; Request to Appeal mapping
(define-map request-appeals
    { request-id: uint }
    { appeal-id: uint }
)

;; Urgent Cases
(define-map urgent-cases
    { request-id: uint }
    {
        urgency-level: uint,
        expedited-at: uint,
        target-response-time: uint,
        escalated-to: principal
    }
)

;; Provider Registry
(define-map providers
    { provider: principal }
    {
        provider-name: (string-ascii 100),
        npi-number: (string-ascii 20),
        specialization: (string-ascii 100),
        is-active: bool,
        registered-at: uint
    }
)

;; Insurer Registry
(define-map insurers
    { insurer: principal }
    {
        insurer-name: (string-ascii 100),
        contact-info: (string-ascii 150),
        is-active: bool,
        registered-at: uint
    }
)

;; Authorized Reviewers
(define-map authorized-reviewers
    { reviewer: principal, insurer: principal }
    { is-authorized: bool }
)

;; Read-only functions

(define-read-only (get-authorization-request (request-id uint))
    (map-get? authorization-requests { request-id: request-id })
)

(define-read-only (get-authorization (request-id uint))
    (map-get? authorizations { request-id: request-id })
)

(define-read-only (get-denial (request-id uint))
    (map-get? denials { request-id: request-id })
)

(define-read-only (get-appeal (appeal-id uint))
    (map-get? appeals { appeal-id: appeal-id })
)

(define-read-only (get-request-appeal (request-id uint))
    (map-get? request-appeals { request-id: request-id })
)

(define-read-only (get-urgent-case (request-id uint))
    (map-get? urgent-cases { request-id: request-id })
)

(define-read-only (get-provider (provider principal))
    (map-get? providers { provider: provider })
)

(define-read-only (get-insurer (insurer principal))
    (map-get? insurers { insurer: insurer })
)

(define-read-only (is-authorized-reviewer (reviewer principal) (insurer principal))
    (default-to false (get is-authorized (map-get? authorized-reviewers { reviewer: reviewer, insurer: insurer })))
)

(define-read-only (check-authorization-validity (request-id uint))
    (match (map-get? authorizations { request-id: request-id })
        auth (and 
            (get is-active auth)
            (>= block-height (get valid-from auth))
            (<= block-height (get valid-until auth))
        )
        false
    )
)

(define-read-only (get-request-nonce)
    (var-get request-nonce)
)

;; Private functions

(define-private (is-contract-owner)
    (is-eq tx-sender contract-owner)
)

(define-private (is-registered-provider (provider principal))
    (default-to false (get is-active (map-get? providers { provider: provider })))
)

(define-private (is-registered-insurer (insurer principal))
    (default-to false (get is-active (map-get? insurers { insurer: insurer })))
)

;; Public functions

;; Provider Management
(define-public (register-provider 
    (provider-name (string-ascii 100))
    (npi-number (string-ascii 20))
    (specialization (string-ascii 100)))
    (begin
        (map-set providers
            { provider: tx-sender }
            {
                provider-name: provider-name,
                npi-number: npi-number,
                specialization: specialization,
                is-active: true,
                registered-at: block-height
            }
        )
        (ok true)
    )
)

;; Insurer Management
(define-public (register-insurer
    (insurer-name (string-ascii 100))
    (contact-info (string-ascii 150)))
    (begin
        (map-set insurers
            { insurer: tx-sender }
            {
                insurer-name: insurer-name,
                contact-info: contact-info,
                is-active: true,
                registered-at: block-height
            }
        )
        (ok true)
    )
)

(define-public (authorize-reviewer (reviewer principal) (insurer principal))
    (begin
        (asserts! (is-contract-owner) err-owner-only)
        (ok (map-set authorized-reviewers 
            { reviewer: reviewer, insurer: insurer }
            { is-authorized: true }
        ))
    )
)

;; Authorization Request Submission
(define-public (submit-authorization-request
    (patient principal)
    (insurer principal)
    (medication-or-procedure (string-ascii 200))
    (medical-justification (string-ascii 500))
    (diagnosis-code (string-ascii 50))
    (is-urgent bool))
    (let
        (
            (request-id (+ (var-get request-nonce) u1))
        )
        (asserts! (is-registered-provider tx-sender) err-not-provider)
        (asserts! (is-registered-insurer insurer) err-not-insurer)
        
        (map-set authorization-requests
            { request-id: request-id }
            {
                patient: patient,
                provider: tx-sender,
                insurer: insurer,
                medication-or-procedure: medication-or-procedure,
                medical-justification: medical-justification,
                diagnosis-code: diagnosis-code,
                is-urgent: is-urgent,
                submitted-at: block-height,
                status: status-pending
            }
        )
        
        (map-set request-status-history
            { request-id: request-id, status: status-pending }
            {
                updated-at: block-height,
                updated-by: tx-sender,
                notes: "Request submitted"
            }
        )
        
        (var-set request-nonce request-id)
        (ok request-id)
    )
)

;; Update Request Status
(define-public (update-request-status
    (request-id uint)
    (new-status (string-ascii 20))
    (notes (string-ascii 300)))
    (let
        (
            (request (unwrap! (map-get? authorization-requests { request-id: request-id }) err-not-found))
        )
        (asserts! (or 
            (is-eq tx-sender (get insurer request))
            (is-authorized-reviewer tx-sender (get insurer request))
        ) err-unauthorized)
        
        (map-set authorization-requests
            { request-id: request-id }
            (merge request { status: new-status })
        )
        
        (map-set request-status-history
            { request-id: request-id, status: new-status }
            {
                updated-at: block-height,
                updated-by: tx-sender,
                notes: notes
            }
        )
        (ok true)
    )
)

;; Approve Authorization Request
(define-public (approve-request
    (request-id uint)
    (authorization-number (string-ascii 50))
    (valid-from uint)
    (valid-until uint)
    (approved-quantity uint)
    (usage-limitations (string-ascii 200)))
    (let
        (
            (request (unwrap! (map-get? authorization-requests { request-id: request-id }) err-not-found))
        )
        (asserts! (or 
            (is-eq tx-sender (get insurer request))
            (is-authorized-reviewer tx-sender (get insurer request))
        ) err-unauthorized)
        (asserts! (or 
            (is-eq (get status request) status-pending)
            (is-eq (get status request) status-under-review)
            (is-eq (get status request) status-appealed)
        ) err-invalid-status)
        
        (map-set authorizations
            { request-id: request-id }
            {
                authorization-number: authorization-number,
                approved-by: tx-sender,
                approved-at: block-height,
                valid-from: valid-from,
                valid-until: valid-until,
                approved-quantity: approved-quantity,
                usage-limitations: usage-limitations,
                is-active: true
            }
        )
        
        (try! (update-request-status request-id status-approved "Authorization approved"))
        (ok true)
    )
)

;; Deny Authorization Request
(define-public (deny-request
    (request-id uint)
    (denial-reason (string-ascii 300))
    (alternative-suggested (string-ascii 200))
    (can-appeal bool))
    (let
        (
            (request (unwrap! (map-get? authorization-requests { request-id: request-id }) err-not-found))
        )
        (asserts! (or 
            (is-eq tx-sender (get insurer request))
            (is-authorized-reviewer tx-sender (get insurer request))
        ) err-unauthorized)
        (asserts! (or 
            (is-eq (get status request) status-pending)
            (is-eq (get status request) status-under-review)
        ) err-invalid-status)
        
        (map-set denials
            { request-id: request-id }
            {
                denied-by: tx-sender,
                denied-at: block-height,
                denial-reason: denial-reason,
                alternative-suggested: alternative-suggested,
                can-appeal: can-appeal
            }
        )
        
        (try! (update-request-status request-id status-denied denial-reason))
        (ok true)
    )
)

;; File Appeal
(define-public (file-appeal
    (request-id uint)
    (appeal-reason (string-ascii 500))
    (additional-evidence (string-ascii 500)))
    (let
        (
            (request (unwrap! (map-get? authorization-requests { request-id: request-id }) err-not-found))
            (denial (unwrap! (map-get? denials { request-id: request-id }) err-not-found))
            (appeal-id (+ (var-get appeal-nonce) u1))
        )
        (asserts! (is-eq tx-sender (get provider request)) err-unauthorized)
        (asserts! (is-eq (get status request) status-denied) err-invalid-status)
        (asserts! (get can-appeal denial) err-unauthorized)
        
        (map-set appeals
            { appeal-id: appeal-id }
            {
                original-request-id: request-id,
                filed-by: tx-sender,
                filed-at: block-height,
                appeal-reason: appeal-reason,
                additional-evidence: additional-evidence,
                appeal-status: status-pending,
                escalation-level: u1
            }
        )
        
        (map-set request-appeals
            { request-id: request-id }
            { appeal-id: appeal-id }
        )
        
        (try! (update-request-status request-id status-appealed "Appeal filed"))
        (var-set appeal-nonce appeal-id)
        (ok appeal-id)
    )
)

;; Expedite Urgent Case
(define-public (expedite-urgent-case
    (request-id uint)
    (urgency-level uint)
    (target-response-time uint)
    (escalated-to principal))
    (let
        (
            (request (unwrap! (map-get? authorization-requests { request-id: request-id }) err-not-found))
        )
        (asserts! (or 
            (is-eq tx-sender (get provider request))
            (is-eq tx-sender (get insurer request))
            (is-contract-owner)
        ) err-unauthorized)
        (asserts! (get is-urgent request) err-invalid-input)
        
        (map-set urgent-cases
            { request-id: request-id }
            {
                urgency-level: urgency-level,
                expedited-at: block-height,
                target-response-time: target-response-time,
                escalated-to: escalated-to
            }
        )
        
        (try! (update-request-status request-id status-under-review "Case expedited for urgent review"))
        (ok true)
    )
)

;; Deactivate Authorization
(define-public (deactivate-authorization (request-id uint))
    (let
        (
            (request (unwrap! (map-get? authorization-requests { request-id: request-id }) err-not-found))
            (auth (unwrap! (map-get? authorizations { request-id: request-id }) err-not-found))
        )
        (asserts! (or 
            (is-eq tx-sender (get insurer request))
            (is-authorized-reviewer tx-sender (get insurer request))
            (is-contract-owner)
        ) err-unauthorized)
        
        (ok (map-set authorizations
            { request-id: request-id }
            (merge auth { is-active: false })
        ))
    )
)

;; Update Provider Status
(define-public (update-provider-status (provider principal) (is-active bool))
    (let
        (
            (provider-info (unwrap! (map-get? providers { provider: provider }) err-not-found))
        )
        (asserts! (is-contract-owner) err-owner-only)
        (ok (map-set providers
            { provider: provider }
            (merge provider-info { is-active: is-active })
        ))
    )
)

;; Update Insurer Status
(define-public (update-insurer-status (insurer principal) (is-active bool))
    (let
        (
            (insurer-info (unwrap! (map-get? insurers { insurer: insurer }) err-not-found))
        )
        (asserts! (is-contract-owner) err-owner-only)
        (ok (map-set insurers
            { insurer: insurer }
            (merge insurer-info { is-active: is-active })
        ))
    )
)

