;; TruthNet - Blockchain Journalism Verification System
;; A decentralized platform for combating misinformation through community-driven verification

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-INPUT (err u103))
(define-constant ERR-INSUFFICIENT-BALANCE (err u104))
(define-constant ERR-VERIFICATION-CLOSED (err u105))
(define-constant ERR-ALREADY-VOTED (err u106))
(define-constant ERR-INVALID-RATING (err u107))

(define-constant VERIFICATION-PERIOD u1008) ;; ~1 week in blocks
(define-constant MIN-REPUTATION u50)
(define-constant VERIFICATION-COST u1000000) ;; 1 STX in microSTX
(define-constant VERIFICATION-REWARD u500000) ;; 0.5 STX reward for accurate verification

;; Data structures
(define-map journalists
  principal
  {
    name: (string-ascii 64),
    organization: (string-ascii 64),
    credentials: (string-ascii 128),
    reputation-score: uint,
    articles-published: uint,
    accuracy-rating: uint,
    registration-block: uint,
    verified-credentials: bool,
    active: bool
  }
)

(define-map articles
  uint
  {
    journalist: principal,
    title: (string-ascii 128),
    content-hash: (buff 32),
    publication-date: uint,
    category: (string-ascii 32),
    sources: (list 5 (string-ascii 128)),
    verification-status: (string-ascii 16),
    verification-score: uint,
    total-votes: uint,
    positive-votes: uint,
    verification-deadline: uint,
    reward-claimed: bool
  }
)

(define-map article-verifications
  { article-id: uint, verifier: principal }
  {
    vote: bool,
    confidence: uint,
    timestamp: uint,
    evidence: (string-ascii 256),
    reward-eligible: bool
  }
)

(define-map article-ratings
  { article-id: uint, reader: principal }
  {
    rating: uint,
    trust-score: uint,
    timestamp: uint,
    comment: (optional (string-ascii 128))
  }
)

(define-map reputation-history
  { journalist: principal, block-height: uint }
  {
    score: uint,
    reason: (string-ascii 64),
    change: int
  }
)

;; Data variables
(define-data-var article-counter uint u0)
(define-data-var total-journalists uint u0)
(define-data-var platform-fee uint u100000) ;; 0.1 STX
(define-data-var verification-threshold uint u3) ;; Minimum votes needed

;; Read-only functions

(define-read-only (get-journalist (journalist principal))
  (map-get? journalists journalist)
)

(define-read-only (get-article (article-id uint))
  (map-get? articles article-id)
)

(define-read-only (get-article-verification (article-id uint) (verifier principal))
  (map-get? article-verifications { article-id: article-id, verifier: verifier })
)

(define-read-only (get-article-rating (article-id uint) (reader principal))
  (map-get? article-ratings { article-id: article-id, reader: reader })
)

(define-read-only (get-journalist-reputation (journalist principal))
  (match (get-journalist journalist)
    journalist-data (ok (get reputation-score journalist-data))
    ERR-NOT-FOUND
  )
)

(define-read-only (get-article-verification-status (article-id uint))
  (match (get-article article-id)
    article-data
    (let
      (
        (total-votes (get total-votes article-data))
        (positive-votes (get positive-votes article-data))
        (verification-score (get verification-score article-data))
        (deadline (get verification-deadline article-data))
      )
      (ok {
        verification-status: (get verification-status article-data),
        verification-score: verification-score,
        total-votes: total-votes,
        positive-votes: positive-votes,
        is-verified: (>= verification-score u70),
        verification-active: (< stacks-block-height deadline)
      })
    )
    ERR-NOT-FOUND
  )
)

(define-read-only (calculate-trust-score (positive-votes uint) (total-votes uint))
  (if (is-eq total-votes u0)
    u0
    (* (/ (* positive-votes u100) total-votes) u1)
  )
)

;; Public functions

(define-public (register-journalist (name (string-ascii 64)) (organization (string-ascii 64)) (credentials (string-ascii 128)))
  (let
    (
      (journalist tx-sender)
      (existing (get-journalist journalist))
    )
    (asserts! (is-none existing) ERR-ALREADY-EXISTS)
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (asserts! (> (len organization) u0) ERR-INVALID-INPUT)
    
    (try! (stx-transfer? VERIFICATION-COST tx-sender CONTRACT-OWNER))
    
    (map-set journalists
      journalist
      {
        name: name,
        organization: organization,
        credentials: credentials,
        reputation-score: u100,
        articles-published: u0,
        accuracy-rating: u0,
        registration-block: stacks-block-height,
        verified-credentials: false,
        active: true
      }
    )
    
    (var-set total-journalists (+ (var-get total-journalists) u1))
    (ok true)
  )
)

(define-public (submit-article 
  (title (string-ascii 128)) 
  (content-hash (buff 32)) 
  (category (string-ascii 32))
  (sources (list 5 (string-ascii 128)))
  )
  (let
    (
      (journalist tx-sender)
      (journalist-data (unwrap! (get-journalist journalist) ERR-NOT-FOUND))
      (article-id (+ (var-get article-counter) u1))
      (deadline (+ stacks-block-height VERIFICATION-PERIOD))
    )
    (asserts! (get active journalist-data) ERR-UNAUTHORIZED)
    (asserts! (>= (get reputation-score journalist-data) MIN-REPUTATION) ERR-UNAUTHORIZED)
    (asserts! (> (len title) u0) ERR-INVALID-INPUT)
    (asserts! (> (len category) u0) ERR-INVALID-INPUT)
    
    (try! (stx-transfer? (var-get platform-fee) tx-sender CONTRACT-OWNER))
    
    (map-set articles
      article-id
      {
        journalist: journalist,
        title: title,
        content-hash: content-hash,
        publication-date: stacks-block-height,
        category: category,
        sources: sources,
        verification-status: "pending",
        verification-score: u0,
        total-votes: u0,
        positive-votes: u0,
        verification-deadline: deadline,
        reward-claimed: false
      }
    )
    
    ;; Update journalist stats
    (map-set journalists
      journalist
      (merge journalist-data {
        articles-published: (+ (get articles-published journalist-data) u1)
      })
    )
    
    (var-set article-counter article-id)
    (ok article-id)
  )
)

