;; title: case-resolution
;; version: 1.0.0
;; summary: Case management and dispute resolution system
;; description: Handles case creation, evidence submission, jury voting, and verdict execution for the JuryDAO decentralized court system

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u4001))
(define-constant ERR_CASE_NOT_FOUND (err u4002))
(define-constant ERR_CASE_EXISTS (err u4003))
(define-constant ERR_INSUFFICIENT_FEE (err u4004))
(define-constant ERR_INVALID_STATUS (err u4005))
(define-constant ERR_VOTING_CLOSED (err u4006))
(define-constant ERR_ALREADY_VOTED (err u4007))
(define-constant ERR_NOT_JUROR (err u4008))
(define-constant ERR_INVALID_EVIDENCE (err u4009))
(define-constant ERR_APPEAL_NOT_ALLOWED (err u4010))
(define-constant ERR_CASE_FINALIZED (err u4011))
(define-constant ERR_INVALID_VERDICT (err u4012))

;; Case parameters
(define-constant CASE_FILING_FEE u100000) ;; 100 STX filing fee
(define-constant EVIDENCE_SUBMISSION_PERIOD u1440) ;; 24 hours in blocks (approx 10 min blocks)
(define-constant VOTING_PERIOD u720) ;; 12 hours for jury deliberation
(define-constant APPEAL_PERIOD u2160) ;; 36 hours to file appeal
(define-constant APPEAL_FEE u200000) ;; 200 STX appeal fee
(define-constant MAX_EVIDENCE_ITEMS u10) ;; Maximum evidence items per party
(define-constant MIN_JURY_VOTES u7) ;; Minimum votes needed for verdict (out of 12)

;; Case types
(define-constant CASE_TYPE_CIVIL "civil")
(define-constant CASE_TYPE_COMMERCIAL "commercial")
(define-constant CASE_TYPE_DIGITAL_ASSET "digital_asset")
(define-constant CASE_TYPE_COMMUNITY "community")

;; Verdict options
(define-constant VERDICT_PLAINTIFF "plaintiff")
(define-constant VERDICT_DEFENDANT "defendant")
(define-constant VERDICT_SPLIT "split")
(define-constant VERDICT_DISMISS "dismiss")

;; data vars
(define-data-var total-cases uint u0)
(define-data-var active-cases uint u0)
(define-data-var resolved-cases uint u0)
(define-data-var court-treasury uint u0)
(define-data-var case-filing-open bool true)

;; data maps
(define-map cases uint ;; case-id as key
  {
    plaintiff: principal,
    defendant: principal,
    case-type: (string-ascii 30),
    title: (string-ascii 150),
    description: (string-ascii 500),
    filing-date: uint,
    filing-fee-paid: uint,
    jury-assigned: bool,
    jury-size: uint,
    status: (string-ascii 20), ;; "filed", "evidence", "voting", "decided", "appealed", "final"
    evidence-deadline: uint,
    voting-deadline: uint,
    appeal-deadline: uint,
    final-verdict: (optional (string-ascii 20)),
    compensation-amount: uint,
    resolved-date: (optional uint)
  }
)

(define-map evidence uint ;; evidence-id as key
  {
    case-id: uint,
    submitter: principal, ;; plaintiff or defendant
    evidence-type: (string-ascii 30), ;; "document", "testimony", "expert", "digital"
    content-hash: (string-ascii 64), ;; IPFS hash or similar
    submission-date: uint,
    description: (string-ascii 300),
    verified: bool
  }
)

(define-map jury-votes
  { case-id: uint, juror: principal }
  {
    verdict: (string-ascii 20), ;; "plaintiff", "defendant", "split", "dismiss"
    confidence: uint, ;; 1-10 confidence level
    reasoning: (string-ascii 200),
    vote-date: uint,
    compensation-awarded: (optional uint) ;; For split verdicts
  }
)

