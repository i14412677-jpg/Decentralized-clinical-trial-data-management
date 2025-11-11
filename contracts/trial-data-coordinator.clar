;; Decentralized Clinical Trial Data Management
;; Trial Data Coordinator Contract
;; Manages patient consent, enforces data access controls, tracks protocol compliance, and creates audit trails

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-not-found (err u102))
(define-constant err-invalid-data (err u103))
(define-constant err-consent-required (err u104))
(define-constant err-already-exists (err u105))
(define-constant err-trial-inactive (err u106))

;; Role constants
(define-constant role-investigator u1)
(define-constant role-coordinator u2)
(define-constant role-monitor u3)
(define-constant role-patient u4)

;; Consent type constants
(define-constant consent-data-collection u1)
(define-constant consent-genetic-data u2)
(define-constant consent-longterm-followup u3)
(define-constant consent-data-sharing u4)

;; Trial status
(define-constant status-active u1)
(define-constant status-completed u2)
(define-constant status-suspended u3)

;; Data Variables
(define-data-var trial-nonce uint u0)
(define-data-var patient-nonce uint u0)
(define-data-var data-submission-nonce uint u0)
(define-data-var audit-nonce uint u0)

;; Data Maps

;; Clinical trials
(define-map trials
  { trial-id: uint }
  {
    protocol-number: (string-ascii 50),
    principal-investigator: principal,
    title: (string-ascii 200),
    start-date: uint,
    end-date: uint,
    status: uint,
    site-count: uint,
    created-at: uint
  }
)

;; Patient enrollment
(define-map patients
  { patient-id: uint }
  {
    trial-id: uint,
    patient-address: principal,
    enrolled-by: principal,
    enrollment-date: uint,
    site-location: (string-ascii 100),
    active: bool
  }
)

;; Patient consent records
(define-map consents
  { patient-id: uint, consent-type: uint }
  {
    granted: bool,
    granted-date: uint,
    revoked: bool,
    revoked-date: (optional uint),
    consent-version: uint
  }
)

;; Data submissions
(define-map data-submissions
  { submission-id: uint }
  {
    trial-id: uint,
    patient-id: uint,
    data-hash: (buff 32),
    submitted-by: principal,
    submission-date: uint,
    data-type: (string-ascii 50),
    verified: bool
  }
)

;; Access control
(define-map trial-roles
  { trial-id: uint, user: principal }
  { role: uint, authorized: bool }
)

;; Protocol compliance tracking
(define-map compliance-records
  { trial-id: uint, patient-id: uint }
  {
    visit-count: uint,
    protocol-deviations: uint,
    adverse-events: uint,
    compliant: bool
  }
)

;; Audit trail
(define-map audit-logs
  { audit-id: uint }
  {
    trial-id: uint,
    action: (string-ascii 100),
    performed-by: principal,
    timestamp: uint,
    details: (string-ascii 200)
  }
)

;; Public Functions

;; Register a new clinical trial
(define-public (register-trial
  (protocol-number (string-ascii 50))
  (title (string-ascii 200))
  (start-date uint)
  (end-date uint)
  (site-count uint))
  (let
    (
      (trial-id (+ (var-get trial-nonce) u1))
    )
    (asserts! (< start-date end-date) err-invalid-data)
    
    (map-set trials
      { trial-id: trial-id }
      {
        protocol-number: protocol-number,
        principal-investigator: tx-sender,
        title: title,
        start-date: start-date,
        end-date: end-date,
        status: status-active,
        site-count: site-count,
        created-at: stacks-block-height
      }
    )
    
    ;; Grant PI role to creator
    (map-set trial-roles
      { trial-id: trial-id, user: tx-sender }
      { role: role-investigator, authorized: true }
    )
    
    (var-set trial-nonce trial-id)
    (unwrap-panic (log-audit trial-id "TRIAL_REGISTERED" "New clinical trial registered"))
    (ok trial-id)
  )
)

