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
(define-constant ERR_REPUTATION_OVERFLOW (err u110))
(define-constant REPUTATION_DECAY_THRESHOLD u1000)
(define-constant REPUTATION_DECAY_AMOUNT u10)
(define-constant REPUTATION_PROPOSAL_BONUS u25)
(define-constant REPUTATION_VOTE_BONUS u10)
(define-constant REPUTATION_QUOTA_BONUS u5)

(define-constant ERR_CATCH_NOT_FOUND (err u113))
(define-constant ERR_ALREADY_VERIFIED (err u114))
(define-constant ERR_INVALID_QUALITY_SCORE (err u115))

(define-constant ERR_INVALID_DELEGATION_PERIOD (err u116))
(define-constant ERR_SELF_DELEGATION (err u117))
(define-constant ERR_NO_ACTIVE_DELEGATION (err u118))

(define-data-var next-catch-id uint u1)

(define-constant ERR_SEASON_CLOSED (err u111))
(define-constant ERR_INVALID_SEASON_DATES (err u112))

(define-constant ERR_CONTRACT_PAUSED (err u119))
(define-constant ERR_PAUSE_COOLDOWN_ACTIVE (err u120))
(define-constant MINIMUM_PAUSE_DURATION u144)

(define-data-var contract-paused bool false)
(define-data-var last-pause-block uint u0)
(define-data-var pause-initiated-at uint u0)

(define-data-var current-season-id uint u1)
(define-data-var season-open bool false)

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
)