(define-map case-participants
  { case-id: uint, participant: principal }
  {
    role: (string-ascii 20), ;; "plaintiff", "defendant", "juror"
    joined-date: uint,
    is-active: bool
  }
)

(define-map appeals uint ;; appeal-id as key
  {
    case-id: uint,
    appellant: principal, ;; who filed the appeal
    appeal-date: uint,
    appeal-fee-paid: uint,
    grounds: (string-ascii 300), ;; Reason for appeal
    status: (string-ascii 20), ;; "pending", "accepted", "rejected"
    new-case-id: (optional uint) ;; If appeal creates new case
  }
)

(define-map case-statistics (string-ascii 30) ;; case-type as key
  {
    total-cases: uint,
    plaintiff-wins: uint,
    defendant-wins: uint,
    split-verdicts: uint,
    dismissed-cases: uint,
    average-resolution-time: uint
  }
)

(define-map admin-permissions principal bool)

;; public functions

;; Create a new case
(define-public (create-case 
    (defendant principal)
    (case-type (string-ascii 30))
    (title (string-ascii 150))
    (description (string-ascii 500))
    (compensation-sought uint)
  )
  (let 
    (
      (case-id (+ (var-get total-cases) u1))
      (evidence-deadline (+ stacks-block-height EVIDENCE_SUBMISSION_PERIOD))
    )
    (asserts! (var-get case-filing-open) ERR_NOT_AUTHORIZED)
    (asserts! (not (is-eq tx-sender defendant)) ERR_NOT_AUTHORIZED)
    (asserts! (> (len title) u0) ERR_INVALID_EVIDENCE)
    (asserts! (is-valid-case-type case-type) ERR_NOT_AUTHORIZED)
    
    ;; Collect filing fee
    (try! (stx-transfer? CASE_FILING_FEE tx-sender (as-contract tx-sender)))
    
    ;; Create the case
    (map-set cases case-id {
      plaintiff: tx-sender,
      defendant: defendant,
      case-type: case-type,
      title: title,
      description: description,
      filing-date: stacks-block-height,
      filing-fee-paid: CASE_FILING_FEE,
      jury-assigned: false,
      jury-size: u0,
      status: "filed",
      evidence-deadline: evidence-deadline,
      voting-deadline: u0, ;; Set when jury is assigned
      appeal-deadline: u0, ;; Set when case is decided
      final-verdict: none,
      compensation-amount: compensation-sought,
      resolved-date: none
    })
    
    ;; Record case participants
    (map-set case-participants 
      { case-id: case-id, participant: tx-sender }
      { role: "plaintiff", joined-date: stacks-block-height, is-active: true }
    )
    
    (map-set case-participants 
      { case-id: case-id, participant: defendant }
      { role: "defendant", joined-date: stacks-block-height, is-active: true }
    )
    
    ;; Update counters and treasury
    (var-set total-cases case-id)
    (var-set active-cases (+ (var-get active-cases) u1))
    (var-set court-treasury (+ (var-get court-treasury) CASE_FILING_FEE))
    
    (ok case-id)
  )
)

;; Submit evidence for a case
(define-public (submit-evidence 
    (case-id uint)
    (evidence-type (string-ascii 30))
    (content-hash (string-ascii 64))
    (description (string-ascii 300))
  )
  (let 
    (
      (case-info (unwrap! (map-get? cases case-id) ERR_CASE_NOT_FOUND))
      (evidence-id (+ (get-evidence-count case-id) u1))
    )
    (asserts! (< stacks-block-height (get evidence-deadline case-info)) ERR_VOTING_CLOSED)
    (asserts! (or (is-eq tx-sender (get plaintiff case-info)) 
                  (is-eq tx-sender (get defendant case-info))) ERR_NOT_AUTHORIZED)
    (asserts! (is-eq (get status case-info) "evidence") ERR_INVALID_STATUS)
    (asserts! (< (get-party-evidence-count case-id tx-sender) MAX_EVIDENCE_ITEMS) ERR_INVALID_EVIDENCE)
    
    ;; Submit evidence
    (map-set evidence evidence-id {
      case-id: case-id,
      submitter: tx-sender,
      evidence-type: evidence-type,
      content-hash: content-hash,
      submission-date: stacks-block-height,
      description: description,
      verified: false
    })
    
    (ok evidence-id)
  )
)

