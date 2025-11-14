;; StyleDAO - On-Chain Fashion Token Launchpad
;; A decentralized platform for sustainable fashion designers to launch tokens and manage campaigns

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-campaign-ended (err u105))
(define-constant err-campaign-not-ended (err u106))
(define-constant err-goal-not-met (err u107))
(define-constant err-unauthorized (err u108))
(define-constant err-already-voted (err u109))
(define-constant err-invalid-percentage (err u110))
(define-constant err-nothing-to-claim (err u111))
(define-constant err-insufficient-stake (err u112))
(define-constant err-no-stake-found (err u113))
(define-constant err-still-locked (err u114))

;; Data Variables
(define-data-var platform-fee-percentage uint u250) ;; 2.5% fee (250 basis points)
(define-data-var total-designers uint u0)
(define-data-var total-campaigns uint u0)
(define-data-var total-staked uint u0)
(define-data-var reward-pool uint u0)
(define-data-var proposal-counter uint u0)
(define-data-var min-stake-amount uint u1000000) ;; 1 STX minimum stake

;; Designer Registry
(define-map designers
  principal
  {
    designer-id: uint,
    name: (string-ascii 64),
    token-name: (string-ascii 32),
    token-symbol: (string-ascii 10),
    total-supply: uint,
    token-price: uint,
    sustainability-score: uint,
    total-raised: uint,
    registered-at: uint,
    active: bool
  }
)

;; Designer Token Balances
(define-map designer-token-balances
  { designer: principal, holder: principal }
  uint
)

;; Campaign Information
(define-map campaigns
  uint
  {
    campaign-id: uint,
    designer: principal,
    title: (string-ascii 128),
    funding-goal: uint,
    amount-raised: uint,
    token-allocation: uint,
    start-block: uint,
    end-block: uint,
    completed: bool,
    goal-met: bool
  }
)

;; Campaign Contributions
(define-map campaign-contributions
  { campaign-id: uint, contributor: principal }
  uint
)

;; Staking Information
(define-map stakes
  principal
  {
    amount: uint,
    staked-at: uint,
    last-claim: uint,
    total-rewards: uint
  }
)

;; Governance Proposals
(define-map proposals
  uint
  {
    proposal-id: uint,
    proposer: principal,
    title: (string-ascii 128),
    votes-for: uint,
    votes-against: uint,
    end-block: uint,
    executed: bool
  }
)

;; Proposal Votes Tracking
(define-map proposal-votes
  { proposal-id: uint, voter: principal }
  bool
)

;; Reward Balances
(define-map reward-balances
  principal
  uint
)

;; Designer ID to Principal Mapping
(define-map designer-id-to-principal
  uint
  principal
)

;; Private Functions

(define-private (calculate-platform-fee (amount uint))
  (/ (* amount (var-get platform-fee-percentage)) u10000)
)

(define-private (calculate-staking-reward (stake-amount uint) (blocks-staked uint))
  (let
    (
      (base-rate u5) ;; 0.05% per 100 blocks
      (reward (/ (* (* stake-amount base-rate) blocks-staked) u100000))
    )
    reward
  )
)

(define-private (update-sustainability-score (designer principal) (score-change int))
  (let
    (
      (designer-data (unwrap! (map-get? designers designer) err-not-found))
      (current-score (get sustainability-score designer-data))
      (new-score (if (< score-change 0)
                    (if (>= current-score (to-uint (* score-change -1)))
                        (- current-score (to-uint (* score-change -1)))
                        u0)
                    (+ current-score (to-uint score-change))))
    )
    (map-set designers designer
      (merge designer-data { sustainability-score: new-score })
    )
    (ok new-score)
  )
)

;; Public Functions

;; Launch a new designer token
(define-public (launch-designer-token 
  (name (string-ascii 64))
  (token-name (string-ascii 32))
  (token-symbol (string-ascii 10))
  (total-supply uint)
  (token-price uint)
)
  (let
    (
      (designer tx-sender)
      (designer-id (+ (var-get total-designers) u1))
    )
    (asserts! (is-none (map-get? designers designer)) err-already-exists)
    (asserts! (> total-supply u0) err-invalid-amount)
    (asserts! (> token-price u0) err-invalid-amount)
    
    (map-set designers designer
      {
        designer-id: designer-id,
        name: name,
        token-name: token-name,
        token-symbol: token-symbol,
        total-supply: total-supply,
        token-price: token-price,
        sustainability-score: u0,
        total-raised: u0,
        registered-at: stacks-block-height,
        active: true
      }
    )
    
    (map-set designer-id-to-principal designer-id designer)
    (map-set designer-token-balances { designer: designer, holder: designer } total-supply)
    (var-set total-designers designer-id)
    
    (ok designer-id)
  )
)

