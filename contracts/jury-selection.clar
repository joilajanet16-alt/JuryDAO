;; title: jury-selection
;; version: 1.0.0
;; summary: Citizen jury selection and management system
;; description: Manages citizen registration, random jury selection, and compensation for the JuryDAO decentralized court system

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u3001))
(define-constant ERR_CITIZEN_NOT_FOUND (err u3002))
(define-constant ERR_CITIZEN_EXISTS (err u3003))
(define-constant ERR_INSUFFICIENT_STAKE (err u3004))
(define-constant ERR_NOT_ELIGIBLE (err u3005))
(define-constant ERR_JURY_FULL (err u3006))
(define-constant ERR_INVALID_CASE_ID (err u3007))
(define-constant ERR_ALREADY_SERVING (err u3008))
(define-constant ERR_INVALID_AMOUNT (err u3009))
(define-constant ERR_REGISTRATION_CLOSED (err u3010))
(define-constant ERR_INSUFFICIENT_REPUTATION (err u3011))

;; System parameters
(define-constant MIN_STAKE_AMOUNT u1000000) ;; 1000 STX minimum stake
(define-constant JURY_SIZE u12) ;; Standard jury size
(define-constant MIN_REPUTATION_SCORE u50) ;; Minimum reputation (0-100 scale)
(define-constant BASE_COMPENSATION u10000) ;; Base jury compensation in microSTX
(define-constant MAX_CONCURRENT_CASES u3) ;; Max cases a citizen can serve simultaneously
(define-constant REPUTATION_DECAY_RATE u5) ;; Reputation decay per failed service

;; data vars
(define-data-var total-citizens uint u0)
(define-data-var active-citizens uint u0)
(define-data-var total-cases-served uint u0)
(define-data-var registration-open bool true)
(define-data-var jury-compensation-rate uint BASE_COMPENSATION)
(define-data-var random-seed uint u0)

;; data maps
(define-map citizens principal 
  {
    name: (string-ascii 100),
    registration-date: uint,
    stake-amount: uint,
    reputation-score: uint, ;; 0-100 scale
    total-cases-served: uint,
    successful-verdicts: uint,
    current-cases: uint,
    is-active: bool,
    is-verified: bool,
    last-service-date: (optional uint),
    contact-info: (string-ascii 150)
  }
)

(define-map jury-pools uint ;; case-id as key
  {
    jurors: (list 12 principal),
    selection-block: uint,
    case-type: (string-ascii 50),
    compensation-per-juror: uint,
    status: (string-ascii 20), ;; "active", "completed", "dismissed"
    created-at: uint
  }
)

(define-map citizen-cases ;; Track current cases for each citizen
  { citizen: principal, case-id: uint }
  {
    role: (string-ascii 20), ;; "juror", "alternate"
    assigned-date: uint,
    compensation-paid: bool,
    performance-rating: (optional uint) ;; 1-10 scale
  }
)

(define-map verification-requests principal
  {
    requester: principal,
    verification-type: (string-ascii 30),
    submitted-date: uint,
    verified-by: (optional principal),
    status: (string-ascii 20) ;; "pending", "approved", "rejected"
  }
)

(define-map admin-permissions principal bool)

;; public functions

;; Register as a citizen juror
(define-public (register-citizen 
    (name (string-ascii 100))
    (contact-info (string-ascii 150))
    (stake-amount uint)
  )
  (begin
    (asserts! (var-get registration-open) ERR_REGISTRATION_CLOSED)
    (asserts! (is-none (map-get? citizens tx-sender)) ERR_CITIZEN_EXISTS)
    (asserts! (>= stake-amount MIN_STAKE_AMOUNT) ERR_INSUFFICIENT_STAKE)
    (asserts! (> (len name) u0) ERR_NOT_AUTHORIZED)
    
    ;; Transfer stake to contract
    (try! (stx-transfer? stake-amount tx-sender (as-contract tx-sender)))
    
    ;; Register the citizen
    (map-set citizens tx-sender {
      name: name,
      registration-date: stacks-block-height,
      stake-amount: stake-amount,
      reputation-score: u75, ;; Start with decent reputation
      total-cases-served: u0,
      successful-verdicts: u0,
      current-cases: u0,
      is-active: true,
      is-verified: false,
      last-service-date: none,
      contact-info: contact-info
    })
    
    ;; Update counters
    (var-set total-citizens (+ (var-get total-citizens) u1))
    (var-set active-citizens (+ (var-get active-citizens) u1))
    
    ;; Submit verification request
    (map-set verification-requests tx-sender {
      requester: tx-sender,
      verification-type: "identity",
      submitted-date: stacks-block-height,
      verified-by: none,
      status: "pending"
    })
    
    (ok true)
  )
)

