;; LoopMark - Plastic Lifecycle Tracker
;; Powers circular economy accountability by tracking plastic from
;; resin production through manufacturing, distribution, collection,
;; recycling, and back into new production cycles.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Lifecycle stages (stored as uint codes)
(define-constant STAGE-RESIN         u1)  ;; raw resin produced
(define-constant STAGE-COMPOUNDING   u2)  ;; resin compounded / colored
(define-constant STAGE-MANUFACTURING u3)  ;; formed into a product
(define-constant STAGE-DISTRIBUTION  u4)  ;; shipped to retailer / end user
(define-constant STAGE-USE           u5)  ;; in active use
(define-constant STAGE-COLLECTION    u6)  ;; collected for recycling
(define-constant STAGE-SORTING       u7)  ;; sorted by resin type
(define-constant STAGE-PROCESSING    u8)  ;; cleaned / shredded / pelletized
(define-constant STAGE-RECYCLED      u9)  ;; recycled material ready for reuse
(define-constant STAGE-DISPOSED      u10) ;; end-of-life disposal (not recycled)

;; Resin type codes (based on SPI codes)
(define-constant RESIN-PET    u1)  ;; Polyethylene Terephthalate
(define-constant RESIN-HDPE   u2)  ;; High-Density Polyethylene
(define-constant RESIN-PVC    u3)  ;; Polyvinyl Chloride
(define-constant RESIN-LDPE   u4)  ;; Low-Density Polyethylene
(define-constant RESIN-PP     u5)  ;; Polypropylene
(define-constant RESIN-PS     u6)  ;; Polystyrene
(define-constant RESIN-OTHER  u7)  ;; Other / Mixed

;; Actor role codes
(define-constant ROLE-PRODUCER     u1)  ;; resin / compound producer
(define-constant ROLE-MANUFACTURER u2)  ;; product manufacturer
(define-constant ROLE-DISTRIBUTOR  u3)  ;; logistics / distributor
(define-constant ROLE-COLLECTOR    u4)  ;; waste collector
(define-constant ROLE-RECYCLER     u5)  ;; recycling facility
(define-constant ROLE-REGULATOR    u6)  ;; auditor / regulator

;; Error codes
(define-constant ERR-NOT-OWNER          (err u100))
(define-constant ERR-NOT-AUTHORIZED     (err u101))
(define-constant ERR-ALREADY-REGISTERED (err u102))
(define-constant ERR-NOT-REGISTERED     (err u103))
(define-constant ERR-BATCH-NOT-FOUND    (err u104))
(define-constant ERR-INVALID-STAGE      (err u105))
(define-constant ERR-INVALID-RESIN      (err u106))
(define-constant ERR-INVALID-ROLE       (err u107))
(define-constant ERR-INVALID-WEIGHT     (err u108))
(define-constant ERR-STAGE-REGRESSION   (err u109))
(define-constant ERR-BATCH-FINALIZED    (err u110))
(define-constant ERR-RECYCLED-EXCEEDS   (err u111))
(define-constant ERR-NOT-COLLECTABLE    (err u112))
(define-constant ERR-INVALID-PARAM      (err u113))
(define-constant ERR-PAUSED             (err u114))

;; ============================================================
;; DATA VARS
;; ============================================================

(define-data-var contract-paused bool false)
(define-data-var next-batch-id   uint u1)
(define-data-var total-batches   uint u0)

;; Global aggregate stats (in grams for precision)
(define-data-var total-plastic-produced  uint u0)
(define-data-var total-plastic-recycled  uint u0)
(define-data-var total-plastic-disposed  uint u0)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Registered actors in the supply chain
(define-map actors
  principal
  {
    name:          (string-ascii 64),
    role:          uint,
    country-code:  (string-ascii 3),   ;; ISO 3166-1 alpha-3
    active:        bool,
    registered-at: uint,
    batch-count:   uint
  }
)

;; Core plastic batch record
(define-map batches
  uint  ;; batch-id
  {
    creator:        principal,
    resin-type:     uint,
    weight-grams:   uint,             ;; mass of this batch in grams
    description:    (string-ascii 128),
    current-stage:  uint,
    created-at:     uint,             ;; stacks-block-height at creation
    updated-at:     uint,
    finalized:      bool,             ;; true when RECYCLED or DISPOSED
    recycled-grams: uint,             ;; how many grams were actually recycled
    parent-batch:   (optional uint)   ;; batch this was derived from (for recycled material)
  }
)