;; Create a fundraising campaign
(define-public (create-campaign
  (title (string-ascii 128))
  (funding-goal uint)
  (token-allocation uint)
  (duration uint)
)
  (let
    (
      (designer tx-sender)
      (campaign-id (+ (var-get total-campaigns) u1))
      (designer-data (unwrap! (map-get? designers designer) err-not-found))
      (designer-balance (default-to u0 (map-get? designer-token-balances { designer: designer, holder: designer })))
    )
    (asserts! (> funding-goal u0) err-invalid-amount)
    (asserts! (> token-allocation u0) err-invalid-amount)
    (asserts! (>= designer-balance token-allocation) err-insufficient-funds)
    (asserts! (> duration u0) err-invalid-amount)
    
    (map-set campaigns campaign-id
      {
        campaign-id: campaign-id,
        designer: designer,
        title: title,
        funding-goal: funding-goal,
        amount-raised: u0,
        token-allocation: token-allocation,
        start-block: stacks-block-height,
        end-block: (+ stacks-block-height duration),
        completed: false,
        goal-met: false
      }
    )
    
    (var-set total-campaigns campaign-id)
    
    (ok campaign-id)
  )
)

;; Contribute to a campaign
(define-public (contribute-to-campaign (campaign-id uint) (amount uint))
  (let
    (
      (contributor tx-sender)
      (campaign-data (unwrap! (map-get? campaigns campaign-id) err-not-found))
      (current-contribution (default-to u0 (map-get? campaign-contributions { campaign-id: campaign-id, contributor: contributor })))
      (new-amount-raised (+ (get amount-raised campaign-data) amount))
      (platform-fee (calculate-platform-fee amount))
      (net-amount (- amount platform-fee))
      (designer (get designer campaign-data))
      (designer-data (unwrap! (map-get? designers designer) err-not-found))
      (tokens-to-allocate (/ (* amount (get token-allocation campaign-data)) (get funding-goal campaign-data)))
      (designer-balance (default-to u0 (map-get? designer-token-balances { designer: designer, holder: designer })))
      (contributor-balance (default-to u0 (map-get? designer-token-balances { designer: designer, holder: contributor })))
    )
    (asserts! (< stacks-block-height (get end-block campaign-data)) err-campaign-ended)
    (asserts! (not (get completed campaign-data)) err-campaign-ended)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= designer-balance tokens-to-allocate) err-insufficient-funds)
    
    ;; Transfer STX from contributor
    (try! (stx-transfer? amount contributor (as-contract tx-sender)))
    
    ;; Update campaign data
    (map-set campaigns campaign-id
      (merge campaign-data 
        { 
          amount-raised: new-amount-raised,
          goal-met: (>= new-amount-raised (get funding-goal campaign-data))
        }
      )
    )
    
    ;; Update contribution tracking
    (map-set campaign-contributions 
      { campaign-id: campaign-id, contributor: contributor }
      (+ current-contribution amount)
    )
    
    ;; Transfer designer tokens to contributor
    (map-set designer-token-balances 
      { designer: designer, holder: designer }
      (- designer-balance tokens-to-allocate)
    )
    (map-set designer-token-balances 
      { designer: designer, holder: contributor }
      (+ contributor-balance tokens-to-allocate)
    )
    
    ;; Update designer's total raised
    (map-set designers designer
      (merge designer-data { total-raised: (+ (get total-raised designer-data) net-amount) })
    )
    
    ;; Add platform fee to reward pool
    (var-set reward-pool (+ (var-get reward-pool) platform-fee))
    
    (ok tokens-to-allocate)
  )
)

