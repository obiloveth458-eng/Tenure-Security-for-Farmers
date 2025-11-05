;; Community Arbitration Contract
;; Local council rulings with appeal windows
;; Decentralized land dispute resolution system

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-not-authorized (err u200))
(define-constant err-dispute-not-found (err u201))
(define-constant err-already-voted (err u202))
(define-constant err-dispute-closed (err u203))
(define-constant err-appeal-window-closed (err u204))
(define-constant err-not-arbitrator (err u205))
(define-constant err-already-ruled (err u206))
(define-constant err-insufficient-votes (err u207))

;; Dispute status constants
(define-constant status-open u1)
(define-constant status-under-review u2)
(define-constant status-ruled u3)
(define-constant status-appealed u4)
(define-constant status-final u5)

;; Appeal window in blocks (approximately 30 days)
(define-constant appeal-window-blocks u4320)

;; Data Variables
(define-data-var dispute-counter uint u0)
(define-data-var arbitrator-count uint u0)

;; Data Maps

;; Main dispute storage
(define-map disputes
  { dispute-id: uint }
  {
    complainant: principal,
    defendant: principal,
    parcel-id: (string-ascii 50),
    description: (string-ascii 300),
    filed-at: uint,
    status: uint,
    ruling: (optional (string-ascii 300)),
    ruled-at: (optional uint)
  }
)

;; Evidence submissions
(define-map evidence
  { dispute-id: uint, evidence-index: uint }
  {
    submitter: principal,
    evidence-hash: (string-ascii 64),
    description: (string-ascii 200),
    submitted-at: uint
  }
)

(define-map evidence-count
  { dispute-id: uint }
  { count: uint }
)

;; Authorized arbitrators (council members)
(define-map arbitrators
  { arbitrator: principal }
  {
    authorized: bool,
    authorized-at: uint,
    region: (string-ascii 50)
  }
)

;; Arbitrator votes on disputes
(define-map votes
  { dispute-id: uint, arbitrator: principal }
  {
    vote: (string-ascii 20),
    reasoning: (string-ascii 200),
    voted-at: uint
  }
)

(define-map vote-count
  { dispute-id: uint }
  { for-complainant: uint, for-defendant: uint, abstain: uint }
)

;; Appeal tracking
(define-map appeals
  { dispute-id: uint }
  {
    appellant: principal,
    appeal-reason: (string-ascii 300),
    filed-at: uint,
    appeal-deadline: uint,
    resolved: bool
  }
)

;; Dispute history per parcel
(define-map parcel-dispute-history
  { parcel-id: (string-ascii 50), history-index: uint }
  { dispute-id: uint }
)

(define-map parcel-dispute-count
  { parcel-id: (string-ascii 50) }
  { count: uint }
)

;; Private Functions

(define-private (is-authorized-arbitrator (arbitrator principal))
  (default-to false (get authorized (map-get? arbitrators { arbitrator: arbitrator })))
)

(define-private (has-voted (dispute-id uint) (arbitrator principal))
  (is-some (map-get? votes { dispute-id: dispute-id, arbitrator: arbitrator }))
)

(define-private (is-dispute-open (dispute-id uint))
  (match (map-get? disputes { dispute-id: dispute-id })
    dispute (or (is-eq (get status dispute) status-open) (is-eq (get status dispute) status-under-review))
    false
  )
)

;; Public Functions

