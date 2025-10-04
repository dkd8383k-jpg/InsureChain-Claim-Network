;; Policy Contract Registry
;; Smart contract for storing and managing insurance policies with automated claim triggers
;; and coverage terms enforcement

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_POLICY_NOT_FOUND (err u101))
(define-constant ERR_POLICY_EXPIRED (err u102))
(define-constant ERR_POLICY_INACTIVE (err u103))
(define-constant ERR_INSUFFICIENT_PREMIUM (err u104))
(define-constant ERR_INVALID_COVERAGE (err u105))
(define-constant ERR_POLICY_EXISTS (err u106))

;; Policy Status Constants
(define-constant POLICY_STATUS_ACTIVE u1)
(define-constant POLICY_STATUS_EXPIRED u2)
(define-constant POLICY_STATUS_CANCELLED u3)
(define-constant POLICY_STATUS_SUSPENDED u4)

;; Data Variables
(define-data-var policy-counter uint u0)
(define-data-var total-premiums-collected uint u0)
(define-data-var contract-paused bool false)

;; Data Maps
(define-map policies
  { policy-id: uint }
  {
    policy-holder: principal,
    beneficiary: principal,
    premium-amount: uint,
    coverage-amount: uint,
    coverage-type: (string-ascii 50),
    policy-start: uint,
    policy-end: uint,
    status: uint,
    premium-paid: bool,
    created-at: uint,
    last-updated: uint
  }
)

(define-map policy-holder-policies
  { holder: principal }
  { policy-ids: (list 100 uint) }
)

(define-map coverage-types
  { type-name: (string-ascii 50) }
  {
    base-premium-rate: uint,
    max-coverage: uint,
    min-coverage: uint,
    active: bool
  }
)

(define-map policy-claims
  { policy-id: uint }
  { claim-count: uint, last-claim: uint }
)

;; Public Functions

;; Initialize coverage types (only contract owner)
(define-public (initialize-coverage-type 
  (type-name (string-ascii 50))
  (base-rate uint)
  (max-coverage uint)
  (min-coverage uint)
)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (ok (map-set coverage-types
      { type-name: type-name }
      {
        base-premium-rate: base-rate,
        max-coverage: max-coverage,
        min-coverage: min-coverage,
        active: true
      }
    ))
  )
)

