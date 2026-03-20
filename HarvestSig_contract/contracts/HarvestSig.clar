;; HarvestSig
;; Profiles yield-farming strategy performance, sustainability metrics,
;; and risk-adjusted return patterns on the Stacks blockchain.

;; ------------------------------------------------------------
;; Constants
;; ------------------------------------------------------------

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-OWNER             (err u100))
(define-constant ERR-NOT-FOUND             (err u101))
(define-constant ERR-ALREADY-EXISTS        (err u102))
(define-constant ERR-UNAUTHORIZED          (err u103))
(define-constant ERR-INVALID-PARAM         (err u104))
(define-constant ERR-STRATEGY-INACTIVE     (err u105))
(define-constant ERR-SNAPSHOT-EXISTS       (err u106))
(define-constant ERR-ZERO-DURATION         (err u107))
(define-constant ERR-INSUFFICIENT-SAMPLES  (err u108))

;; Basis-point denominator (10 000 = 100 %)
(define-constant BPS u10000)

;; Minimum snapshots required before a risk score is computed
(define-constant MIN-SNAPSHOTS u3)

;; ------------------------------------------------------------
;; Data variables
;; ------------------------------------------------------------

(define-data-var next-strategy-id uint u1)
(define-data-var next-snapshot-id  uint u1)
(define-data-var total-strategies  uint u0)

;; ------------------------------------------------------------
;; Data maps
;; ------------------------------------------------------------

;; Core strategy record
(define-map strategies
  { strategy-id: uint }
  {
    owner:            principal,
    name:             (string-ascii 64),
    protocol:         (string-ascii 32),
    asset-pair:       (string-ascii 32),
    inception-block:  uint,
    is-active:        bool,
    total-deposited:  uint,
    total-withdrawn:  uint,
    snapshot-count:   uint,
    last-snapshot-id: uint
  }
)

;; Performance snapshot recorded at a given block
(define-map snapshots
  { snapshot-id: uint }
  {
    strategy-id:      uint,
    block-height:     uint,
    tvl:              uint,
    apy-bps:          uint,
    fee-bps:          uint,
    il-bps:           uint,
    reward-tokens:    uint,
    gas-cost:         uint,
    recorder:         principal
  }
)

;; Index: strategy-id -> list of snapshot-ids (up to 200 entries)
(define-map strategy-snapshot-index
  { strategy-id: uint }
  { ids: (list 200 uint) }
)

;; Sustainability metrics updated per snapshot
(define-map sustainability
  { strategy-id: uint }
  {
    uptime-blocks:          uint,
    consecutive-positive:   uint,
    max-drawdown-bps:       uint,
    avg-apy-bps:            uint,
    cumulative-il-bps:      uint,
    total-fees-bps:         uint,
    health-score:           uint
  }
)

;; Risk-adjusted return profiles
(define-map risk-profiles
  { strategy-id: uint }
  {
    net-return-bps:       uint,
    volatility-bps:       uint,
    risk-adj-score:       uint,
    best-apy-bps:         uint,
    worst-apy-bps:        uint,
    last-updated-block:   uint
  }
)

;; Whitelisted recorders allowed to submit snapshots for a strategy
(define-map strategy-recorders
  { strategy-id: uint, recorder: principal }
  { allowed: bool }
)

;; ------------------------------------------------------------
;; Read-only helpers
;; ------------------------------------------------------------

(define-read-only (get-strategy (strategy-id uint))
  (map-get? strategies { strategy-id: strategy-id })
)

(define-read-only (get-snapshot (snapshot-id uint))
  (map-get? snapshots { snapshot-id: snapshot-id })
)

(define-read-only (get-sustainability (strategy-id uint))
  (map-get? sustainability { strategy-id: strategy-id })
)

(define-read-only (get-risk-profile (strategy-id uint))
  (map-get? risk-profiles { strategy-id: strategy-id })
)

(define-read-only (get-snapshot-ids (strategy-id uint))
  (map-get? strategy-snapshot-index { strategy-id: strategy-id })
)

(define-read-only (is-recorder (strategy-id uint) (who principal))
  (default-to
    false
    (get allowed (map-get? strategy-recorders { strategy-id: strategy-id, recorder: who }))
  )
)

(define-read-only (get-total-strategies)
  (var-get total-strategies)
)