;; Authorize arbitrator (council member)
(define-public (authorize-arbitrator (arbitrator principal) (region (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (map-set arbitrators
      { arbitrator: arbitrator }
      {
        authorized: true,
        authorized-at: stacks-block-height,
        region: region
      }
    )
    (var-set arbitrator-count (+ (var-get arbitrator-count) u1))
    (ok true)
  )
)

;; Revoke arbitrator authorization
(define-public (revoke-arbitrator (arbitrator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (match (map-get? arbitrators { arbitrator: arbitrator })
      arb-data
        (begin
          (map-set arbitrators
            { arbitrator: arbitrator }
            (merge arb-data { authorized: false })
          )
          (var-set arbitrator-count (- (var-get arbitrator-count) u1))
          (ok true)
        )
      err-not-authorized
    )
  )
)

;; File new land dispute
(define-public (file-dispute
  (defendant principal)
  (parcel-id (string-ascii 50))
  (description (string-ascii 300)))
  (let
    (
      (dispute-id (var-get dispute-counter))
      (history-index (default-to u0 (get count (map-get? parcel-dispute-count { parcel-id: parcel-id }))))
    )
    (map-set disputes
      { dispute-id: dispute-id }
      {
        complainant: tx-sender,
        defendant: defendant,
        parcel-id: parcel-id,
        description: description,
        filed-at: stacks-block-height,
        status: status-open,
        ruling: none,
        ruled-at: none
      }
    )
    (map-set evidence-count { dispute-id: dispute-id } { count: u0 })
    (map-set vote-count { dispute-id: dispute-id } { for-complainant: u0, for-defendant: u0, abstain: u0 })
    (map-set parcel-dispute-history
      { parcel-id: parcel-id, history-index: history-index }
      { dispute-id: dispute-id }
    )
    (map-set parcel-dispute-count
      { parcel-id: parcel-id }
      { count: (+ history-index u1) }
    )
    (var-set dispute-counter (+ dispute-id u1))
    (ok dispute-id)
  )
)

;; Submit evidence for dispute
(define-public (submit-evidence
  (dispute-id uint)
  (evidence-hash (string-ascii 64))
  (description (string-ascii 200)))
  (let
    (
      (evidence-index (default-to u0 (get count (map-get? evidence-count { dispute-id: dispute-id }))))
      (dispute-info (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-dispute-not-found))
    )
    (asserts! (or (is-eq tx-sender (get complainant dispute-info)) (is-eq tx-sender (get defendant dispute-info))) err-not-authorized)
    (asserts! (is-dispute-open dispute-id) err-dispute-closed)
    (map-set evidence
      { dispute-id: dispute-id, evidence-index: evidence-index }
      {
        submitter: tx-sender,
        evidence-hash: evidence-hash,
        description: description,
        submitted-at: stacks-block-height
      }
    )
    (map-set evidence-count { dispute-id: dispute-id } { count: (+ evidence-index u1) })
    (ok evidence-index)
  )
)

;; Arbitrator casts vote
(define-public (cast-vote
  (dispute-id uint)
  (vote (string-ascii 20))
  (reasoning (string-ascii 200)))
  (let
    (
      (vote-counts (unwrap! (map-get? vote-count { dispute-id: dispute-id }) err-dispute-not-found))
    )
    (asserts! (is-authorized-arbitrator tx-sender) err-not-arbitrator)
    (asserts! (is-dispute-open dispute-id) err-dispute-closed)
    (asserts! (not (has-voted dispute-id tx-sender)) err-already-voted)
    (map-set votes
      { dispute-id: dispute-id, arbitrator: tx-sender }
      {
        vote: vote,
        reasoning: reasoning,
        voted-at: stacks-block-height
      }
    )
    (map-set vote-count
      { dispute-id: dispute-id }
      {
        for-complainant: (if (is-eq vote "complainant") (+ (get for-complainant vote-counts) u1) (get for-complainant vote-counts)),
        for-defendant: (if (is-eq vote "defendant") (+ (get for-defendant vote-counts) u1) (get for-defendant vote-counts)),
        abstain: (if (is-eq vote "abstain") (+ (get abstain vote-counts) u1) (get abstain vote-counts))
      }
    )
    (match (map-get? disputes { dispute-id: dispute-id })
      dispute (map-set disputes { dispute-id: dispute-id } (merge dispute { status: status-under-review }))
      false
    )
    (ok true)
  )
)

;; Finalize ruling after voting
(define-public (finalize-ruling (dispute-id uint) (ruling-text (string-ascii 300)))
  (let
    (
      (dispute-info (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-dispute-not-found))
      (vote-counts (unwrap! (map-get? vote-count { dispute-id: dispute-id }) err-dispute-not-found))
      (total-votes (+ (+ (get for-complainant vote-counts) (get for-defendant vote-counts)) (get abstain vote-counts)))
    )
    (asserts! (is-authorized-arbitrator tx-sender) err-not-arbitrator)
    (asserts! (is-dispute-open dispute-id) err-dispute-closed)
    (asserts! (>= total-votes u3) err-insufficient-votes)
    (map-set disputes
      { dispute-id: dispute-id }
      (merge dispute-info
        {
          status: status-ruled,
          ruling: (some ruling-text),
          ruled-at: (some stacks-block-height)
        }
      )
    )
    (ok true)
  )
)

;; File appeal
(define-public (file-appeal (dispute-id uint) (appeal-reason (string-ascii 300)))
  (let
    (
      (dispute-info (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-dispute-not-found))
      (appeal-deadline (+ stacks-block-height appeal-window-blocks))
    )
    (asserts! (is-eq (get status dispute-info) status-ruled) err-dispute-not-found)
    (asserts! (or (is-eq tx-sender (get complainant dispute-info)) (is-eq tx-sender (get defendant dispute-info))) err-not-authorized)
    (asserts! (< stacks-block-height (+ (unwrap! (get ruled-at dispute-info) err-dispute-not-found) appeal-window-blocks)) err-appeal-window-closed)
    (map-set appeals
      { dispute-id: dispute-id }
      {
        appellant: tx-sender,
        appeal-reason: appeal-reason,
        filed-at: stacks-block-height,
        appeal-deadline: appeal-deadline,
        resolved: false
      }
    )
    (map-set disputes { dispute-id: dispute-id } (merge dispute-info { status: status-appealed }))
    (ok true)
  )
)

;; Close appeal (finalize or escalate)
(define-public (close-appeal (dispute-id uint) (upheld bool))
  (let
    (
      (dispute-info (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-dispute-not-found))
      (appeal-info (unwrap! (map-get? appeals { dispute-id: dispute-id }) err-dispute-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (map-set appeals
      { dispute-id: dispute-id }
      (merge appeal-info { resolved: true })
    )
    (map-set disputes
      { dispute-id: dispute-id }
      (merge dispute-info { status: (if upheld status-ruled status-final) })
    )
    (ok true)
  )
)

;; Read-Only Functions

;; Get dispute details
(define-read-only (get-dispute-details (dispute-id uint))
  (ok (map-get? disputes { dispute-id: dispute-id }))
)

;; Get vote counts
(define-read-only (get-vote-counts (dispute-id uint))
  (ok (map-get? vote-count { dispute-id: dispute-id }))
)

;; Get arbitrator vote
(define-read-only (get-arbitrator-vote (dispute-id uint) (arbitrator principal))
  (ok (map-get? votes { dispute-id: dispute-id, arbitrator: arbitrator }))
)

;; Get evidence
(define-read-only (get-evidence (dispute-id uint) (evidence-index uint))
  (ok (map-get? evidence { dispute-id: dispute-id, evidence-index: evidence-index }))
)

;; Get evidence count
(define-read-only (get-evidence-count (dispute-id uint))
  (ok (default-to u0 (get count (map-get? evidence-count { dispute-id: dispute-id }))))
)

;; Get appeal details
(define-read-only (get-appeal-details (dispute-id uint))
  (ok (map-get? appeals { dispute-id: dispute-id }))
)

;; Check if appeal window is open
(define-read-only (is-appeal-window-open (dispute-id uint))
  (match (map-get? disputes { dispute-id: dispute-id })
    dispute
      (match (get ruled-at dispute)
        ruled-height
          (ok (< stacks-block-height (+ ruled-height appeal-window-blocks)))
        (ok false)
      )
    err-dispute-not-found
  )
)

;; Get ruling status
(define-read-only (get-ruling-status (dispute-id uint))
  (match (map-get? disputes { dispute-id: dispute-id })
    dispute (ok (get status dispute))
    err-dispute-not-found
  )
)

;; Get parcel dispute history
(define-read-only (get-parcel-dispute-history (parcel-id (string-ascii 50)) (history-index uint))
  (ok (map-get? parcel-dispute-history { parcel-id: parcel-id, history-index: history-index }))
)

;; Get total disputes
(define-read-only (get-total-disputes)
  (ok (var-get dispute-counter))
)

;; Get total arbitrators
(define-read-only (get-total-arbitrators)
  (ok (var-get arbitrator-count))
)

;; Check if authorized arbitrator
(define-read-only (is-arbitrator (arbitrator principal))
  (ok (is-authorized-arbitrator arbitrator))
)

;; title: community-arbitration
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

