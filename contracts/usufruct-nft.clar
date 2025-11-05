;; Usufruct NFT Contract
;; Time-bound, transferable land-use rights with geographic mapping
;; Enables farmers to secure land tenure and access credit

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-not-authorized (err u100))
(define-constant err-nft-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-expired (err u103))
(define-constant err-not-owner (err u104))
(define-constant err-collateralized (err u105))
(define-constant err-invalid-period (err u106))

;; Data Variables
(define-data-var nft-counter uint u0)

;; NFT Trait Implementation
(define-non-fungible-token usufruct-right uint)

;; Data Maps

;; Main usufruct NFT storage
(define-map usufruct-data
  { nft-id: uint }
  {
    parcel-id: (string-ascii 50),
    owner: principal,
    start-height: uint,
    end-height: uint,
    area-hectares: uint,
    land-type: (string-ascii 30),
    restrictions: (string-ascii 200)
  }
)

;; Geographic boundary data
(define-map parcel-boundaries
  { nft-id: uint }
  {
    latitude-north: int,
    latitude-south: int,
    longitude-east: int,
    longitude-west: int,
    elevation: int
  }
)

;; Collateral status for credit
(define-map collateral-status
  { nft-id: uint }
  {
    is-collateralized: bool,
    lender: (optional principal),
    loan-amount: uint,
    marked-at: uint
  }
)

;; Authorized issuers (land authorities)
(define-map authorized-issuers
  { issuer: principal }
  { authorized: bool, authorized-at: uint }
)

;; Transfer history
(define-map transfer-history
  { nft-id: uint, transfer-index: uint }
  {
    from-owner: principal,
    to-owner: principal,
    transfer-height: uint,
    reason: (string-ascii 100)
  }
)

(define-map transfer-count
  { nft-id: uint }
  { count: uint }
)

;; Private Functions

(define-private (is-authorized-issuer (issuer principal))
  (default-to false (get authorized (map-get? authorized-issuers { issuer: issuer })))
)

(define-private (is-nft-owner (nft-id uint) (account principal))
  (is-eq (some account) (nft-get-owner? usufruct-right nft-id))
)

(define-private (is-nft-expired (nft-id uint))
  (match (map-get? usufruct-data { nft-id: nft-id })
    data (>= stacks-block-height (get end-height data))
    true
  )
)

(define-private (is-nft-collateralized (nft-id uint))
  (match (map-get? collateral-status { nft-id: nft-id })
    status (get is-collateralized status)
    false
  )
)

;; Public Functions