;; Net APY after subtracting fees and IL (all values in basis points, floors at zero)
(define-read-only (calc-net-apy (apy-bps uint) (fee-bps uint) (il-bps uint))
  (let ((deductions (+ fee-bps il-bps)))
    (if (>= apy-bps deductions)
      (- apy-bps deductions)
      u0
    )
  )
)

;; Absolute difference helper
(define-read-only (abs-diff (a uint) (b uint))
  (if (>= a b) (- a b) (- b a))
)

;; ------------------------------------------------------------
;; Private helpers
;; ------------------------------------------------------------

;; Running mean absolute deviation as a volatility proxy
(define-private (update-volatility (prev-vol uint) (count uint) (new-apy uint) (avg-apy uint))
  (let (
    (deviation (abs-diff new-apy avg-apy))
    (new-vol   (if (is-eq count u0)
                 deviation
                 (/ (+ (* prev-vol (- count u1)) deviation) count)))
  )
    new-vol
  )
)

;; Composite health score 0-100:
;;   consecutive-positive -> up to 40 pts (capped at 10 streaks)
;;   avg-apy-bps          -> up to 40 pts (1000 bps = 10 % -> 40 pts)
;;   max-drawdown-bps     -> deducts up to 20 pts (5000 bps = 50 % -> -20)
(define-private (compute-health (consec uint) (avg-apy uint) (drawdown uint))
  (let (
    (consec-pts (if (>= consec u10) u40 (* consec u4)))
    (apy-pts    (let ((scaled (/ (* avg-apy u40) u1000)))
                  (if (>= scaled u40) u40 scaled)))
    (dd-penalty (let ((scaled (/ (* drawdown u20) u5000)))
                  (if (>= scaled u20) u20 scaled)))
    (raw        (+ consec-pts apy-pts))
  )
    (if (>= raw dd-penalty) (- raw dd-penalty) u0)
  )
)

;; Running arithmetic average: ((old-avg * (n-1)) + new-val) / n
(define-private (running-avg (old-avg uint) (n uint) (new-val uint))
  (if (is-eq n u0)
    new-val
    (/ (+ (* old-avg (- n u1)) new-val) n)
  )
)

;; ------------------------------------------------------------
;; Strategy management
;; ------------------------------------------------------------

;; Register a new yield-farming strategy.
(define-public (register-strategy
    (name       (string-ascii 64))
    (protocol   (string-ascii 32))
    (asset-pair (string-ascii 32)))
  (let (
    (sid (var-get next-strategy-id))
  )
    (asserts! (> (len name) u0)       ERR-INVALID-PARAM)
    (asserts! (> (len protocol) u0)   ERR-INVALID-PARAM)
    (asserts! (> (len asset-pair) u0) ERR-INVALID-PARAM)

    (map-set strategies { strategy-id: sid }
      {
        owner:            tx-sender,
        name:             name,
        protocol:         protocol,
        asset-pair:       asset-pair,
        inception-block:  stacks-block-height,
        is-active:        true,
        total-deposited:  u0,
        total-withdrawn:  u0,
        snapshot-count:   u0,
        last-snapshot-id: u0
      }
    )
    (map-set strategy-snapshot-index { strategy-id: sid } { ids: (list) })
    (map-set sustainability { strategy-id: sid }
      {
        uptime-blocks:        u0,
        consecutive-positive: u0,
        max-drawdown-bps:     u0,
        avg-apy-bps:          u0,
        cumulative-il-bps:    u0,
        total-fees-bps:       u0,
        health-score:         u0
      }
    )
    (map-set risk-profiles { strategy-id: sid }
      {
        net-return-bps:     u0,
        volatility-bps:     u0,
        risk-adj-score:     u0,
        best-apy-bps:       u0,
        worst-apy-bps:      u0,
        last-updated-block: stacks-block-height
      }
    )
    ;; Owner is automatically a whitelisted recorder
    (map-set strategy-recorders { strategy-id: sid, recorder: tx-sender } { allowed: true })

    (var-set next-strategy-id (+ sid u1))
    (var-set total-strategies (+ (var-get total-strategies) u1))
    (ok sid)
  )
)