;; Full lifecycle event log for each batch
(define-map lifecycle-events
  { batch-id: uint, event-index: uint }
  {
    stage:      uint,
    actor:      principal,
    weight-in:  uint,   ;; grams entering this stage
    weight-out: uint,   ;; grams leaving (0 if not yet known)
    location:   (string-ascii 64),
    notes:      (string-ascii 128),
    block:      uint
  }
)

;; How many events exist per batch
(define-map batch-event-count
  uint   ;; batch-id
  uint   ;; count
)

;; Custody chain: who currently holds a batch
(define-map batch-custody
  uint       ;; batch-id
  principal  ;; current custodian
)

;; Certificates issued when a batch is recycled
(define-map recycling-certificates
  uint  ;; batch-id
  {
    issued-to:      principal,
    recycled-grams: uint,
    resin-type:     uint,
    issued-at:      uint,
    certifier:      principal
  }
)

;; Lookup: batches created by an actor (batch-id list encoded as count + map)
(define-map actor-batch-index
  { actor: principal, index: uint }
  uint  ;; batch-id
)

;; Per-resin-type aggregate statistics
(define-map resin-stats
  uint  ;; resin-type
  {
    total-produced:  uint,
    total-recycled:  uint,
    total-disposed:  uint,
    batch-count:     uint
  }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-active-actor (who principal))
  (match (map-get? actors who)
    actor (get active actor)
    false
  )
)

(define-private (actor-has-role (who principal) (role uint))
  (match (map-get? actors who)
    actor (and (get active actor) (is-eq (get role actor) role))
    false
  )
)

(define-private (is-regulator (who principal))
  (or (is-eq who CONTRACT-OWNER)
      (actor-has-role who ROLE-REGULATOR))
)

(define-private (valid-stage (s uint))
  (and (>= s u1) (<= s u10))
)

(define-private (valid-resin (r uint))
  (and (>= r u1) (<= r u7))
)

(define-private (valid-role (r uint))
  (and (>= r u1) (<= r u6))
)

;; Enforce forward-only stage progression (disposal is always allowed from any stage)
(define-private (stage-allowed (current uint) (next uint))
  (if (is-eq next STAGE-DISPOSED)
    true
    (> next current)
  )
)

(define-private (get-batch-event-count (batch-id uint))
  (default-to u0 (map-get? batch-event-count batch-id))
)

(define-private (get-resin-stats-or-default (resin-type uint))
  (default-to
    { total-produced: u0, total-recycled: u0, total-disposed: u0, batch-count: u0 }
    (map-get? resin-stats resin-type)
  )
)

;; Append a lifecycle event for a batch
(define-private (append-lifecycle-event
    (batch-id   uint)
    (stage      uint)
    (actor      principal)
    (weight-in  uint)
    (weight-out uint)
    (location   (string-ascii 64))
    (notes      (string-ascii 128)))
  (let ((idx (get-batch-event-count batch-id)))
    (map-set lifecycle-events
      { batch-id: batch-id, event-index: idx }
      {
        stage:      stage,
        actor:      actor,
        weight-in:  weight-in,
        weight-out: weight-out,
        location:   location,
        notes:      notes,
        block:      stacks-block-height
      }
    )
    (map-set batch-event-count batch-id (+ idx u1))
  )
)

;; Index a batch under its creator for enumeration
(define-private (index-actor-batch (actor principal) (batch-id uint))
  (let ((current-count (default-to u0 (get batch-count (map-get? actors actor)))))
    (map-set actor-batch-index { actor: actor, index: current-count } batch-id)
    (match (map-get? actors actor)
      data (map-set actors actor (merge data { batch-count: (+ current-count u1) }))
      false
    )
  )
)

(define-private (resin-stats-add-produced (resin-type uint) (weight uint))
  (let ((s (get-resin-stats-or-default resin-type)))
    (map-set resin-stats resin-type
      (merge s {
        total-produced: (+ (get total-produced s) weight),
        batch-count:    (+ (get batch-count s) u1)
      })
    )
  )
)

(define-private (resin-stats-add-recycled (resin-type uint) (weight uint))
  (let ((s (get-resin-stats-or-default resin-type)))
    (map-set resin-stats resin-type
      (merge s { total-recycled: (+ (get total-recycled s) weight) })
    )
  )
)

(define-private (resin-stats-add-disposed (resin-type uint) (weight uint))
  (let ((s (get-resin-stats-or-default resin-type)))
    (map-set resin-stats resin-type
      (merge s { total-disposed: (+ (get total-disposed s) weight) })
    )
  )
)

;; ============================================================
;; ADMIN FUNCTIONS
;; ============================================================

;; Pause or unpause all state-changing operations
(define-public (set-paused (paused bool))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (var-set contract-paused paused)
    (ok paused)
  )
)