;; Update citizen information
(define-public (update-citizen-info 
    (name (string-ascii 100))
    (contact-info (string-ascii 150))
  )
  (let 
    (
      (citizen-info (unwrap! (map-get? citizens tx-sender) ERR_CITIZEN_NOT_FOUND))
    )
    (asserts! (get is-active citizen-info) ERR_NOT_AUTHORIZED)
    
    (map-set citizens tx-sender 
      (merge citizen-info {
        name: name,
        contact-info: contact-info
      })
    )
    
    (ok true)
  )
)

;; Verify a citizen (admin only)
(define-public (verify-citizen (citizen principal))
  (let 
    (
      (citizen-info (unwrap! (map-get? citizens citizen) ERR_CITIZEN_NOT_FOUND))
      (verification-req (map-get? verification-requests citizen))
    )
    (asserts! (is-admin tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (not (get is-verified citizen-info)) ERR_NOT_AUTHORIZED)
    
    ;; Mark citizen as verified
    (map-set citizens citizen 
      (merge citizen-info { is-verified: true })
    )
    
    ;; Update verification request if exists
    (match verification-req
      req (map-set verification-requests citizen 
        (merge req {
          verified-by: (some tx-sender),
          status: "approved"
        })
      )
      true ;; No verification request found, but still verify
    )
    
    (ok true)
  )
)

;; Select jury for a case
(define-public (select-jury 
    (case-id uint)
    (case-type (string-ascii 50))
    (required-jurors uint)
  )
  (let 
    (
      (eligible-citizens (get-eligible-citizens))
      (jury-size (if (<= required-jurors JURY_SIZE) required-jurors JURY_SIZE))
      (selected-jurors (select-random-jurors eligible-citizens jury-size case-id))
    )
    (asserts! (is-admin tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (> case-id u0) ERR_INVALID_CASE_ID)
    (asserts! (is-none (map-get? jury-pools case-id)) ERR_NOT_AUTHORIZED)
    (asserts! (>= (len eligible-citizens) jury-size) ERR_NOT_ELIGIBLE)
    
    ;; Create jury pool
    (map-set jury-pools case-id {
      jurors: selected-jurors,
      selection-block: stacks-block-height,
      case-type: case-type,
      compensation-per-juror: (var-get jury-compensation-rate),
      status: "active",
      created-at: stacks-block-height
    })
    
    ;; Note: In a real implementation, would update citizen records and assignments
    ;; Simplified for demo due to type constraints
    
    (ok selected-jurors)
  )
)

;; Complete jury service
(define-public (complete-service 
    (case-id uint)
    (citizen principal)
    (performance-rating uint) ;; 1-10 scale
  )
  (let 
    (
      (citizen-info (unwrap! (map-get? citizens citizen) ERR_CITIZEN_NOT_FOUND))
      (case-assignment (map-get? citizen-cases { citizen: citizen, case-id: case-id }))
    )
    (asserts! (is-admin tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-some case-assignment) ERR_NOT_AUTHORIZED)
    (asserts! (and (>= performance-rating u1) (<= performance-rating u10)) ERR_INVALID_AMOUNT)
    
    ;; Update citizen record
    (map-set citizens citizen 
      (merge citizen-info {
        total-cases-served: (+ (get total-cases-served citizen-info) u1),
        successful-verdicts: (if (>= performance-rating u6) 
          (+ (get successful-verdicts citizen-info) u1) 
          (get successful-verdicts citizen-info)
        ),
        current-cases: (if (> (get current-cases citizen-info) u0) 
          (- (get current-cases citizen-info) u1) 
          u0
        ),
        last-service-date: (some stacks-block-height),
        reputation-score: (calculate-new-reputation citizen performance-rating)
      })
    )
    
    ;; Update case assignment
    (map-set citizen-cases 
      { citizen: citizen, case-id: case-id }
      (merge (unwrap-panic case-assignment) {
        performance-rating: (some performance-rating)
      })
    )
    
    ;; Update global counter
    (var-set total-cases-served (+ (var-get total-cases-served) u1))
    
    (ok true)
  )
)

;; Distribute compensation to jury members
(define-public (distribute-compensation (case-id uint))
  (let 
    (
      (jury-pool (unwrap! (map-get? jury-pools case-id) ERR_INVALID_CASE_ID))
      (jurors (get jurors jury-pool))
      (compensation (get compensation-per-juror jury-pool))
    )
    (asserts! (is-admin tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-eq (get status jury-pool) "active") ERR_NOT_AUTHORIZED)
    
    ;; Note: In a real implementation, would pay each juror
    ;; Simplified for demo due to type constraints
    
    ;; Mark jury pool as completed
    (map-set jury-pools case-id 
      (merge jury-pool { status: "completed" })
    )
    
    (ok true)
  )
)

;; Add stake to increase eligibility
(define-public (add-stake (amount uint))
  (let 
    (
      (citizen-info (unwrap! (map-get? citizens tx-sender) ERR_CITIZEN_NOT_FOUND))
    )
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (get is-active citizen-info) ERR_NOT_AUTHORIZED)
    
    ;; Transfer additional stake
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update stake amount
    (map-set citizens tx-sender 
      (merge citizen-info {
        stake-amount: (+ (get stake-amount citizen-info) amount)
      })
    )
    
    (ok true)
  )
)

;; Set registration status (admin only)
(define-public (set-registration-status (open bool))
  (begin
    (asserts! (is-admin tx-sender) ERR_NOT_AUTHORIZED)
    (var-set registration-open open)
    (ok true)
  )
)

;; Add admin (contract owner only)
(define-public (add-admin (admin principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (map-set admin-permissions admin true)
    (ok true)
  )
)

;; read only functions

;; Get citizen information
(define-read-only (get-citizen-info (citizen principal))
  (map-get? citizens citizen)
)

;; Get jury pool information
(define-read-only (get-jury-pool (case-id uint))
  (map-get? jury-pools case-id)
)

;; Get case assignment information
(define-read-only (get-case-assignment (citizen principal) (case-id uint))
  (map-get? citizen-cases { citizen: citizen, case-id: case-id })
)

;; Check if citizen is eligible for jury duty
(define-read-only (is-eligible-for-jury (citizen principal))
  (match (map-get? citizens citizen)
    citizen-info
    (and 
      (get is-active citizen-info)
      (get is-verified citizen-info)
      (>= (get reputation-score citizen-info) MIN_REPUTATION_SCORE)
      (< (get current-cases citizen-info) MAX_CONCURRENT_CASES)
      (>= (get stake-amount citizen-info) MIN_STAKE_AMOUNT)
    )
    false
  )
)

;; Check admin permissions
(define-read-only (is-admin (account principal))
  (or 
    (is-eq account CONTRACT_OWNER)
    (default-to false (map-get? admin-permissions account))
  )
)

;; Get total system statistics
(define-read-only (get-system-stats)
  {
    total-citizens: (var-get total-citizens),
    active-citizens: (var-get active-citizens),
    total-cases-served: (var-get total-cases-served),
    registration-open: (var-get registration-open),
    current-compensation-rate: (var-get jury-compensation-rate)
  }
)

;; Get eligible citizens count
(define-read-only (get-eligible-citizens-count)
  (len (get-eligible-citizens))
)

;; Check if registration is open
(define-read-only (is-registration-open)
  (var-get registration-open)
)

;; private functions

;; Get list of eligible citizens (simplified for demo)
(define-private (get-eligible-citizens)
  ;; In a real implementation, this would maintain a proper list of registered citizens
  ;; For demo purposes, return an empty list - in production would query all citizens
  (list)
)

;; Get all registered citizens (simplified for demo - in production would use a proper list)
(define-private (get-all-citizens)
  ;; This would be populated with actual citizen addresses in a real implementation
  (list)
)

;; Select random jurors from eligible pool
(define-private (select-random-jurors (eligible-citizens (list 1000 principal)) (count uint) (case-id uint))
  ;; Simplified random selection - in production would use VRF or similar
  (let 
    (
      (seed (+ (var-get random-seed) stacks-block-height case-id))
    )
    (var-set random-seed (+ seed u1))
    ;; Return first 'count' citizens for demo purposes
    (take count eligible-citizens)
  )
)

;; Calculate new reputation score based on performance
(define-private (calculate-new-reputation (citizen principal) (performance-rating uint))
  (let 
    (
      (citizen-info (unwrap-panic (map-get? citizens citizen)))
      (current-reputation (get reputation-score citizen-info))
    )
    (if (>= performance-rating u7)
      ;; Good performance - increase reputation
      (let ((new-rep (+ current-reputation (/ performance-rating u2))))
        (if (> new-rep u100) u100 new-rep)
      )
      ;; Poor performance - decrease reputation
      (if (> current-reputation REPUTATION_DECAY_RATE)
        (- current-reputation REPUTATION_DECAY_RATE)
        u0
      )
    )
  )
)

;; Update citizen record for jury service
(define-private (update-citizen-for-service (citizen principal))
  (let 
    (
      (citizen-info (unwrap-panic (map-get? citizens citizen)))
    )
    (map-set citizens citizen 
      (merge citizen-info {
        current-cases: (+ (get current-cases citizen-info) u1)
      })
    )
    true
  )
)

;; Record jury assignment
(define-private (record-jury-assignment (assignment-data { citizen: principal, case-id: uint }))
  (begin
    (map-set citizen-cases 
      { citizen: (get citizen assignment-data), case-id: (get case-id assignment-data) }
      {
        role: "juror",
        assigned-date: stacks-block-height,
        compensation-paid: false,
        performance-rating: none
      }
    )
    true
  )
)

;; Create case assignment data
(define-private (create-case-assignment (data { citizen: principal, case-id: uint }))
  data
)

;; Zip citizens with case ID
(define-private (zip-with-case-id (citizen-list (list 12 principal)) (case-id uint))
  (map create-citizen-case-pair citizen-list)
)

;; Create citizen-case pair
(define-private (create-citizen-case-pair (citizen principal))
  { citizen: citizen, case-id: u1 } ;; Simplified for demo
)

;; Pay juror compensation
(define-private (pay-juror-compensation (payment-data { citizen: principal, amount: uint, case-id: uint }))
  (let 
    (
      (citizen (get citizen payment-data))
      (amount (get amount payment-data))
      (case-id (get case-id payment-data))
    )
    ;; Transfer compensation from contract to juror
    (try! (as-contract (stx-transfer? amount tx-sender citizen)))
    
    ;; Mark compensation as paid
    (map-set citizen-cases 
      { citizen: citizen, case-id: case-id }
      (merge 
        (unwrap-panic (map-get? citizen-cases { citizen: citizen, case-id: case-id }))
        { compensation-paid: true }
      )
    )
    
    (ok true)
  )
)

;; Create compensation data
(define-private (create-compensation-data (data { citizen: principal, amount: uint, case-id: uint }))
  data
)

;; Zip jurors with compensation amounts
(define-private (zip-with-amounts (jurors (list 12 principal)) (amount uint) (case-id uint))
  (map create-compensation-pair jurors)
)

;; Create compensation pair
(define-private (create-compensation-pair (citizen principal))
  { citizen: citizen, amount: BASE_COMPENSATION, case-id: u1 } ;; Simplified for demo
)

;; Helper function to take first n elements (simplified)
(define-private (take (n uint) (items (list 1000 principal)))
  (list) ;; Simplified implementation for demo
)