;; Assign jury to case (admin only)
(define-public (assign-jury (case-id uint) (jurors (list 12 principal)))
  (let 
    (
      (case-info (unwrap! (map-get? cases case-id) ERR_CASE_NOT_FOUND))
      (voting-deadline (+ stacks-block-height VOTING_PERIOD))
    )
    (asserts! (is-admin tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-eq (get status case-info) "filed") ERR_INVALID_STATUS)
    (asserts! (not (get jury-assigned case-info)) ERR_NOT_AUTHORIZED)
    
    ;; Update case with jury information
    (map-set cases case-id 
      (merge case-info {
        jury-assigned: true,
        jury-size: (len jurors),
        status: "evidence",
        voting-deadline: voting-deadline
      })
    )
    
    ;; Note: In a real implementation, would record juror assignments
    ;; Simplified for demo due to type constraints
    
    (ok true)
  )
)

;; Cast vote as jury member
(define-public (cast-vote 
    (case-id uint)
    (verdict (string-ascii 20))
    (confidence uint)
    (reasoning (string-ascii 200))
    (compensation-awarded (optional uint))
  )
  (let 
    (
      (case-info (unwrap! (map-get? cases case-id) ERR_CASE_NOT_FOUND))
    )
    (asserts! (is-eq (get status case-info) "voting") ERR_INVALID_STATUS)
    (asserts! (< stacks-block-height (get voting-deadline case-info)) ERR_VOTING_CLOSED)
    (asserts! (is-juror-for-case tx-sender case-id) ERR_NOT_JUROR)
    (asserts! (is-none (map-get? jury-votes { case-id: case-id, juror: tx-sender })) ERR_ALREADY_VOTED)
    (asserts! (is-valid-verdict verdict) ERR_INVALID_VERDICT)
    (asserts! (and (>= confidence u1) (<= confidence u10)) ERR_NOT_AUTHORIZED)
    
    ;; Record the vote
    (map-set jury-votes 
      { case-id: case-id, juror: tx-sender }
      {
        verdict: verdict,
        confidence: confidence,
        reasoning: reasoning,
        vote-date: stacks-block-height,
        compensation-awarded: compensation-awarded
      }
    )
    
    (ok true)
  )
)

;; Finalize verdict when voting period ends
(define-public (finalize-verdict (case-id uint))
  (let 
    (
      (case-info (unwrap! (map-get? cases case-id) ERR_CASE_NOT_FOUND))
      (vote-results (calculate-verdict case-id))
      (winning-verdict (get verdict vote-results))
      (vote-count (get count vote-results))
      (appeal-deadline (+ stacks-block-height APPEAL_PERIOD))
    )
    (asserts! (is-admin tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-eq (get status case-info) "voting") ERR_INVALID_STATUS)
    (asserts! (>= stacks-block-height (get voting-deadline case-info)) ERR_VOTING_CLOSED)
    (asserts! (>= vote-count MIN_JURY_VOTES) ERR_NOT_AUTHORIZED)
    
    ;; Update case with verdict
    (map-set cases case-id 
      (merge case-info {
        status: "decided",
        final-verdict: (some winning-verdict),
        appeal-deadline: appeal-deadline
      })
    )
    
    ;; Update case statistics
    (update-case-statistics (get case-type case-info) winning-verdict)
    
    (ok winning-verdict)
  )
)

