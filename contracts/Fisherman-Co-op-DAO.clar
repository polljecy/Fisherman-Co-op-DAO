(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_ALREADY_MEMBER (err u101))
(define-constant ERR_NOT_MEMBER (err u102))
(define-constant ERR_INSUFFICIENT_FUNDS (err u103))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u104))
(define-constant ERR_ALREADY_VOTED (err u105))
(define-constant ERR_VOTING_ENDED (err u106))
(define-constant ERR_VOTING_ACTIVE (err u107))
(define-constant ERR_INSUFFICIENT_QUOTA (err u108))
(define-constant ERR_INVALID_AMOUNT (err u109))

(define-data-var next-proposal-id uint u1)
(define-data-var total-quota uint u10000)
(define-data-var used-quota uint u0)
(define-data-var membership-fee uint u1000000)

(define-map members principal 
  {
    quota-allocation: uint,
    quota-used: uint,
    revenue-share: uint,
    join-block: uint,
    active: bool
  }
)

(define-map proposals uint
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    proposal-type: (string-ascii 20),
    amount: uint,
    recipient: (optional principal),
    votes-for: uint,
    votes-against: uint,
    voting-ends: uint,
    executed: bool,
    created-at: uint
  }
)

(define-map votes {proposal-id: uint, voter: principal} bool)

(define-public (join-coop)
  (let ((caller tx-sender))
    (asserts! (is-none (map-get? members caller)) ERR_ALREADY_MEMBER)
    (try! (stx-transfer? (var-get membership-fee) caller (as-contract tx-sender)))
    (map-set members caller
      {
        quota-allocation: u100,
        quota-used: u0,
        revenue-share: u0,
        join-block: stacks-block-height,
        active: true
      }
    )
    (ok true)
  )
)

(define-public (leave-coop)
  (let ((caller tx-sender))
    (asserts! (is-some (map-get? members caller)) ERR_NOT_MEMBER)
    (map-set members caller
      (merge (unwrap-panic (map-get? members caller))
        {active: false}
      )
    )
    (ok true)
  )
)

(define-public (use-quota (amount uint))
  (let (
    (caller tx-sender)
    (member-data (unwrap! (map-get? members caller) ERR_NOT_MEMBER))
  )
    (asserts! (get active member-data) ERR_NOT_AUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (<= (+ (get quota-used member-data) amount) (get quota-allocation member-data)) ERR_INSUFFICIENT_QUOTA)
    (asserts! (<= (+ (var-get used-quota) amount) (var-get total-quota)) ERR_INSUFFICIENT_QUOTA)
    
    (map-set members caller
      (merge member-data
        {quota-used: (+ (get quota-used member-data) amount)}
      )
    )
    (var-set used-quota (+ (var-get used-quota) amount))
    (ok amount)
  )
)

(define-public (distribute-revenue (total-revenue uint))
  (let ((caller tx-sender))
    (asserts! (is-eq caller CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (> total-revenue u0) ERR_INVALID_AMOUNT)
    (try! (stx-transfer? total-revenue caller (as-contract tx-sender)))
    (ok true)
  )
)

(define-public (create-proposal (title (string-ascii 100)) (description (string-ascii 500)) (proposal-type (string-ascii 20)) (amount uint) (recipient (optional principal)))
  (let (
    (caller tx-sender)
    (proposal-id (var-get next-proposal-id))
    (member-data (unwrap! (map-get? members caller) ERR_NOT_MEMBER))
  )
    (asserts! (get active member-data) ERR_NOT_AUTHORIZED)
    (map-set proposals proposal-id
      {
        proposer: caller,
        title: title,
        description: description,
        proposal-type: proposal-type,
        amount: amount,
        recipient: recipient,
        votes-for: u0,
        votes-against: u0,
        voting-ends: (+ stacks-block-height u144),
        executed: false,
        created-at: stacks-block-height
      }
    )
    (var-set next-proposal-id (+ proposal-id u1))
    (ok proposal-id)
  )
)

(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
  (let (
    (caller tx-sender)
    (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
    (member-data (unwrap! (map-get? members caller) ERR_NOT_MEMBER))
  )
    (asserts! (get active member-data) ERR_NOT_AUTHORIZED)
    (asserts! (< stacks-block-height (get voting-ends proposal)) ERR_VOTING_ENDED)
    (asserts! (is-none (map-get? votes {proposal-id: proposal-id, voter: caller})) ERR_ALREADY_VOTED)
    
    (map-set votes {proposal-id: proposal-id, voter: caller} vote-for)
    
    (if vote-for
      (map-set proposals proposal-id
        (merge proposal {votes-for: (+ (get votes-for proposal) u1)})
      )
      (map-set proposals proposal-id
        (merge proposal {votes-against: (+ (get votes-against proposal) u1)})
      )
    )
    (ok true)
  )
)

(define-public (execute-proposal (proposal-id uint))
  (let (
    (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
    (caller tx-sender)
  )
    (asserts! (>= stacks-block-height (get voting-ends proposal)) ERR_VOTING_ACTIVE)
    (asserts! (not (get executed proposal)) ERR_NOT_AUTHORIZED)
    (asserts! (> (get votes-for proposal) (get votes-against proposal)) ERR_NOT_AUTHORIZED)
    
    (map-set proposals proposal-id
      (merge proposal {executed: true})
    )
    
    (if (is-eq (get proposal-type proposal) "payment")
      (match (get recipient proposal)
        recipient (as-contract (stx-transfer? (get amount proposal) tx-sender recipient))
        (err u100)
      )
      (ok true)
    )
  )
)(define-public (update-quota-allocation (member principal) (new-allocation uint))
  (let (
    (caller tx-sender)
    (member-data (unwrap! (map-get? members member) ERR_NOT_MEMBER))
  )
    (asserts! (is-eq caller CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (map-set members member
      (merge member-data {quota-allocation: new-allocation})
    )
    (ok true)
  )
)

(define-public (set-total-quota (new-quota uint))
  (let ((caller tx-sender))
    (asserts! (is-eq caller CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (var-set total-quota new-quota)
    (ok true)
  )
)

(define-public (reset-quota-usage)
  (let ((caller tx-sender))
    (asserts! (is-eq caller CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (var-set used-quota u0)
    (ok true)
  )
)

(define-read-only (get-member-info (member principal))
  (map-get? members member)
)

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes {proposal-id: proposal-id, voter: voter})
)

(define-read-only (get-quota-info)
  {
    total-quota: (var-get total-quota),
    used-quota: (var-get used-quota),
    available-quota: (- (var-get total-quota) (var-get used-quota))
  }
)

(define-read-only (get-membership-fee)
  (var-get membership-fee)
)

(define-read-only (get-contract-balance)
  (stx-get-balance (as-contract tx-sender))
)

(define-read-only (is-member (address principal))
  (match (map-get? members address)
    member-data (get active member-data)
    false
  )
)