;; Authorize land authority to issue usufruct NFTs
(define-public (authorize-issuer (issuer principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (ok (map-set authorized-issuers
      { issuer: issuer }
      { authorized: true, authorized-at: stacks-block-height }
    ))
  )
)

;; Revoke issuer authorization
(define-public (revoke-issuer (issuer principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (ok (map-set authorized-issuers
      { issuer: issuer }
      { authorized: false, authorized-at: stacks-block-height }
    ))
  )
)

;; Mint new usufruct NFT
(define-public (mint-usufruct
  (recipient principal)
  (parcel-id (string-ascii 50))
  (duration-blocks uint)
  (area-hectares uint)
  (land-type (string-ascii 30))
  (restrictions (string-ascii 200))
  (lat-north int)
  (lat-south int)
  (lon-east int)
  (lon-west int)
  (elevation int))
  (let
    (
      (nft-id (var-get nft-counter))
      (start-height stacks-block-height)
      (end-height (+ stacks-block-height duration-blocks))
    )
    (asserts! (is-authorized-issuer tx-sender) err-not-authorized)
    (asserts! (> duration-blocks u0) err-invalid-period)
    (try! (nft-mint? usufruct-right nft-id recipient))
    (map-set usufruct-data
      { nft-id: nft-id }
      {
        parcel-id: parcel-id,
        owner: recipient,
        start-height: start-height,
        end-height: end-height,
        area-hectares: area-hectares,
        land-type: land-type,
        restrictions: restrictions
      }
    )
    (map-set parcel-boundaries
      { nft-id: nft-id }
      {
        latitude-north: lat-north,
        latitude-south: lat-south,
        longitude-east: lon-east,
        longitude-west: lon-west,
        elevation: elevation
      }
    )
    (map-set collateral-status
      { nft-id: nft-id }
      { is-collateralized: false, lender: none, loan-amount: u0, marked-at: u0 }
    )
    (map-set transfer-count { nft-id: nft-id } { count: u0 })
    (var-set nft-counter (+ nft-id u1))
    (ok nft-id)
  )
)

;; Transfer usufruct to another party
(define-public (transfer-usufruct (nft-id uint) (recipient principal) (reason (string-ascii 100)))
  (let
    (
      (current-owner tx-sender)
      (transfer-index (default-to u0 (get count (map-get? transfer-count { nft-id: nft-id }))))
    )
    (asserts! (is-nft-owner nft-id current-owner) err-not-owner)
    (asserts! (not (is-nft-expired nft-id)) err-expired)
    (asserts! (not (is-nft-collateralized nft-id)) err-collateralized)
    (try! (nft-transfer? usufruct-right nft-id current-owner recipient))
    (map-set transfer-history
      { nft-id: nft-id, transfer-index: transfer-index }
      {
        from-owner: current-owner,
        to-owner: recipient,
        transfer-height: stacks-block-height,
        reason: reason
      }
    )
    (map-set transfer-count { nft-id: nft-id } { count: (+ transfer-index u1) })
    (match (map-get? usufruct-data { nft-id: nft-id })
      data (map-set usufruct-data { nft-id: nft-id } (merge data { owner: recipient }))
      false
    )
    (ok true)
  )
)

;; Extend usufruct period
(define-public (extend-usufruct (nft-id uint) (additional-blocks uint))
  (begin
    (asserts! (is-authorized-issuer tx-sender) err-not-authorized)
    (asserts! (> additional-blocks u0) err-invalid-period)
    (match (map-get? usufruct-data { nft-id: nft-id })
      data
        (ok (map-set usufruct-data
          { nft-id: nft-id }
          (merge data { end-height: (+ (get end-height data) additional-blocks) })
        ))
      err-nft-not-found
    )
  )
)

;; Update parcel boundaries (by issuer only)
(define-public (update-boundaries
  (nft-id uint)
  (lat-north int)
  (lat-south int)
  (lon-east int)
  (lon-west int)
  (elevation int))
  (begin
    (asserts! (is-authorized-issuer tx-sender) err-not-authorized)
    (match (map-get? parcel-boundaries { nft-id: nft-id })
      boundaries
        (ok (map-set parcel-boundaries
          { nft-id: nft-id }
          {
            latitude-north: lat-north,
            latitude-south: lat-south,
            longitude-east: lon-east,
            longitude-west: lon-west,
            elevation: elevation
          }
        ))
      err-nft-not-found
    )
  )
)

;; Mark NFT as collateral for loan
(define-public (mark-as-collateral (nft-id uint) (lender principal) (loan-amount uint))
  (begin
    (asserts! (is-nft-owner nft-id tx-sender) err-not-owner)
    (asserts! (not (is-nft-expired nft-id)) err-expired)
    (asserts! (not (is-nft-collateralized nft-id)) err-collateralized)
    (ok (map-set collateral-status
      { nft-id: nft-id }
      {
        is-collateralized: true,
        lender: (some lender),
        loan-amount: loan-amount,
        marked-at: stacks-block-height
      }
    ))
  )
)

;; Release collateral (by lender)
(define-public (release-collateral (nft-id uint))
  (let
    (
      (collateral-info (unwrap! (map-get? collateral-status { nft-id: nft-id }) err-nft-not-found))
    )
    (asserts! (is-eq (some tx-sender) (get lender collateral-info)) err-not-authorized)
    (ok (map-set collateral-status
      { nft-id: nft-id }
      { is-collateralized: false, lender: none, loan-amount: u0, marked-at: u0 }
    ))
  )
)

;; Revoke usufruct (by authority)
(define-public (revoke-usufruct (nft-id uint))
  (let
    (
      (current-owner (unwrap! (nft-get-owner? usufruct-right nft-id) err-nft-not-found))
    )
    (asserts! (is-authorized-issuer tx-sender) err-not-authorized)
    (try! (nft-burn? usufruct-right nft-id current-owner))
    (ok true)
  )
)

;; Read-Only Functions

;; Get usufruct details
(define-read-only (get-usufruct-details (nft-id uint))
  (ok (map-get? usufruct-data { nft-id: nft-id }))
)

;; Get parcel boundaries
(define-read-only (get-boundaries (nft-id uint))
  (ok (map-get? parcel-boundaries { nft-id: nft-id }))
)

;; Get NFT owner
(define-read-only (get-owner (nft-id uint))
  (ok (nft-get-owner? usufruct-right nft-id))
)

;; Check if usufruct is valid (not expired)
(define-read-only (is-valid (nft-id uint))
  (match (map-get? usufruct-data { nft-id: nft-id })
    data (ok (< stacks-block-height (get end-height data)))
    err-nft-not-found
  )
)

;; Get collateral status
(define-read-only (get-collateral-status (nft-id uint))
  (ok (map-get? collateral-status { nft-id: nft-id }))
)

;; Check if collateralized
(define-read-only (is-collateralized (nft-id uint))
  (ok (is-nft-collateralized nft-id))
)

;; Get expiration block height
(define-read-only (get-expiration (nft-id uint))
  (match (map-get? usufruct-data { nft-id: nft-id })
    data (ok (get end-height data))
    err-nft-not-found
  )
)

;; Get transfer history
(define-read-only (get-transfer-history (nft-id uint) (transfer-index uint))
  (ok (map-get? transfer-history { nft-id: nft-id, transfer-index: transfer-index }))
)

;; Get total transfer count
(define-read-only (get-transfer-count (nft-id uint))
  (ok (default-to u0 (get count (map-get? transfer-count { nft-id: nft-id }))))
)

;; Get total NFTs minted
(define-read-only (get-total-nfts)
  (ok (var-get nft-counter))
)

;; Check if account is authorized issuer
(define-read-only (is-issuer-authorized (issuer principal))
  (ok (is-authorized-issuer issuer))
)

;; title: usufruct-nft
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