;; Enroll patient in trial
(define-public (enroll-patient
  (trial-id uint)
  (patient-address principal)
  (site-location (string-ascii 100)))
  (let
    (
      (patient-id (+ (var-get patient-nonce) u1))
      (trial (unwrap! (map-get? trials { trial-id: trial-id }) err-not-found))
    )
    (asserts! (has-role trial-id tx-sender role-investigator) err-not-authorized)
    (asserts! (is-eq (get status trial) status-active) err-trial-inactive)
    
    (map-set patients
      { patient-id: patient-id }
      {
        trial-id: trial-id,
        patient-address: patient-address,
        enrolled-by: tx-sender,
        enrollment-date: stacks-block-height,
        site-location: site-location,
        active: true
      }
    )
    
    ;; Initialize compliance record
    (map-set compliance-records
      { trial-id: trial-id, patient-id: patient-id }
      {
        visit-count: u0,
        protocol-deviations: u0,
        adverse-events: u0,
        compliant: true
      }
    )
    
    (var-set patient-nonce patient-id)
    (unwrap-panic (log-audit trial-id "PATIENT_ENROLLED" "Patient enrolled in trial"))
    (ok patient-id)
  )
)

;; Grant patient consent
(define-public (grant-consent
  (patient-id uint)
  (consent-type uint)
  (version uint))
  (let
    (
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get patient-address patient)) err-not-authorized)
    
    (map-set consents
      { patient-id: patient-id, consent-type: consent-type }
      {
        granted: true,
        granted-date: stacks-block-height,
        revoked: false,
        revoked-date: none,
        consent-version: version
      }
    )
    
    (unwrap-panic (log-audit (get trial-id patient) "CONSENT_GRANTED" "Patient consent granted"))
    (ok true)
  )
)