;; ============================================================
;; ACTOR REGISTRATION
;; ============================================================

;; Register the calling principal as a supply-chain actor
(define-public (register-actor
    (name         (string-ascii 64))
    (role         uint)
    (country-code (string-ascii 3)))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-PAUSED)
    (asserts! (valid-role role) ERR-INVALID-ROLE)
    (asserts! (> (len name) u0) ERR-INVALID-PARAM)
    (asserts! (is-none (map-get? actors tx-sender)) ERR-ALREADY-REGISTERED)
    (map-set actors tx-sender
      {
        name:          name,
        role:          role,
        country-code:  country-code,
        active:        true,
        registered-at: stacks-block-height,
        batch-count:   u0
      }
    )
    (ok tx-sender)
  )
)

;; Update the calling actor's name and country code
(define-public (update-actor
    (name         (string-ascii 64))
    (country-code (string-ascii 3)))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-PAUSED)
    (asserts! (> (len name) u0) ERR-INVALID-PARAM)
    (match (map-get? actors tx-sender)
      data (begin
        (map-set actors tx-sender (merge data { name: name, country-code: country-code }))
        (ok true)
      )
      ERR-NOT-REGISTERED
    )
  )
)

;; Deactivate an actor (owner only)
(define-public (deactivate-actor (who principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (match (map-get? actors who)
      data (begin
        (map-set actors who (merge data { active: false }))
        (ok true)
      )
      ERR-NOT-REGISTERED
    )
  )
)

;; Reactivate a previously deactivated actor (owner only)
(define-public (reactivate-actor (who principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (match (map-get? actors who)
      data (begin
        (map-set actors who (merge data { active: true }))
        (ok true)
      )
      ERR-NOT-REGISTERED
    )
  )
)

;; ============================================================
;; BATCH CREATION
;; ============================================================

;; Register a new plastic batch starting at the RESIN stage
(define-public (create-batch
    (resin-type   uint)
    (weight-grams uint)
    (description  (string-ascii 128))
    (location     (string-ascii 64))
    (notes        (string-ascii 128)))
  (let ((batch-id (var-get next-batch-id)))
    (asserts! (not (var-get contract-paused)) ERR-PAUSED)
    (asserts! (is-active-actor tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (valid-resin resin-type) ERR-INVALID-RESIN)
    (asserts! (> weight-grams u0) ERR-INVALID-WEIGHT)
    (asserts! (> (len description) u0) ERR-INVALID-PARAM)

    (map-set batches batch-id
      {
        creator:        tx-sender,
        resin-type:     resin-type,
        weight-grams:   weight-grams,
        description:    description,
        current-stage:  STAGE-RESIN,
        created-at:     stacks-block-height,
        updated-at:     stacks-block-height,
        finalized:      false,
        recycled-grams: u0,
        parent-batch:   none
      }
    )

    (map-set batch-custody batch-id tx-sender)
    (append-lifecycle-event batch-id STAGE-RESIN tx-sender weight-grams u0 location notes)
    (index-actor-batch tx-sender batch-id)
    (resin-stats-add-produced resin-type weight-grams)
    (var-set total-plastic-produced (+ (var-get total-plastic-produced) weight-grams))
    (var-set total-batches (+ (var-get total-batches) u1))
    (var-set next-batch-id (+ batch-id u1))

    (ok batch-id)
  )
)

;; Create a new batch of material derived from an already-recycled parent batch.
;; This closes the loop: recycled pellets re-enter the supply chain as fresh resin.
(define-public (create-recycled-batch
    (parent-batch-id uint)
    (weight-grams    uint)
    (description     (string-ascii 128))
    (location        (string-ascii 64))
    (notes           (string-ascii 128)))
  (let ((batch-id (var-get next-batch-id)))
    (asserts! (not (var-get contract-paused)) ERR-PAUSED)
    (asserts! (is-active-actor tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> weight-grams u0) ERR-INVALID-WEIGHT)
    (match (map-get? batches parent-batch-id)
      parent (begin
        (asserts! (is-eq (get current-stage parent) STAGE-RECYCLED) ERR-INVALID-STAGE)

        (map-set batches batch-id
          {
            creator:        tx-sender,
            resin-type:     (get resin-type parent),
            weight-grams:   weight-grams,
            description:    description,
            current-stage:  STAGE-RESIN,
            created-at:     stacks-block-height,
            updated-at:     stacks-block-height,
            finalized:      false,
            recycled-grams: u0,
            parent-batch:   (some parent-batch-id)
          }
        )

        (map-set batch-custody batch-id tx-sender)
        (append-lifecycle-event batch-id STAGE-RESIN tx-sender weight-grams u0 location notes)
        (index-actor-batch tx-sender batch-id)
        (resin-stats-add-produced (get resin-type parent) weight-grams)
        (var-set total-plastic-produced (+ (var-get total-plastic-produced) weight-grams))
        (var-set total-batches (+ (var-get total-batches) u1))
        (var-set next-batch-id (+ batch-id u1))

        (ok batch-id)
      )
      ERR-BATCH-NOT-FOUND
    )
  )
)

;; ============================================================
;; LIFECYCLE STAGE ADVANCEMENT
;; ============================================================

;; Move a batch forward to a new lifecycle stage.
;; Caller must be the current custodian and an active actor.
;; weight-out: mass of material leaving this stage (use u0 if unknown).
(define-public (advance-stage
    (batch-id   uint)
    (new-stage  uint)
    (weight-out uint)
    (location   (string-ascii 64))
    (notes      (string-ascii 128)))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-PAUSED)
    (asserts! (is-active-actor tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (valid-stage new-stage) ERR-INVALID-STAGE)
    (match (map-get? batches batch-id)
      batch (begin
        (asserts! (not (get finalized batch)) ERR-BATCH-FINALIZED)
        (asserts! (is-eq (default-to CONTRACT-OWNER (map-get? batch-custody batch-id)) tx-sender)
                  ERR-NOT-AUTHORIZED)
        (asserts! (stage-allowed (get current-stage batch) new-stage) ERR-STAGE-REGRESSION)

        (let ((is-final  (or (is-eq new-stage STAGE-RECYCLED)
                             (is-eq new-stage STAGE-DISPOSED)))
              (recycled  (if (is-eq new-stage STAGE-RECYCLED) weight-out u0))
              (weight-in (get weight-grams batch)))

          (map-set batches batch-id
            (merge batch {
              current-stage:  new-stage,
              updated-at:     stacks-block-height,
              finalized:      is-final,
              recycled-grams: recycled
            })
          )

          (append-lifecycle-event batch-id new-stage tx-sender weight-in weight-out location notes)

          ;; Accumulate global and per-resin stats when a batch reaches its final stage
          (if (is-eq new-stage STAGE-RECYCLED)
            (begin
              (resin-stats-add-recycled (get resin-type batch) weight-out)
              (var-set total-plastic-recycled (+ (var-get total-plastic-recycled) weight-out))
            )
            (if (is-eq new-stage STAGE-DISPOSED)
              (begin
                (resin-stats-add-disposed (get resin-type batch) weight-in)
                (var-set total-plastic-disposed (+ (var-get total-plastic-disposed) weight-in))
              )
              false
            )
          )

          (ok new-stage)
        )
      )
      ERR-BATCH-NOT-FOUND
    )
  )
)

;; Hand off custody of a batch to another active actor.
;; A zero-weight event is appended to record the handoff on-chain.
(define-public (transfer-custody
    (batch-id  uint)
    (recipient principal)
    (location  (string-ascii 64))
    (notes     (string-ascii 128)))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-PAUSED)
    (asserts! (is-active-actor tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-active-actor recipient) ERR-NOT-AUTHORIZED)
    (match (map-get? batches batch-id)
      batch (begin
        (asserts! (not (get finalized batch)) ERR-BATCH-FINALIZED)
        (asserts! (is-eq (default-to CONTRACT-OWNER (map-get? batch-custody batch-id)) tx-sender)
                  ERR-NOT-AUTHORIZED)
        (map-set batch-custody batch-id recipient)
        (append-lifecycle-event
          batch-id
          (get current-stage batch)
          recipient
          u0
          u0
          location
          notes
        )
        (ok recipient)
      )
      ERR-BATCH-NOT-FOUND
    )
  )
)

