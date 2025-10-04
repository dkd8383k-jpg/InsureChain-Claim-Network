;; Claim Verification System
;; Smart contract for automated claim processing with IoT sensor data integration
;; and third-party verification for automatic claim validation

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_CLAIM_NOT_FOUND (err u201))
(define-constant ERR_INVALID_POLICY (err u202))
(define-constant ERR_CLAIM_ALREADY_PROCESSED (err u203))
(define-constant ERR_INSUFFICIENT_EVIDENCE (err u204))
(define-constant ERR_VERIFICATION_FAILED (err u205))
(define-constant ERR_CLAIM_EXPIRED (err u206))
(define-constant ERR_DUPLICATE_CLAIM (err u207))

;; Claim Status Constants
(define-constant CLAIM_STATUS_PENDING u1)
(define-constant CLAIM_STATUS_UNDER_REVIEW u2)
(define-constant CLAIM_STATUS_APPROVED u3)
(define-constant CLAIM_STATUS_REJECTED u4)
(define-constant CLAIM_STATUS_PAID u5)

;; Verification Source Constants
(define-constant VERIFICATION_IOT_SENSOR u1)
(define-constant VERIFICATION_THIRD_PARTY u2)
(define-constant VERIFICATION_MANUAL u3)
(define-constant VERIFICATION_AUTOMATED u4)

;; Data Variables
(define-data-var claim-counter uint u0)
(define-data-var total-claims-processed uint u0)
(define-data-var total-claims-paid uint u0)
(define-data-var verification-threshold uint u3)
(define-data-var auto-approval-limit uint u10000)

;; Data Maps
(define-map claims
  { claim-id: uint }
  {
    policy-id: uint,
    claimant: principal,
    claim-amount: uint,
    incident-type: (string-ascii 100),
    incident-date: uint,
    description: (string-ascii 500),
    status: uint,
    verification-score: uint,
    evidence-count: uint,
    created-at: uint,
    processed-at: uint,
    reviewer: (optional principal)
  }
)

(define-map claim-evidence
  { claim-id: uint, evidence-id: uint }
  {
    evidence-type: (string-ascii 50),
    evidence-hash: (string-ascii 64),
    verification-source: uint,
    verified: bool,
    submitted-by: principal,
    timestamp: uint
  }
)

(define-map claim-verifications
  { claim-id: uint, verifier: principal }
  {
    verification-type: uint,
    verification-result: bool,
    confidence-score: uint,
    notes: (string-ascii 200),
    timestamp: uint
  }
)

(define-map policy-claim-history
  { policy-id: uint }
  { total-claims: uint, approved-claims: uint, total-paid: uint }
)

(define-map authorized-verifiers
  { verifier: principal }
  { 
    active: bool,
    verification-type: uint,
    reputation-score: uint,
    total-verifications: uint
  }
)

(define-map iot-sensors
  { sensor-id: (string-ascii 50) }
  {
    sensor-type: (string-ascii 50),
    location: (string-ascii 100),
    active: bool,
    last-reading: uint,
    reliability-score: uint
  }
)

;; Public Functions

;; Register IoT sensor (only authorized)
(define-public (register-iot-sensor
  (sensor-id (string-ascii 50))
  (sensor-type (string-ascii 50))
  (location (string-ascii 100))
)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (ok (map-set iot-sensors
      { sensor-id: sensor-id }
      {
        sensor-type: sensor-type,
        location: location,
        active: true,
        last-reading: stacks-block-height,
        reliability-score: u100
      }
    ))
  )
)

;; Submit insurance claim
(define-public (submit-claim
  (policy-id uint)
  (claim-amount uint)
  (incident-type (string-ascii 100))
  (incident-date uint)
  (description (string-ascii 500))
)
  (let (
    (claim-id (+ (var-get claim-counter) u1))
  )
    (begin
      ;; Validate basic parameters
      (asserts! (> claim-amount u0) ERR_INVALID_POLICY)
      (asserts! (<= incident-date stacks-block-height) ERR_INVALID_POLICY)
      
      ;; Create claim record
      (map-set claims
        { claim-id: claim-id }
        {
          policy-id: policy-id,
          claimant: tx-sender,
          claim-amount: claim-amount,
          incident-type: incident-type,
          incident-date: incident-date,
          description: description,
          status: CLAIM_STATUS_PENDING,
          verification-score: u0,
          evidence-count: u0,
          created-at: stacks-block-height,
          processed-at: u0,
          reviewer: none
        }
      )
      
      ;; Update claim counter
      (var-set claim-counter claim-id)
      
      ;; Initialize policy claim history if needed
      (unwrap-panic (update-policy-claim-history policy-id u0))
      
      (ok claim-id)
    )
  )
)