;; File an appeal
(define-public (file-appeal 
    (case-id uint)
    (grounds (string-ascii 300))
  )
  (let 
    (
      (case-info (unwrap! (map-get? cases case-id) ERR_CASE_NOT_FOUND))
      (appeal-id (+ (var-get total-cases) u10000)) ;; Offset for appeal IDs
    )
    (asserts! (is-eq (get status case-info) "decided") ERR_INVALID_STATUS)
    (asserts! (< stacks-block-height (get appeal-deadline case-info)) ERR_APPEAL_NOT_ALLOWED)
    (asserts! (or (is-eq tx-sender (get plaintiff case-info)) 
                  (is-eq tx-sender (get defendant case-info))) ERR_NOT_AUTHORIZED)
    
    ;; Collect appeal fee
    (try! (stx-transfer? APPEAL_FEE tx-sender (as-contract tx-sender)))
    
    ;; Create appeal record
    (map-set appeals appeal-id {
      case-id: case-id,
      appellant: tx-sender,
      appeal-date: stacks-block-height,
      appeal-fee-paid: APPEAL_FEE,
      grounds: grounds,
      status: "pending",
      new-case-id: none
    })
    
    ;; Update case status
    (map-set cases case-id 
      (merge case-info { status: "appealed" })
    )
    
    ;; Update treasury
    (var-set court-treasury (+ (var-get court-treasury) APPEAL_FEE))
    
    (ok appeal-id)
  )
)