;; Deactivate a strategy (owner only)
(define-public (deactivate-strategy (strategy-id uint))
  (let (
    (s (unwrap! (map-get? strategies { strategy-id: strategy-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get owner s)) ERR-UNAUTHORIZED)
    (map-set strategies { strategy-id: strategy-id }
      (merge s { is-active: false })
    )
    (ok true)
  )
)

;; Reactivate a strategy (owner only)
(define-public (reactivate-strategy (strategy-id uint))
  (let (
    (s (unwrap! (map-get? strategies { strategy-id: strategy-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get owner s)) ERR-UNAUTHORIZED)
    (map-set strategies { strategy-id: strategy-id }
      (merge s { is-active: true })
    )
    (ok true)
  )
)

;; Transfer strategy ownership (current owner only)
(define-public (transfer-strategy-ownership (strategy-id uint) (new-owner principal))
  (let (
    (s (unwrap! (map-get? strategies { strategy-id: strategy-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get owner s)) ERR-UNAUTHORIZED)
    (map-set strategies { strategy-id: strategy-id }
      (merge s { owner: new-owner })
    )
    (ok true)
  )
)

;; ------------------------------------------------------------
;; Recorder management
;; ------------------------------------------------------------

;; Allow a principal to submit snapshots (owner only)
(define-public (add-recorder (strategy-id uint) (recorder principal))
  (let (
    (s (unwrap! (map-get? strategies { strategy-id: strategy-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get owner s)) ERR-UNAUTHORIZED)
    (map-set strategy-recorders { strategy-id: strategy-id, recorder: recorder } { allowed: true })
    (ok true)
  )
)

;; Revoke recorder permission (owner only)
(define-public (remove-recorder (strategy-id uint) (recorder principal))
  (let (
    (s (unwrap! (map-get? strategies { strategy-id: strategy-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get owner s)) ERR-UNAUTHORIZED)
    (map-set strategy-recorders { strategy-id: strategy-id, recorder: recorder } { allowed: false })
    (ok true)
  )
)

;; ------------------------------------------------------------
;; Deposit / withdrawal tracking
;; ------------------------------------------------------------

(define-public (record-deposit (strategy-id uint) (amount uint))
  (let (
    (s (unwrap! (map-get? strategies { strategy-id: strategy-id }) ERR-NOT-FOUND))
  )
    (asserts! (get is-active s)               ERR-STRATEGY-INACTIVE)
    (asserts! (is-eq tx-sender (get owner s)) ERR-UNAUTHORIZED)
    (asserts! (> amount u0)                   ERR-INVALID-PARAM)
    (map-set strategies { strategy-id: strategy-id }
      (merge s { total-deposited: (+ (get total-deposited s) amount) })
    )
    (ok true)
  )
)

(define-public (record-withdrawal (strategy-id uint) (amount uint))
  (let (
    (s (unwrap! (map-get? strategies { strategy-id: strategy-id }) ERR-NOT-FOUND))
  )
    (asserts! (get is-active s)               ERR-STRATEGY-INACTIVE)
    (asserts! (is-eq tx-sender (get owner s)) ERR-UNAUTHORIZED)
    (asserts! (> amount u0)                   ERR-INVALID-PARAM)
    (map-set strategies { strategy-id: strategy-id }
      (merge s { total-withdrawn: (+ (get total-withdrawn s) amount) })
    )
    (ok true)
  )
)

;; ------------------------------------------------------------
;; Snapshot submission
;; ------------------------------------------------------------

;; Submit a performance snapshot for a strategy.
;; Caller must be the owner or a whitelisted recorder.
;; apy-bps  : gross annualised yield in basis points
;; fee-bps  : protocol fee in basis points
;; il-bps   : impermanent-loss estimate in basis points
(define-public (submit-snapshot
    (strategy-id   uint)
    (tvl           uint)
    (apy-bps       uint)
    (fee-bps       uint)
    (il-bps        uint)
    (reward-tokens uint)
    (gas-cost      uint))
  (let (
    (s    (unwrap! (map-get? strategies             { strategy-id: strategy-id }) ERR-NOT-FOUND))
    (sus  (unwrap! (map-get? sustainability          { strategy-id: strategy-id }) ERR-NOT-FOUND))
    (rp   (unwrap! (map-get? risk-profiles           { strategy-id: strategy-id }) ERR-NOT-FOUND))
    (idx  (unwrap! (map-get? strategy-snapshot-index { strategy-id: strategy-id }) ERR-NOT-FOUND))
    (sid  (var-get next-snapshot-id))
    (snap-count (get snapshot-count s))
  )
    (asserts! (get is-active s)                                              ERR-STRATEGY-INACTIVE)
    (asserts! (or (is-eq tx-sender (get owner s))
                  (is-recorder strategy-id tx-sender))                       ERR-UNAUTHORIZED)
    (asserts! (<= fee-bps BPS)                                               ERR-INVALID-PARAM)
    (asserts! (<= il-bps  BPS)                                               ERR-INVALID-PARAM)

    ;; Write snapshot record
    (map-set snapshots { snapshot-id: sid }
      {
        strategy-id:   strategy-id,
        block-height:  stacks-block-height,
        tvl:           tvl,
        apy-bps:       apy-bps,
        fee-bps:       fee-bps,
        il-bps:        il-bps,
        reward-tokens: reward-tokens,
        gas-cost:      gas-cost,
        recorder:      tx-sender
      }
    )

    ;; Append snapshot id to the index (bounded at 200 entries)
    (map-set strategy-snapshot-index { strategy-id: strategy-id }
      { ids: (unwrap-panic (as-max-len? (append (get ids idx) sid) u200)) }
    )

    ;; ---- Sustainability update ----
    (let (
      (new-count   (+ snap-count u1))
      (net-apy     (calc-net-apy apy-bps fee-bps il-bps))
      (new-avg-apy (running-avg (get avg-apy-bps sus) new-count apy-bps))
      (new-consec  (if (> net-apy u0)
                     (+ (get consecutive-positive sus) u1)
                     u0))
      (prev-dd     (get max-drawdown-bps sus))
      (new-dd      (if (> il-bps prev-dd) il-bps prev-dd))
      (new-cum-il  (+ (get cumulative-il-bps sus) il-bps))
      (new-fees    (+ (get total-fees-bps sus) fee-bps))
      (uptime      (- stacks-block-height (get inception-block s)))
      (new-health  (compute-health new-consec new-avg-apy new-dd))
    )
      (map-set sustainability { strategy-id: strategy-id }
        {
          uptime-blocks:        uptime,
          consecutive-positive: new-consec,
          max-drawdown-bps:     new-dd,
          avg-apy-bps:          new-avg-apy,
          cumulative-il-bps:    new-cum-il,
          total-fees-bps:       new-fees,
          health-score:         new-health
        }
      )

      ;; ---- Risk-profile update ----
      (let (
        (new-net-return  (running-avg (get net-return-bps rp) new-count net-apy))
        (new-vol         (update-volatility (get volatility-bps rp) new-count apy-bps new-avg-apy))
        (new-risk-adj    (if (> new-vol u0)
                           (/ (* new-net-return u100) new-vol)
                           u0))
        (new-best        (if (> apy-bps (get best-apy-bps rp))
                           apy-bps
                           (get best-apy-bps rp)))
        (new-worst       (if (is-eq snap-count u0)
                           apy-bps
                           (if (< apy-bps (get worst-apy-bps rp))
                             apy-bps
                             (get worst-apy-bps rp))))
      )
        (map-set risk-profiles { strategy-id: strategy-id }
          {
            net-return-bps:     new-net-return,
            volatility-bps:     new-vol,
            risk-adj-score:     new-risk-adj,
            best-apy-bps:       new-best,
            worst-apy-bps:      new-worst,
            last-updated-block: stacks-block-height
          }
        )
      )

      ;; ---- Update strategy counters ----
      (map-set strategies { strategy-id: strategy-id }
        (merge s {
          snapshot-count:   new-count,
          last-snapshot-id: sid
        })
      )

      (var-set next-snapshot-id (+ sid u1))
      (ok sid)
    )
  )
)

;; ------------------------------------------------------------
;; Analytical read-only functions
;; ------------------------------------------------------------

;; Returns a combined profile tuple for a strategy.
(define-read-only (get-full-profile (strategy-id uint))
  (let (
    (s   (map-get? strategies    { strategy-id: strategy-id }))
    (sus (map-get? sustainability { strategy-id: strategy-id }))
    (rp  (map-get? risk-profiles  { strategy-id: strategy-id }))
  )
    (if (and (is-some s) (is-some sus) (is-some rp))
      (ok {
        strategy:     (unwrap-panic s),
        sustain:      (unwrap-panic sus),
        risk-profile: (unwrap-panic rp)
      })
      ERR-NOT-FOUND
    )
  )
)

;; Checks whether a strategy meets caller-defined quality thresholds.
;; Returns (ok true) if all thresholds are satisfied, (ok false) otherwise.
(define-read-only (meets-quality-threshold
    (strategy-id  uint)
    (min-health   uint)
    (min-apy-bps  uint)
    (max-dd-bps   uint)
    (min-risk-adj uint))
  (let (
    (sus (unwrap! (map-get? sustainability { strategy-id: strategy-id }) (err false)))
    (rp  (unwrap! (map-get? risk-profiles  { strategy-id: strategy-id }) (err false)))
    (s   (unwrap! (map-get? strategies     { strategy-id: strategy-id }) (err false)))
  )
    (ok
      (and
        (>= (get snapshot-count s)      MIN-SNAPSHOTS)
        (>= (get health-score sus)      min-health)
        (>= (get avg-apy-bps sus)       min-apy-bps)
        (<= (get max-drawdown-bps sus)  max-dd-bps)
        (>= (get risk-adj-score rp)     min-risk-adj)
      )
    )
  )
)

;; Net TVL (deposited - withdrawn), floors at zero.
(define-read-only (get-net-tvl (strategy-id uint))
  (let (
    (s (unwrap! (map-get? strategies { strategy-id: strategy-id }) ERR-NOT-FOUND))
  )
    (let (
      (dep (get total-deposited s))
      (wit (get total-withdrawn s))
    )
      (ok (if (>= dep wit) (- dep wit) u0))
    )
  )
)

;; Average net APY (gross APY minus amortised fees and IL).
;; Requires at least MIN-SNAPSHOTS to avoid misleading early readings.
(define-read-only (get-avg-net-apy (strategy-id uint))
  (let (
    (sus (unwrap! (map-get? sustainability { strategy-id: strategy-id }) ERR-NOT-FOUND))
    (s   (unwrap! (map-get? strategies     { strategy-id: strategy-id }) ERR-NOT-FOUND))
    (cnt (get snapshot-count s))
  )
    (asserts! (>= cnt MIN-SNAPSHOTS) ERR-INSUFFICIENT-SAMPLES)
    (let (
      (avg-fee (if (> cnt u0) (/ (get total-fees-bps sus) cnt) u0))
      (avg-il  (if (> cnt u0) (/ (get cumulative-il-bps sus) cnt) u0))
    )
      (ok (calc-net-apy (get avg-apy-bps sus) avg-fee avg-il))
    )
  )
)

;; Compare two strategies by risk-adjusted score.
;; Returns (ok true) if strategy-a score >= strategy-b score.
(define-read-only (compare-risk-adj (strategy-a uint) (strategy-b uint))
  (let (
    (rpa (unwrap! (map-get? risk-profiles { strategy-id: strategy-a }) ERR-NOT-FOUND))
    (rpb (unwrap! (map-get? risk-profiles { strategy-id: strategy-b }) ERR-NOT-FOUND))
  )
    (ok (>= (get risk-adj-score rpa) (get risk-adj-score rpb)))
  )
)

;; Returns the APY spread (best minus worst) recorded for a strategy.
(define-read-only (get-apy-spread (strategy-id uint))
  (let (
    (rp (unwrap! (map-get? risk-profiles { strategy-id: strategy-id }) ERR-NOT-FOUND))
    (s  (unwrap! (map-get? strategies    { strategy-id: strategy-id }) ERR-NOT-FOUND))
  )
    (asserts! (>= (get snapshot-count s) MIN-SNAPSHOTS) ERR-INSUFFICIENT-SAMPLES)
    (ok (abs-diff (get best-apy-bps rp) (get worst-apy-bps rp)))
  )
)

;; ------------------------------------------------------------
;; Contract-owner administrative functions
;; ------------------------------------------------------------

;; Emergency deactivation of any strategy (contract owner only).
(define-public (admin-deactivate-strategy (strategy-id uint))
  (let (
    (s (unwrap! (map-get? strategies { strategy-id: strategy-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-OWNER)
    (map-set strategies { strategy-id: strategy-id }
      (merge s { is-active: false })
    )
    (ok true)
  )
)