;; Complete a campaign
(define-public (complete-campaign (campaign-id uint))
  (let
    (
      (campaign-data (unwrap! (map-get? campaigns campaign-id) err-not-found))
      (designer (get designer campaign-data))
    )
    (asserts! (is-eq tx-sender designer) err-unauthorized)
    (asserts! (>= stacks-block-height (get end-block campaign-data)) err-campaign-not-ended)
    (asserts! (not (get completed campaign-data)) err-already-exists)
    
    (map-set campaigns campaign-id
      (merge campaign-data { completed: true })
    )
    
    ;; If goal met, increase sustainability score
    (if (get goal-met campaign-data)
      (begin
        (try! (update-sustainability-score designer 10))
        (ok true)
      )
      (ok true)
    )
  )
)

;; Stake tokens for governance rights
(define-public (stake-tokens (amount uint))
  (let
    (
      (staker tx-sender)
      (current-stake (default-to 
        { amount: u0, staked-at: u0, last-claim: u0, total-rewards: u0 }
        (map-get? stakes staker)
      ))
      (new-amount (+ (get amount current-stake) amount))
    )
    (asserts! (>= amount (var-get min-stake-amount)) err-insufficient-stake)
    
    ;; Transfer STX to contract
    (try! (stx-transfer? amount staker (as-contract tx-sender)))
    
    ;; Update stake record
    (map-set stakes staker
      {
        amount: new-amount,
        staked-at: (if (is-eq (get amount current-stake) u0) stacks-block-height (get staked-at current-stake)),
        last-claim: stacks-block-height,
        total-rewards: (get total-rewards current-stake)
      }
    )
    
    (var-set total-staked (+ (var-get total-staked) amount))
    
    (ok new-amount)
  )
)

;; Unstake tokens
(define-public (unstake-tokens (amount uint))
  (let
    (
      (staker tx-sender)
      (stake-data (unwrap! (map-get? stakes staker) err-no-stake-found))
      (staked-amount (get amount stake-data))
      (blocks-staked (- stacks-block-height (get last-claim stake-data)))
      (pending-rewards (calculate-staking-reward staked-amount blocks-staked))
    )
    (asserts! (>= staked-amount amount) err-insufficient-stake)
    (asserts! (>= (- stacks-block-height (get staked-at stake-data)) u144) err-still-locked) ;; ~1 day lock
    
    ;; Update stake record
    (if (is-eq staked-amount amount)
      (map-delete stakes staker)
      (map-set stakes staker
        (merge stake-data 
          { 
            amount: (- staked-amount amount),
            last-claim: stacks-block-height
          }
        )
      )
    )
    
    ;; Add pending rewards to reward balance
    (map-set reward-balances staker
      (+ (default-to u0 (map-get? reward-balances staker)) pending-rewards)
    )
    
    ;; Transfer STX back to staker
    (try! (as-contract (stx-transfer? amount tx-sender staker)))
    
    (var-set total-staked (- (var-get total-staked) amount))
    
    (ok amount)
  )
)

;; Claim staking rewards
(define-public (claim-staking-rewards)
  (let
    (
      (claimer tx-sender)
      (stake-data (unwrap! (map-get? stakes claimer) err-no-stake-found))
      (blocks-staked (- stacks-block-height (get last-claim stake-data)))
      (pending-rewards (calculate-staking-reward (get amount stake-data) blocks-staked))
    )
    (asserts! (> pending-rewards u0) err-nothing-to-claim)
    
    ;; Update last claim
    (map-set stakes claimer
      (merge stake-data 
        { 
          last-claim: stacks-block-height,
          total-rewards: (+ (get total-rewards stake-data) pending-rewards)
        }
      )
    )
    
    ;; Add to reward balance
    (map-set reward-balances claimer
      (+ (default-to u0 (map-get? reward-balances claimer)) pending-rewards)
    )
    
    (ok pending-rewards)
  )
)

;; Claim accumulated rewards
(define-public (claim-rewards)
  (let
    (
      (claimer tx-sender)
      (reward-amount (default-to u0 (map-get? reward-balances claimer)))
    )
    (asserts! (> reward-amount u0) err-nothing-to-claim)
    
    ;; Reset reward balance
    (map-delete reward-balances claimer)
    
    ;; Transfer rewards from reward pool
    (asserts! (>= (var-get reward-pool) reward-amount) err-insufficient-funds)
    (try! (as-contract (stx-transfer? reward-amount tx-sender claimer)))
    (var-set reward-pool (- (var-get reward-pool) reward-amount))
    
    (ok reward-amount)
  )
)