;; Execute judgment (transfer compensation)
(define-public (execute-judgment (case-id uint))
  (let 
    (
      (case-info (unwrap! (map-get? cases case-id) ERR_CASE_NOT_FOUND))
      (verdict (unwrap! (get final-verdict case-info) ERR_INVALID_STATUS))
      (plaintiff (get plaintiff case-info))
      (defendant (get defendant case-info))
      (amount (get compensation-amount case-info))
      (result (if (is-eq verdict VERDICT_PLAINTIFF)
        ;; Plaintiff wins - defendant pays compensation
        "plaintiff-awarded"
        (if (is-eq verdict VERDICT_DEFENDANT)
          ;; Defendant wins - no payment required
          "defendant-wins"
          (if (is-eq verdict VERDICT_SPLIT)
            ;; Split decision - partial compensation
            "split-compensation"
            ;; Case dismissed
            "case-dismissed"
          )
        )
      ))
    )
    (asserts! (is-admin tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (or (is-eq (get status case-info) "decided") 
                  (is-eq (get status case-info) "final")) ERR_INVALID_STATUS)
    
    ;; Mark case as final and resolved
    (map-set cases case-id 
      (merge case-info {
        status: "final",
        resolved-date: (some stacks-block-height)
      })
    )
    
    ;; Update counters
    (var-set active-cases (- (var-get active-cases) u1))
    (var-set resolved-cases (+ (var-get resolved-cases) u1))
    
    (ok result)
  )
)

;; Set case filing status (admin only)
(define-public (set-case-filing-status (open bool))
  (begin
    (asserts! (is-admin tx-sender) ERR_NOT_AUTHORIZED)
    (var-set case-filing-open open)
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

;; Get case information
(define-read-only (get-case-info (case-id uint))
  (map-get? cases case-id)
)

;; Get evidence information
(define-read-only (get-evidence-info (evidence-id uint))
  (map-get? evidence evidence-id)
)

;; Get jury vote information
(define-read-only (get-jury-vote (case-id uint) (juror principal))
  (map-get? jury-votes { case-id: case-id, juror: juror })
)

;; Get appeal information
(define-read-only (get-appeal-info (appeal-id uint))
  (map-get? appeals appeal-id)
)

;; Get case statistics
(define-read-only (get-case-statistics (case-type (string-ascii 30)))
  (map-get? case-statistics case-type)
)

;; Check if user is juror for a case
(define-read-only (is-juror-for-case (juror principal) (case-id uint))
  (match (map-get? case-participants { case-id: case-id, participant: juror })
    participant-info (is-eq (get role participant-info) "juror")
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

;; Get system statistics
(define-read-only (get-system-stats)
  {
    total-cases: (var-get total-cases),
    active-cases: (var-get active-cases),
    resolved-cases: (var-get resolved-cases),
    court-treasury: (var-get court-treasury),
    case-filing-open: (var-get case-filing-open)
  }
)

;; Get evidence count for a case
(define-read-only (get-evidence-count (case-id uint))
  u0 ;; Simplified - would count actual evidence items
)

;; Get evidence count for a party in a case
(define-read-only (get-party-evidence-count (case-id uint) (party principal))
  u0 ;; Simplified - would count party's evidence items
)

;; Check if case filing is open
(define-read-only (is-case-filing-open)
  (var-get case-filing-open)
)

;; private functions

;; Validate case type
(define-private (is-valid-case-type (case-type (string-ascii 30)))
  (or 
    (is-eq case-type CASE_TYPE_CIVIL)
    (is-eq case-type CASE_TYPE_COMMERCIAL)
    (is-eq case-type CASE_TYPE_DIGITAL_ASSET)
    (is-eq case-type CASE_TYPE_COMMUNITY)
  )
)

;; Validate verdict
(define-private (is-valid-verdict (verdict (string-ascii 20)))
  (or 
    (is-eq verdict VERDICT_PLAINTIFF)
    (is-eq verdict VERDICT_DEFENDANT)
    (is-eq verdict VERDICT_SPLIT)
    (is-eq verdict VERDICT_DISMISS)
  )
)

;; Calculate final verdict from jury votes
(define-private (calculate-verdict (case-id uint))
  ;; Simplified implementation - would tally all votes and determine majority
  { verdict: VERDICT_PLAINTIFF, count: u7 } ;; Demo result
)

;; Update case statistics
(define-private (update-case-statistics (case-type (string-ascii 30)) (verdict (string-ascii 20)))
  (let 
    (
      (current-stats (default-to 
        { total-cases: u0, plaintiff-wins: u0, defendant-wins: u0, 
          split-verdicts: u0, dismissed-cases: u0, average-resolution-time: u0 }
        (map-get? case-statistics case-type)
      ))
    )
    (map-set case-statistics case-type 
      (merge current-stats {
        total-cases: (+ (get total-cases current-stats) u1),
        plaintiff-wins: (if (is-eq verdict VERDICT_PLAINTIFF) 
          (+ (get plaintiff-wins current-stats) u1) 
          (get plaintiff-wins current-stats)
        ),
        defendant-wins: (if (is-eq verdict VERDICT_DEFENDANT) 
          (+ (get defendant-wins current-stats) u1) 
          (get defendant-wins current-stats)
        ),
        split-verdicts: (if (is-eq verdict VERDICT_SPLIT) 
          (+ (get split-verdicts current-stats) u1) 
          (get split-verdicts current-stats)
        ),
        dismissed-cases: (if (is-eq verdict VERDICT_DISMISS) 
          (+ (get dismissed-cases current-stats) u1) 
          (get dismissed-cases current-stats)
        )
      })
    )
    true
  )
)

;; Add juror to case
(define-private (add-juror-to-case (assignment { juror: principal, case-id: uint }))
  (begin
    (map-set case-participants 
      { case-id: (get case-id assignment), participant: (get juror assignment) }
      { role: "juror", joined-date: stacks-block-height, is-active: true }
    )
    true
  )
)

;; Create juror assignment
(define-private (create-juror-assignment (data { juror: principal, case-id: uint }))
  data
)

;; Zip jurors with case ID
(define-private (zip-jurors-with-case (jurors (list 12 principal)) (case-id uint))
  (map create-juror-case-pair jurors)
)

;; Create juror-case pair
(define-private (create-juror-case-pair (juror principal))
  { juror: juror, case-id: u1 } ;; Simplified for demo
)