;; Revoke patient consent
(define-public (revoke-consent
  (patient-id uint)
  (consent-type uint))
  (let
    (
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
      (consent (unwrap! (map-get? consents { patient-id: patient-id, consent-type: consent-type }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get patient-address patient)) err-not-authorized)
    (asserts! (get granted consent) err-not-found)
    
    (map-set consents
      { patient-id: patient-id, consent-type: consent-type }
      (merge consent {
        revoked: true,
        revoked-date: (some stacks-block-height)
      })
    )
    
    (unwrap-panic (log-audit (get trial-id patient) "CONSENT_REVOKED" "Patient consent revoked"))
    (ok true)
  )
)

;; Submit trial data
(define-public (submit-data
  (trial-id uint)
  (patient-id uint)
  (data-hash (buff 32))
  (data-type (string-ascii 50)))
  (let
    (
      (submission-id (+ (var-get data-submission-nonce) u1))
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
    )
    (asserts! (has-role trial-id tx-sender role-investigator) err-not-authorized)
    (asserts! (is-eq (get trial-id patient) trial-id) err-invalid-data)
    (asserts! (has-consent patient-id consent-data-collection) err-consent-required)
    
    (map-set data-submissions
      { submission-id: submission-id }
      {
        trial-id: trial-id,
        patient-id: patient-id,
        data-hash: data-hash,
        submitted-by: tx-sender,
        submission-date: stacks-block-height,
        data-type: data-type,
        verified: false
      }
    )
    
    (var-set data-submission-nonce submission-id)
    (unwrap-panic (log-audit trial-id "DATA_SUBMITTED" "Trial data submitted"))
    (ok submission-id)
  )
)

;; Verify data submission
(define-public (verify-submission (submission-id uint))
  (let
    (
      (submission (unwrap! (map-get? data-submissions { submission-id: submission-id }) err-not-found))
    )
    (asserts! (has-role (get trial-id submission) tx-sender role-monitor) err-not-authorized)
    
    (map-set data-submissions
      { submission-id: submission-id }
      (merge submission { verified: true })
    )
    
    (unwrap-panic (log-audit (get trial-id submission) "DATA_VERIFIED" "Data submission verified"))
    (ok true)
  )
)

;; Record protocol deviation
(define-public (record-deviation
  (trial-id uint)
  (patient-id uint))
  (let
    (
      (compliance (unwrap! (map-get? compliance-records { trial-id: trial-id, patient-id: patient-id }) err-not-found))
    )
    (asserts! (has-role trial-id tx-sender role-investigator) err-not-authorized)
    
    (map-set compliance-records
      { trial-id: trial-id, patient-id: patient-id }
      (merge compliance {
        protocol-deviations: (+ (get protocol-deviations compliance) u1),
        compliant: (< (+ (get protocol-deviations compliance) u1) u3)
      })
    )
    
    (unwrap-panic (log-audit trial-id "DEVIATION_RECORDED" "Protocol deviation recorded"))
    (ok true)
  )
)

;; Grant role to user
(define-public (grant-role
  (trial-id uint)
  (user principal)
  (role uint))
  (let
    (
      (trial (unwrap! (map-get? trials { trial-id: trial-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get principal-investigator trial)) err-not-authorized)
    
    (map-set trial-roles
      { trial-id: trial-id, user: user }
      { role: role, authorized: true }
    )
    
    (unwrap-panic (log-audit trial-id "ROLE_GRANTED" "User role granted"))
    (ok true)
  )
)

;; Revoke role from user
(define-public (revoke-role
  (trial-id uint)
  (user principal))
  (let
    (
      (trial (unwrap! (map-get? trials { trial-id: trial-id }) err-not-found))
      (user-role (unwrap! (map-get? trial-roles { trial-id: trial-id, user: user }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get principal-investigator trial)) err-not-authorized)
    
    (map-set trial-roles
      { trial-id: trial-id, user: user }
      (merge user-role { authorized: false })
    )
    
    (unwrap-panic (log-audit trial-id "ROLE_REVOKED" "User role revoked"))
    (ok true)
  )
)

;; Private helper functions

;; Check if user has specific role
(define-private (has-role (trial-id uint) (user principal) (required-role uint))
  (match (map-get? trial-roles { trial-id: trial-id, user: user })
    user-role (and (get authorized user-role) (is-eq (get role user-role) required-role))
    false
  )
)

;; Check if patient has granted consent
(define-private (has-consent (patient-id uint) (consent-type uint))
  (match (map-get? consents { patient-id: patient-id, consent-type: consent-type })
    consent (and (get granted consent) (not (get revoked consent)))
    false
  )
)

;; Log audit trail entry
(define-private (log-audit (trial-id uint) (action (string-ascii 100)) (details (string-ascii 200)))
  (let
    (
      (audit-id (+ (var-get audit-nonce) u1))
    )
    (map-set audit-logs
      { audit-id: audit-id }
      {
        trial-id: trial-id,
        action: action,
        performed-by: tx-sender,
        timestamp: stacks-block-height,
        details: details
      }
    )
    (var-set audit-nonce audit-id)
    (ok audit-id)
  )
)

;; Read-only functions

(define-read-only (get-trial (trial-id uint))
  (map-get? trials { trial-id: trial-id })
)

(define-read-only (get-patient (patient-id uint))
  (map-get? patients { patient-id: patient-id })
)

(define-read-only (get-consent (patient-id uint) (consent-type uint))
  (map-get? consents { patient-id: patient-id, consent-type: consent-type })
)

(define-read-only (get-data-submission (submission-id uint))
  (map-get? data-submissions { submission-id: submission-id })
)

(define-read-only (get-compliance-record (trial-id uint) (patient-id uint))
  (map-get? compliance-records { trial-id: trial-id, patient-id: patient-id })
)

(define-read-only (get-audit-log (audit-id uint))
  (map-get? audit-logs { audit-id: audit-id })
)

(define-read-only (check-access (trial-id uint) (user principal) (required-role uint))
  (has-role trial-id user required-role)
)

(define-read-only (get-trial-nonce)
  (var-get trial-nonce)
)

(define-read-only (get-patient-nonce)
  (var-get patient-nonce)
)

(define-read-only (get-audit-nonce)
  (var-get audit-nonce)
)

;; title: trial-data-coordinator
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