(define-public (update-quota-allocation (member principal) (new-allocation uint))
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


(define-map member-reputation principal
  {
    current-reputation: uint,
    last-activity-block: uint,
    total-proposals-created: uint,
    total-votes-cast: uint,
    lifetime-reputation: uint
  }
)

(define-private (initialize-reputation (member principal))
  (if (is-none (map-get? member-reputation member))
    (map-set member-reputation member
      {
        current-reputation: u100,
        last-activity-block: stacks-block-height,
        total-proposals-created: u0,
        total-votes-cast: u0,
        lifetime-reputation: u100
      }
    )
    false
  )
)

(define-private (apply-reputation-decay (member principal))
  (match (map-get? member-reputation member)
    reputation-data
    (let ((blocks-since-activity (- stacks-block-height (get last-activity-block reputation-data))))
      (if (> blocks-since-activity REPUTATION_DECAY_THRESHOLD)
        (let ((decay-cycles (/ blocks-since-activity REPUTATION_DECAY_THRESHOLD))
              (total-decay (* decay-cycles REPUTATION_DECAY_AMOUNT))
              (new-reputation (if (> (get current-reputation reputation-data) total-decay)
                                (- (get current-reputation reputation-data) total-decay)
                                u0)))
          (map-set member-reputation member
            (merge reputation-data {current-reputation: new-reputation})
          )
        )
        false
      )
    )
    false
  )
)

(define-public (award-reputation-for-proposal (member principal))
  (begin
    (initialize-reputation member)
    (apply-reputation-decay member)
    (match (map-get? member-reputation member)
      reputation-data
      (let ((new-reputation (+ (get current-reputation reputation-data) REPUTATION_PROPOSAL_BONUS))
            (new-lifetime (+ (get lifetime-reputation reputation-data) REPUTATION_PROPOSAL_BONUS)))
        (asserts! (< new-reputation u1000000) ERR_REPUTATION_OVERFLOW)
        (map-set member-reputation member
          (merge reputation-data
            {
              current-reputation: new-reputation,
              last-activity-block: stacks-block-height,
              total-proposals-created: (+ (get total-proposals-created reputation-data) u1),
              lifetime-reputation: new-lifetime
            }
          )
        )
        (ok new-reputation)
      )
      (err u100)
    )
  )
)

(define-public (award-reputation-for-vote (member principal))
  (begin
    (initialize-reputation member)
    (apply-reputation-decay member)
    (match (map-get? member-reputation member)
      reputation-data
      (let ((new-reputation (+ (get current-reputation reputation-data) REPUTATION_VOTE_BONUS))
            (new-lifetime (+ (get lifetime-reputation reputation-data) REPUTATION_VOTE_BONUS)))
        (map-set member-reputation member
          (merge reputation-data
            {
              current-reputation: new-reputation,
              last-activity-block: stacks-block-height,
              total-votes-cast: (+ (get total-votes-cast reputation-data) u1),
              lifetime-reputation: new-lifetime
            }
          )
        )
        (ok new-reputation)
      )
      (err u100)
    )
  )
)

(define-read-only (get-member-reputation (member principal))
  (map-get? member-reputation member)
)

(define-read-only (get-reputation-leaderboard)
  (ok "Use off-chain indexing to query top reputation holders")
)


(define-map fishing-seasons uint
  {
    season-name: (string-ascii 50),
    start-block: uint,
    end-block: uint,
    quota-multiplier: uint,
    active: bool,
    created-by: principal
  }
)

(define-public (create-fishing-season (name (string-ascii 50)) (start-block uint) (end-block uint) (quota-multiplier uint))
  (let (
    (caller tx-sender)
    (season-id (var-get current-season-id))
  )
    (asserts! (is-eq caller CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (> end-block start-block) ERR_INVALID_SEASON_DATES)
    (asserts! (> quota-multiplier u0) ERR_INVALID_AMOUNT)
    (map-set fishing-seasons season-id
      {
        season-name: name,
        start-block: start-block,
        end-block: end-block,
        quota-multiplier: quota-multiplier,
        active: false,
        created-by: caller
      }
    )
    (var-set current-season-id (+ season-id u1))
    (ok season-id)
  )
)

(define-public (activate-season (season-id uint))
  (let (
    (caller tx-sender)
    (season-data (unwrap! (map-get? fishing-seasons season-id) ERR_PROPOSAL_NOT_FOUND))
  )
    (asserts! (is-eq caller CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (<= (get start-block season-data) stacks-block-height) ERR_INVALID_SEASON_DATES)
    (asserts! (> (get end-block season-data) stacks-block-height) ERR_INVALID_SEASON_DATES)
    (map-set fishing-seasons season-id
      (merge season-data {active: true})
    )
    (var-set season-open true)
    (try! (reset-quota-usage))
    (ok true)
  )
)

(define-public (close-current-season)
  (let ((caller tx-sender))
    (asserts! (is-eq caller CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (var-set season-open false)
    (ok true)
  )
)

(define-read-only (get-current-season-status)
  {
    season-open: (var-get season-open),
    current-block: stacks-block-height
  }
)

(define-read-only (get-season-info (season-id uint))
  (map-get? fishing-seasons season-id)
)

(define-read-only (is-fishing-allowed)
  (var-get season-open)
)

(define-map catch-logs uint
  {
    fisherman: principal,
    fish-type: (string-ascii 30),
    weight: uint,
    quota-used: uint,
    location: (string-ascii 50),
    catch-block: uint,
    verified: bool,
    quality-score: uint,
    verifier-count: uint
  }
)

(define-map quality-verifications {catch-id: uint, verifier: principal}
  {
    quality-rating: uint,
    verified-at: uint,
    notes: (string-ascii 100)
  }
)

(define-map member-catch-stats principal
  {
    total-catches: uint,
    total-weight: uint,
    average-quality: uint,
    verified-catches: uint
  }
)

(define-public (log-catch (fish-type (string-ascii 30)) (weight uint) (quota-used uint) (location (string-ascii 50)))
  (let (
    (caller tx-sender)
    (catch-id (var-get next-catch-id))
    (member-data (unwrap! (map-get? members caller) ERR_NOT_MEMBER))
  )
    (asserts! (get active member-data) ERR_NOT_AUTHORIZED)
    (asserts! (> weight u0) ERR_INVALID_AMOUNT)
    (asserts! (> quota-used u0) ERR_INVALID_AMOUNT)
    
    (map-set catch-logs catch-id
      {
        fisherman: caller,
        fish-type: fish-type,
        weight: weight,
        quota-used: quota-used,
        location: location,
        catch-block: stacks-block-height,
        verified: false,
        quality-score: u0,
        verifier-count: u0
      }
    )
    
    (let ((current-stats (default-to {total-catches: u0, total-weight: u0, average-quality: u0, verified-catches: u0} (map-get? member-catch-stats caller))))
      (map-set member-catch-stats caller
        {
          total-catches: (+ (get total-catches current-stats) u1),
          total-weight: (+ (get total-weight current-stats) weight),
          average-quality: (get average-quality current-stats),
          verified-catches: (get verified-catches current-stats)
        }
      )
    )
    
    (var-set next-catch-id (+ catch-id u1))
    (ok catch-id)
  )
)

(define-public (verify-catch-quality (catch-id uint) (quality-rating uint) (notes (string-ascii 100)))
  (let (
    (caller tx-sender)
    (catch-data (unwrap! (map-get? catch-logs catch-id) ERR_CATCH_NOT_FOUND))
    (member-data (unwrap! (map-get? members caller) ERR_NOT_MEMBER))
  )
    (asserts! (get active member-data) ERR_NOT_AUTHORIZED)
    (asserts! (not (is-eq caller (get fisherman catch-data))) ERR_NOT_AUTHORIZED)
    (asserts! (<= quality-rating u100) ERR_INVALID_QUALITY_SCORE)
    (asserts! (is-none (map-get? quality-verifications {catch-id: catch-id, verifier: caller})) ERR_ALREADY_VERIFIED)
    
    (map-set quality-verifications {catch-id: catch-id, verifier: caller}
      {
        quality-rating: quality-rating,
        verified-at: stacks-block-height,
        notes: notes
      }
    )
    
    (let ((new-verifier-count (+ (get verifier-count catch-data) u1))
          (new-quality-total (+ (* (get quality-score catch-data) (get verifier-count catch-data)) quality-rating))
          (new-average-quality (/ new-quality-total new-verifier-count)))
      (map-set catch-logs catch-id
        (merge catch-data
          {
            quality-score: new-average-quality,
            verifier-count: new-verifier-count,
            verified: (>= new-verifier-count u3)
          }
        )
      )
    )
    (ok true)
  )
)

(define-read-only (get-catch-log (catch-id uint))
  (map-get? catch-logs catch-id)
)

(define-read-only (get-member-catch-stats (member principal))
  (map-get? member-catch-stats member)
)

(define-read-only (get-catch-verification (catch-id uint) (verifier principal))
  (map-get? quality-verifications {catch-id: catch-id, verifier: verifier})
)


(define-map member-delegations principal
  {
    delegate: principal,
    expires-at-block: uint,
    can-vote: bool,
    can-use-quota: bool,
    delegated-at: uint
  }
)

(define-public (delegate-rights (delegate-to principal) (duration-blocks uint) (allow-voting bool) (allow-quota bool))
  (let (
    (caller tx-sender)
    (delegator-data (unwrap! (map-get? members caller) ERR_NOT_MEMBER))
    (delegate-data (unwrap! (map-get? members delegate-to) ERR_NOT_MEMBER))
  )
    (asserts! (get active delegator-data) ERR_NOT_AUTHORIZED)
    (asserts! (get active delegate-data) ERR_NOT_AUTHORIZED)
    (asserts! (not (is-eq caller delegate-to)) ERR_SELF_DELEGATION)
    (asserts! (> duration-blocks u0) ERR_INVALID_DELEGATION_PERIOD)
    
    (map-set member-delegations caller
      {
        delegate: delegate-to,
        expires-at-block: (+ stacks-block-height duration-blocks),
        can-vote: allow-voting,
        can-use-quota: allow-quota,
        delegated-at: stacks-block-height
      }
    )
    (ok true)
  )
)

(define-public (revoke-delegation)
  (let ((caller tx-sender))
    (asserts! (is-some (map-get? member-delegations caller)) ERR_NO_ACTIVE_DELEGATION)
    (map-delete member-delegations caller)
    (ok true)
  )
)

(define-public (vote-as-delegate (delegator principal) (proposal-id uint) (vote-for bool))
  (let (
    (caller tx-sender)
    (delegation (unwrap! (map-get? member-delegations delegator) ERR_NO_ACTIVE_DELEGATION))
    (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
  )
    (asserts! (is-eq caller (get delegate delegation)) ERR_NOT_AUTHORIZED)
    (asserts! (< stacks-block-height (get expires-at-block delegation)) ERR_VOTING_ENDED)
    (asserts! (get can-vote delegation) ERR_NOT_AUTHORIZED)
    (asserts! (< stacks-block-height (get voting-ends proposal)) ERR_VOTING_ENDED)
    (asserts! (is-none (map-get? votes {proposal-id: proposal-id, voter: delegator})) ERR_ALREADY_VOTED)
    
    (map-set votes {proposal-id: proposal-id, voter: delegator} vote-for)
    
    (if vote-for
      (map-set proposals proposal-id (merge proposal {votes-for: (+ (get votes-for proposal) u1)}))
      (map-set proposals proposal-id (merge proposal {votes-against: (+ (get votes-against proposal) u1)}))
    )
    (ok true)
  )
)

(define-read-only (get-delegation (member principal))
  (match (map-get? member-delegations member)
    delegation (if (>= stacks-block-height (get expires-at-block delegation))
                 none
                 (some delegation))
    none
  )
)

(define-read-only (is-active-delegate (delegator principal) (potential-delegate principal))
  (match (get-delegation delegator)
    delegation (is-eq (get delegate delegation) potential-delegate)
    false
  )
)

(define-public (emergency-pause)
  (let ((caller tx-sender))
    (asserts! (is-eq caller CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
    (var-set contract-paused true)
    (var-set pause-initiated-at stacks-block-height)
    (ok true)
  )
)

(define-public (resume-operations)
  (let (
    (caller tx-sender)
    (blocks-since-pause (- stacks-block-height (var-get pause-initiated-at)))
  )
    (asserts! (is-eq caller CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (var-get contract-paused) ERR_NOT_AUTHORIZED)
    (asserts! (>= blocks-since-pause MINIMUM_PAUSE_DURATION) ERR_PAUSE_COOLDOWN_ACTIVE)
    (var-set contract-paused false)
    (var-set last-pause-block stacks-block-height)
    (ok true)
  )
)

(define-read-only (get-pause-status)
  {
    is-paused: (var-get contract-paused),
    pause-initiated-at: (var-get pause-initiated-at),
    blocks-until-resume: (if (var-get contract-paused)
                            (let ((elapsed (- stacks-block-height (var-get pause-initiated-at))))
                              (if (>= elapsed MINIMUM_PAUSE_DURATION)
                                u0
                                (- MINIMUM_PAUSE_DURATION elapsed)))
                            u0),
    last-pause-block: (var-get last-pause-block)
  }
)

(define-private (check-not-paused)
  (ok (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED))
)