;; ============================================================
;; RECYCLING CERTIFICATION
;; ============================================================

;; Issue an on-chain recycling certificate for a batch that has
;; reached STAGE-RECYCLED. Only regulators or the contract owner
;; may call this function.
(define-public (issue-recycling-certificate (batch-id uint))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-PAUSED)
    (asserts! (is-regulator tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? recycling-certificates batch-id)) ERR-ALREADY-REGISTERED)
    (match (map-get? batches batch-id)
      batch (begin
        (asserts! (is-eq (get current-stage batch) STAGE-RECYCLED) ERR-INVALID-STAGE)
        (map-set recycling-certificates batch-id
          {
            issued-to:      (get creator batch),
            recycled-grams: (get recycled-grams batch),
            resin-type:     (get resin-type batch),
            issued-at:      stacks-block-height,
            certifier:      tx-sender
          }
        )
        (ok batch-id)
      )
      ERR-BATCH-NOT-FOUND
    )
  )
)

;; ============================================================
;; READ-ONLY QUERIES
;; ============================================================

;; Return the full actor record for a principal
(define-read-only (get-actor (who principal))
  (map-get? actors who)
)

;; Return the full batch record
(define-read-only (get-batch (batch-id uint))
  (map-get? batches batch-id)
)

;; Return the current custodian of a batch
(define-read-only (get-custody (batch-id uint))
  (map-get? batch-custody batch-id)
)