;; Submit evidence for claim
(define-public (submit-evidence
  (claim-id uint)
  (evidence-type (string-ascii 50))
  (evidence-hash (string-ascii 64))
  (verification-source uint)
)
  (let (
    (claim (unwrap! (map-get? claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
    (evidence-id (+ (get evidence-count claim) u1))
  )
    (begin
      ;; Validate claim ownership and status
      (asserts! (is-eq (get claimant claim) tx-sender) ERR_NOT_AUTHORIZED)
      (asserts! (is-eq (get status claim) CLAIM_STATUS_PENDING) ERR_CLAIM_ALREADY_PROCESSED)
      
      ;; Add evidence record
      (map-set claim-evidence
        { claim-id: claim-id, evidence-id: evidence-id }
        {
          evidence-type: evidence-type,
          evidence-hash: evidence-hash,
          verification-source: verification-source,
          verified: false,
          submitted-by: tx-sender,
          timestamp: stacks-block-height
        }
      )
      
      ;; Update claim evidence count
      (map-set claims
        { claim-id: claim-id }
        (merge claim { evidence-count: evidence-id })
      )
      
      ;; Auto-trigger verification if enough evidence
      (if (>= evidence-id (var-get verification-threshold))
        (process-automatic-verification claim-id)
        (ok true)
      )
    )
  )
)

;; Verify claim evidence (authorized verifiers only)
(define-public (verify-evidence
  (claim-id uint)
  (evidence-id uint)
  (verification-result bool)
  (confidence-score uint)
  (notes (string-ascii 200))
)
  (let (
    (verifier-info (unwrap! (map-get? authorized-verifiers { verifier: tx-sender }) ERR_NOT_AUTHORIZED))
    (evidence (unwrap! (map-get? claim-evidence { claim-id: claim-id, evidence-id: evidence-id }) ERR_CLAIM_NOT_FOUND))
  )
    (begin
      ;; Validate verifier authorization
      (asserts! (get active verifier-info) ERR_NOT_AUTHORIZED)
      (asserts! (<= confidence-score u100) ERR_VERIFICATION_FAILED)
      
      ;; Update evidence verification status
      (map-set claim-evidence
        { claim-id: claim-id, evidence-id: evidence-id }
        (merge evidence { verified: verification-result })
      )
      
      ;; Record verification
      (map-set claim-verifications
        { claim-id: claim-id, verifier: tx-sender }
        {
          verification-type: (get verification-type verifier-info),
          verification-result: verification-result,
          confidence-score: confidence-score,
          notes: notes,
          timestamp: stacks-block-height
        }
      )
      
      ;; Update verifier stats
      (unwrap-panic (update-verifier-stats tx-sender))
      
      ;; Check if claim should be auto-processed
      (process-claim-verification claim-id)
    )
  )
)

;; Process claim (authorized reviewers only)
(define-public (process-claim
  (claim-id uint)
  (approval-decision bool)
  (reviewer-notes (string-ascii 200))
)
  (let (
    (claim (unwrap! (map-get? claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
  )
    (begin
      ;; Validate reviewer authorization
      (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
      (asserts! (is-eq (get status claim) CLAIM_STATUS_UNDER_REVIEW) ERR_CLAIM_ALREADY_PROCESSED)
      
      ;; Update claim status
      (map-set claims
        { claim-id: claim-id }
        (merge claim {
          status: (if approval-decision CLAIM_STATUS_APPROVED CLAIM_STATUS_REJECTED),
          processed-at: stacks-block-height,
          reviewer: (some tx-sender)
        })
      )
      
      ;; Update counters
      (var-set total-claims-processed (+ (var-get total-claims-processed) u1))
      
      ;; Update policy claim history
      (if approval-decision
        (unwrap-panic (update-policy-claim-history (get policy-id claim) (get claim-amount claim)))
        true
      )
      (ok true)
    )
  )
)

;; Add authorized verifier (only owner)
(define-public (add-authorized-verifier
  (verifier principal)
  (verification-type uint)
)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (ok (map-set authorized-verifiers
      { verifier: verifier }
      {
        active: true,
        verification-type: verification-type,
        reputation-score: u100,
        total-verifications: u0
      }
    ))
  )
)

;; Read Only Functions

;; Get claim details
(define-read-only (get-claim (claim-id uint))
  (map-get? claims { claim-id: claim-id })
)

;; Get claim evidence
(define-read-only (get-claim-evidence (claim-id uint) (evidence-id uint))
  (map-get? claim-evidence { claim-id: claim-id, evidence-id: evidence-id })
)

;; Get claim verification
(define-read-only (get-claim-verification (claim-id uint) (verifier principal))
  (map-get? claim-verifications { claim-id: claim-id, verifier: verifier })
)

;; Get policy claim history
(define-read-only (get-policy-claims (policy-id uint))
  (map-get? policy-claim-history { policy-id: policy-id })
)

;; Get total claims count
(define-read-only (get-total-claims)
  (var-get claim-counter)
)

;; Get verification statistics
(define-read-only (get-verification-stats)
  {
    total-claims: (var-get claim-counter),
    processed-claims: (var-get total-claims-processed),
    paid-claims: (var-get total-claims-paid),
    verification-threshold: (var-get verification-threshold)
  }
)

;; Check verifier authorization
(define-read-only (is-authorized-verifier (verifier principal))
  (match (map-get? authorized-verifiers { verifier: verifier })
    verifier-data (get active verifier-data)
    false
  )
)

;; Get IoT sensor info
(define-read-only (get-iot-sensor (sensor-id (string-ascii 50)))
  (map-get? iot-sensors { sensor-id: sensor-id })
)

;; Private Functions

;; Process automatic verification
(define-private (process-automatic-verification (claim-id uint))
  (let (
    (claim (unwrap! (map-get? claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
  )
    (begin
      ;; Update claim status to under review
      (map-set claims
        { claim-id: claim-id }
        (merge claim { status: CLAIM_STATUS_UNDER_REVIEW })
      )
      
      ;; If claim is under auto-approval limit, auto-approve
      (if (<= (get claim-amount claim) (var-get auto-approval-limit))
        (begin
          (map-set claims
            { claim-id: claim-id }
            (merge claim { 
              status: CLAIM_STATUS_APPROVED,
              processed-at: stacks-block-height
            })
          )
          (var-set total-claims-processed (+ (var-get total-claims-processed) u1))
          (unwrap-panic (update-policy-claim-history (get policy-id claim) (get claim-amount claim)))
          (ok true)
        )
        (ok true)
      )
    )
  )
)

;; Process claim verification results
(define-private (process-claim-verification (claim-id uint))
  (let (
    (claim (unwrap! (map-get? claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
  )
    ;; Calculate verification score and auto-process if criteria met
    (if (>= (get verification-score claim) u75)
      (begin
        (map-set claims
          { claim-id: claim-id }
          (merge claim { status: CLAIM_STATUS_UNDER_REVIEW })
        )
        (ok true)
      )
      (ok false)
    )
  )
)

;; Update policy claim history
(define-private (update-policy-claim-history (policy-id uint) (claim-amount uint))
  (let (
    (current-history (default-to { total-claims: u0, approved-claims: u0, total-paid: u0 }
      (map-get? policy-claim-history { policy-id: policy-id })
    ))
  )
    (ok (map-set policy-claim-history
      { policy-id: policy-id }
      {
        total-claims: (+ (get total-claims current-history) u1),
        approved-claims: (+ (get approved-claims current-history) 
          (if (> claim-amount u0) u1 u0)
        ),
        total-paid: (+ (get total-paid current-history) claim-amount)
      }
    ))
  )
)

;; Update verifier statistics
(define-private (update-verifier-stats (verifier principal))
  (let (
    (verifier-info (unwrap! (map-get? authorized-verifiers { verifier: verifier }) ERR_NOT_AUTHORIZED))
  )
    (ok (map-set authorized-verifiers
      { verifier: verifier }
      (merge verifier-info {
        total-verifications: (+ (get total-verifications verifier-info) u1)
      })
    ))
  )
)