(define-public (verify-article (article-id uint) (vote bool) (confidence uint) (evidence (string-ascii 256)))
  (let
    (
      (verifier tx-sender)
      (article-data (unwrap! (get-article article-id) ERR-NOT-FOUND))
      (verifier-data (unwrap! (get-journalist verifier) ERR-NOT-FOUND))
      (existing-verification (get-article-verification article-id verifier))
      (deadline (get verification-deadline article-data))
    )
    (asserts! (is-none existing-verification) ERR-ALREADY-VOTED)
    (asserts! (< stacks-block-height deadline) ERR-VERIFICATION-CLOSED)
    (asserts! (get active verifier-data) ERR-UNAUTHORIZED)
    (asserts! (>= (get reputation-score verifier-data) MIN-REPUTATION) ERR-UNAUTHORIZED)
    (asserts! (<= confidence u100) ERR-INVALID-INPUT)
    
    ;; Record verification
    (map-set article-verifications
      { article-id: article-id, verifier: verifier }
      {
        vote: vote,
        confidence: confidence,
        timestamp: stacks-block-height,
        evidence: evidence,
        reward-eligible: true
      }
    )
    
    ;; Update article verification stats
    (let
      (
        (new-total-votes (+ (get total-votes article-data) u1))
        (new-positive-votes (if vote (+ (get positive-votes article-data) u1) (get positive-votes article-data)))
        (new-score (calculate-trust-score new-positive-votes new-total-votes))
        (new-status (if (>= new-total-votes (var-get verification-threshold))
          (if (>= new-score u70) "verified" "disputed")
          "pending"))
      )
      (map-set articles
        article-id
        (merge article-data {
          total-votes: new-total-votes,
          positive-votes: new-positive-votes,
          verification-score: new-score,
          verification-status: new-status
        })
      )
    )
    
    (ok true)
  )
)

(define-public (rate-article (article-id uint) (rating uint) (comment (optional (string-ascii 128))))
  (let
    (
      (reader tx-sender)
      (article-data (unwrap! (get-article article-id) ERR-NOT-FOUND))
      (existing-rating (get-article-rating article-id reader))
    )
    (asserts! (and (>= rating u1) (<= rating u5)) ERR-INVALID-RATING)
    (asserts! (is-none existing-rating) ERR-ALREADY-EXISTS)
    
    (map-set article-ratings
      { article-id: article-id, reader: reader }
      {
        rating: rating,
        trust-score: (* rating u20),
        timestamp: stacks-block-height,
        comment: comment
      }
    )
    
    (ok true)
  )
)

(define-public (claim-verification-reward (article-id uint))
  (let
    (
      (verifier tx-sender)
      (article-data (unwrap! (get-article article-id) ERR-NOT-FOUND))
      (verification-data (unwrap! (get-article-verification article-id verifier) ERR-NOT-FOUND))
      (deadline (get verification-deadline article-data))
    )
    (asserts! (> stacks-block-height deadline) ERR-VERIFICATION-CLOSED)
    (asserts! (get reward-eligible verification-data) ERR-UNAUTHORIZED)
    (asserts! (not (get reward-claimed article-data)) ERR-ALREADY-EXISTS)
    (asserts! (is-eq (get verification-status article-data) "verified") ERR-UNAUTHORIZED)
    
    ;; Check if verifier voted correctly (positive for verified articles)
    (asserts! (get vote verification-data) ERR-UNAUTHORIZED)
    
    (try! (as-contract (stx-transfer? VERIFICATION-REWARD tx-sender verifier)))
    
    ;; Mark reward as claimed
    (map-set articles
      article-id
      (merge article-data { reward-claimed: true })
    )
    
    ;; Update verifier reputation
    (let
      (
        (verifier-data (unwrap! (get-journalist verifier) ERR-NOT-FOUND))
        (new-reputation (+ (get reputation-score verifier-data) u10))
      )
      (map-set journalists
        verifier
        (merge verifier-data { reputation-score: new-reputation })
      )
    )
    
    (ok true)
  )
)

(define-public (update-journalist-status (journalist principal) (active bool))
  (let
    (
      (journalist-data (unwrap! (get-journalist journalist) ERR-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    
    (map-set journalists
      journalist
      (merge journalist-data { active: active })
    )
    
    (ok true)
  )
)

(define-public (verify-journalist-credentials (journalist principal))
  (let
    (
      (journalist-data (unwrap! (get-journalist journalist) ERR-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    
    (map-set journalists
      journalist
      (merge journalist-data { 
        verified-credentials: true,
        reputation-score: (+ (get reputation-score journalist-data) u25)
      })
    )
    
    (ok true)
  )
)

;; Admin functions

(define-public (set-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set platform-fee new-fee)
    (ok true)
  )
)

(define-public (set-verification-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (> new-threshold u0) ERR-INVALID-INPUT)
    (var-set verification-threshold new-threshold)
    (ok true)
  )
)

;; Initialize contract
(begin
  (print "TruthNet Journalism Verification System initialized")
  (print { contract-owner: CONTRACT-OWNER, block-height: stacks-block-height })
)

;; title: journalism-verification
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