;; Create a governance proposal
(define-public (create-proposal (title (string-ascii 128)) (voting-duration uint))
  (let
    (
      (proposer tx-sender)
      (proposal-id (+ (var-get proposal-counter) u1))
      (stake-data (unwrap! (map-get? stakes proposer) err-no-stake-found))
    )
    (asserts! (>= (get amount stake-data) (var-get min-stake-amount)) err-insufficient-stake)
    (asserts! (> voting-duration u0) err-invalid-amount)
    
    (map-set proposals proposal-id
      {
        proposal-id: proposal-id,
        proposer: proposer,
        title: title,
        votes-for: u0,
        votes-against: u0,
        end-block: (+ stacks-block-height voting-duration),
        executed: false
      }
    )
    
    (var-set proposal-counter proposal-id)
    
    (ok proposal-id)
  )
)

;; Vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
  (let
    (
      (voter tx-sender)
      (proposal-data (unwrap! (map-get? proposals proposal-id) err-not-found))
      (stake-data (unwrap! (map-get? stakes voter) err-no-stake-found))
      (voting-power (get amount stake-data))
    )
    (asserts! (< stacks-block-height (get end-block proposal-data)) err-campaign-ended)
    (asserts! (is-none (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })) err-already-voted)
    (asserts! (> voting-power u0) err-insufficient-stake)
    
    ;; Record vote
    (map-set proposal-votes { proposal-id: proposal-id, voter: voter } true)
    
    ;; Update vote counts
    (if vote-for
      (map-set proposals proposal-id
        (merge proposal-data { votes-for: (+ (get votes-for proposal-data) voting-power) })
      )
      (map-set proposals proposal-id
        (merge proposal-data { votes-against: (+ (get votes-against proposal-data) voting-power) })
      )
    )
    
    (ok true)
  )
)

;; Update sustainability score (owner only)
(define-public (update-designer-sustainability (designer principal) (score-change int))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (update-sustainability-score designer score-change)
  )
)

;; Transfer designer tokens
(define-public (transfer-designer-tokens (designer principal) (amount uint) (recipient principal))
  (let
    (
      (sender tx-sender)
      (sender-balance (default-to u0 (map-get? designer-token-balances { designer: designer, holder: sender })))
      (recipient-balance (default-to u0 (map-get? designer-token-balances { designer: designer, holder: recipient })))
    )
    (asserts! (>= sender-balance amount) err-insufficient-funds)
    (asserts! (> amount u0) err-invalid-amount)
    
    (map-set designer-token-balances { designer: designer, holder: sender } (- sender-balance amount))
    (map-set designer-token-balances { designer: designer, holder: recipient } (+ recipient-balance amount))
    
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-designer-info (designer principal))
  (map-get? designers designer)
)

(define-read-only (get-designer-by-id (designer-id uint))
  (let
    (
      (designer-principal (map-get? designer-id-to-principal designer-id))
    )
    (match designer-principal
      principal-value (map-get? designers principal-value)
      none
    )
  )
)

(define-read-only (get-campaign-details (campaign-id uint))
  (map-get? campaigns campaign-id)
)

(define-read-only (get-contribution (campaign-id uint) (contributor principal))
  (map-get? campaign-contributions { campaign-id: campaign-id, contributor: contributor })
)

(define-read-only (get-staking-info (staker principal))
  (map-get? stakes staker)
)

(define-read-only (get-reward-balance (account principal))
  (ok (default-to u0 (map-get? reward-balances account)))
)

(define-read-only (get-total-staked)
  (ok (var-get total-staked))
)

(define-read-only (get-total-designers)
  (ok (var-get total-designers))
)

(define-read-only (get-total-campaigns)
  (ok (var-get total-campaigns))
)

(define-read-only (get-reward-pool)
  (ok (var-get reward-pool))
)

(define-read-only (get-platform-fee-percentage)
  (ok (var-get platform-fee-percentage))
)

(define-read-only (get-designer-token-balance (designer principal) (holder principal))
  (ok (default-to u0 (map-get? designer-token-balances { designer: designer, holder: holder })))
)

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-proposal-vote (proposal-id uint) (voter principal))
  (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (calculate-pending-rewards (staker principal))
  (match (map-get? stakes staker)
    stake-data 
      (let
        (
          (blocks-staked (- stacks-block-height (get last-claim stake-data)))
          (pending (calculate-staking-reward (get amount stake-data) blocks-staked))
        )
        (ok pending)
      )
    (ok u0)
  )
)

;; title: style-dao-launchpad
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