;; Return a single lifecycle event by batch and index
(define-read-only (get-lifecycle-event (batch-id uint) (event-index uint))
  (map-get? lifecycle-events { batch-id: batch-id, event-index: event-index })
)

;; Return the total number of lifecycle events logged for a batch
(define-read-only (get-event-count (batch-id uint))
  (get-batch-event-count batch-id)
)

;; Return the recycling certificate for a batch (if any)
(define-read-only (get-certificate (batch-id uint))
  (map-get? recycling-certificates batch-id)
)

;; Return aggregate statistics for a resin type
(define-read-only (get-resin-stats (resin-type uint))
  (get-resin-stats-or-default resin-type)
)

;; Return the batch-id at a given index in an actor's batch list
(define-read-only (get-actor-batch (actor principal) (index uint))
  (map-get? actor-batch-index { actor: actor, index: index })
)

;; Return contract-wide aggregate statistics
(define-read-only (get-global-stats)
  {
    total-batches:          (var-get total-batches),
    total-plastic-produced: (var-get total-plastic-produced),
    total-plastic-recycled: (var-get total-plastic-recycled),
    total-plastic-disposed: (var-get total-plastic-disposed),
    next-batch-id:          (var-get next-batch-id),
    paused:                 (var-get contract-paused)
  }
)

;; Return the recycling rate for a resin type in basis points (0-10000).
;; Example: 2500 means 25.00% of produced grams were recycled.
(define-read-only (get-recycling-rate-bps (resin-type uint))
  (let ((s (get-resin-stats-or-default resin-type)))
    (if (is-eq (get total-produced s) u0)
      u0
      (/ (* (get total-recycled s) u10000) (get total-produced s))
    )
  )
)

;; Return the global recycling rate across all resin types in basis points
(define-read-only (get-global-recycling-rate-bps)
  (let ((produced (var-get total-plastic-produced))
        (recycled (var-get total-plastic-recycled)))
    (if (is-eq produced u0)
      u0
      (/ (* recycled u10000) produced)
    )
  )
)

;; Return true if a recycling certificate has been issued for a batch
(define-read-only (is-certified (batch-id uint))
  (is-some (map-get? recycling-certificates batch-id))
)

;; Return the current stage code for a batch
(define-read-only (get-current-stage (batch-id uint))
  (match (map-get? batches batch-id)
    batch (some (get current-stage batch))
    none
  )
)

;; Return a human-readable ASCII label for a stage code
(define-read-only (stage-label (stage uint))
  (if (is-eq stage STAGE-RESIN)         (some "resin")
  (if (is-eq stage STAGE-COMPOUNDING)   (some "compounding")
  (if (is-eq stage STAGE-MANUFACTURING) (some "manufacturing")
  (if (is-eq stage STAGE-DISTRIBUTION)  (some "distribution")
  (if (is-eq stage STAGE-USE)           (some "use")
  (if (is-eq stage STAGE-COLLECTION)    (some "collection")
  (if (is-eq stage STAGE-SORTING)       (some "sorting")
  (if (is-eq stage STAGE-PROCESSING)    (some "processing")
  (if (is-eq stage STAGE-RECYCLED)      (some "recycled")
  (if (is-eq stage STAGE-DISPOSED)      (some "disposed")
  none))))))))))
)

;; Return a human-readable ASCII label for a resin type code
(define-read-only (resin-label (resin-type uint))
  (if (is-eq resin-type RESIN-PET)   (some "PET")
  (if (is-eq resin-type RESIN-HDPE)  (some "HDPE")
  (if (is-eq resin-type RESIN-PVC)   (some "PVC")
  (if (is-eq resin-type RESIN-LDPE)  (some "LDPE")
  (if (is-eq resin-type RESIN-PP)    (some "PP")
  (if (is-eq resin-type RESIN-PS)    (some "PS")
  (if (is-eq resin-type RESIN-OTHER) (some "OTHER")
  none)))))))
)