;; Create new insurance policy
(define-public (create-policy
  (beneficiary principal)
  (coverage-amount uint)
  (coverage-type (string-ascii 50))
  (policy-duration uint)
)
  (let (
    (policy-id (+ (var-get policy-counter) u1))
    (current-block stacks-block-height)
    (policy-end (+ current-block policy-duration))
    (coverage-info (unwrap! (map-get? coverage-types { type-name: coverage-type }) ERR_INVALID_COVERAGE))
    (premium-amount (* (get base-premium-rate coverage-info) coverage-amount))
  )
    (begin
      ;; Validate coverage type and amounts
      (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
      (asserts! (get active coverage-info) ERR_INVALID_COVERAGE)
      (asserts! (and 
        (>= coverage-amount (get min-coverage coverage-info))
        (<= coverage-amount (get max-coverage coverage-info))
      ) ERR_INVALID_COVERAGE)
      
      ;; Create policy
      (map-set policies
        { policy-id: policy-id }
        {
          policy-holder: tx-sender,
          beneficiary: beneficiary,
          premium-amount: premium-amount,
          coverage-amount: coverage-amount,
          coverage-type: coverage-type,
          policy-start: current-block,
          policy-end: policy-end,
          status: POLICY_STATUS_ACTIVE,
          premium-paid: false,
          created-at: current-block,
          last-updated: current-block
        }
      )
      
      ;; Update policy holder's policy list
      (unwrap-panic (update-policy-holder-list tx-sender policy-id))
      
      ;; Initialize policy claims
      (map-set policy-claims
        { policy-id: policy-id }
        { claim-count: u0, last-claim: u0 }
      )
      
      ;; Update counter
      (var-set policy-counter policy-id)
      
      (ok policy-id)
    )
  )
)

;; Pay premium for policy
(define-public (pay-premium (policy-id uint))
  (let (
    (policy (unwrap! (map-get? policies { policy-id: policy-id }) ERR_POLICY_NOT_FOUND))
  )
    (begin
      ;; Validate policy ownership and status
      (asserts! (is-eq (get policy-holder policy) tx-sender) ERR_NOT_AUTHORIZED)
      (asserts! (is-eq (get status policy) POLICY_STATUS_ACTIVE) ERR_POLICY_INACTIVE)
      (asserts! (not (get premium-paid policy)) ERR_NOT_AUTHORIZED)
      
      ;; Update policy premium status
      (map-set policies
        { policy-id: policy-id }
        (merge policy { 
          premium-paid: true,
          last-updated: stacks-block-height
        })
      )
      
      ;; Update total premiums collected
      (var-set total-premiums-collected 
        (+ (var-get total-premiums-collected) (get premium-amount policy))
      )
      
      (ok true)
    )
  )
)

;; Update policy beneficiary
(define-public (update-beneficiary (policy-id uint) (new-beneficiary principal))
  (let (
    (policy (unwrap! (map-get? policies { policy-id: policy-id }) ERR_POLICY_NOT_FOUND))
  )
    (begin
      ;; Validate policy ownership and status
      (asserts! (is-eq (get policy-holder policy) tx-sender) ERR_NOT_AUTHORIZED)
      (asserts! (is-eq (get status policy) POLICY_STATUS_ACTIVE) ERR_POLICY_INACTIVE)
      
      ;; Update beneficiary
      (map-set policies
        { policy-id: policy-id }
        (merge policy { 
          beneficiary: new-beneficiary,
          last-updated: stacks-block-height
        })
      )
      
      (ok true)
    )
  )
)

;; Cancel policy (only policy holder)
(define-public (cancel-policy (policy-id uint))
  (let (
    (policy (unwrap! (map-get? policies { policy-id: policy-id }) ERR_POLICY_NOT_FOUND))
  )
    (begin
      ;; Validate policy ownership
      (asserts! (is-eq (get policy-holder policy) tx-sender) ERR_NOT_AUTHORIZED)
      (asserts! (is-eq (get status policy) POLICY_STATUS_ACTIVE) ERR_POLICY_INACTIVE)
      
      ;; Cancel policy
      (map-set policies
        { policy-id: policy-id }
        (merge policy { 
          status: POLICY_STATUS_CANCELLED,
          last-updated: stacks-block-height
        })
      )
      
      (ok true)
    )
  )
)

;; Emergency pause contract (only owner)
(define-public (toggle-contract-pause)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (var-set contract-paused (not (var-get contract-paused)))
    (ok (var-get contract-paused))
  )
)

;; Read Only Functions

;; Get policy details
(define-read-only (get-policy (policy-id uint))
  (map-get? policies { policy-id: policy-id })
)

;; Get policy holder's policies
(define-read-only (get-policy-holder-policies (holder principal))
  (map-get? policy-holder-policies { holder: holder })
)

;; Get coverage type info
(define-read-only (get-coverage-type (type-name (string-ascii 50)))
  (map-get? coverage-types { type-name: type-name })
)

;; Check if policy is valid and active
(define-read-only (is-policy-valid (policy-id uint))
  (match (map-get? policies { policy-id: policy-id })
    policy-data (
      and
        (is-eq (get status policy-data) POLICY_STATUS_ACTIVE)
        (get premium-paid policy-data)
        (< stacks-block-height (get policy-end policy-data))
    )
    false
  )
)

;; Get total policies count
(define-read-only (get-total-policies)
  (var-get policy-counter)
)

;; Get total premiums collected
(define-read-only (get-total-premiums)
  (var-get total-premiums-collected)
)

;; Get policy claims info
(define-read-only (get-policy-claims (policy-id uint))
  (map-get? policy-claims { policy-id: policy-id })
)

;; Check contract status
(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

;; Private Functions

;; Update policy holder's policy list
(define-private (update-policy-holder-list (holder principal) (policy-id uint))
  (let (
    (current-policies (default-to { policy-ids: (list) } 
      (map-get? policy-holder-policies { holder: holder })
    ))
  )
    (match (as-max-len? (append (get policy-ids current-policies) policy-id) u100)
      new-list (ok (map-set policy-holder-policies
        { holder: holder }
        { policy-ids: new-list }
      ))
      (ok (map-set policy-holder-policies
        { holder: holder }
        { policy-ids: (list policy-id) }
      ))
    )
  )
)

