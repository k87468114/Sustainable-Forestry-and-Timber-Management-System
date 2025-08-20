;; Carbon Offset Verification Contract
;; Manages carbon sequestration calculation, verification, and credit issuance

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u400))
(define-constant ERR-PROJECT-NOT-FOUND (err u401))
(define-constant ERR-CREDIT-NOT-FOUND (err u402))
(define-constant ERR-INVALID-INPUT (err u403))
(define-constant ERR-INSUFFICIENT-CREDITS (err u404))
(define-constant ERR-PROJECT-NOT-VERIFIED (err u405))
(define-constant ERR-MEASUREMENT-NOT-FOUND (err u406))
(define-constant ERR-CREDIT-RETIRED (err u407))
(define-constant ERR-VERIFICATION-EXPIRED (err u408))

;; Carbon calculation constants (in kg CO2 per unit)
(define-constant CARBON-PER-CUBIC-METER u500) ;; Average CO2 sequestration per cubic meter of wood
(define-constant CARBON-PER-TREE u22) ;; Average CO2 sequestration per tree per year
(define-constant SOIL-CARBON-FACTOR u150) ;; Soil carbon storage per hectare

;; Data Variables
(define-data-var next-project-id uint u1)
(define-data-var next-credit-id uint u1)
(define-data-var next-measurement-id uint u1)
(define-data-var carbon-price uint u50000000) ;; Price per tonne CO2 in microSTX

;; Data Maps
(define-map carbon-projects
  { project-id: uint }
  {
    parcel-id: uint,
    project-owner: principal,
    project-name: (string-ascii 100),
    project-type: (string-ascii 50), ;; afforestation, reforestation, conservation, improved-management
    baseline-carbon: uint, ;; tonnes CO2
    target-carbon: uint, ;; tonnes CO2
    project-area: uint, ;; hectares
    start-date: uint,
    crediting-period: uint, ;; in blocks
    methodology: (string-ascii 100),
    verification-standard: (string-ascii 50), ;; VCS, Gold-Standard, CAR, etc.
    status: (string-ascii 20), ;; active, verified, suspended, completed
    last-verification: uint,
    next-verification-due: uint
  }
)

(define-map carbon-measurements
  { measurement-id: uint }
  {
    project-id: uint,
    measurement-date: uint,
    measurer: principal,
    biomass-carbon: uint, ;; tonnes CO2
    soil-carbon: uint, ;; tonnes CO2
    total-carbon: uint, ;; tonnes CO2
    measurement-method: (string-ascii 100),
    confidence-level: uint, ;; percentage
    verified: bool,
    verifier: (optional principal),
    verification-date: (optional uint)
  }
)

(define-map carbon-credits
  { credit-id: uint }
  {
    project-id: uint,
    owner: principal,
    vintage: uint, ;; year of generation
    quantity: uint, ;; tonnes CO2
    serial-number: (string-ascii 100),
    issue-date: uint,
    verification-report: (string-ascii 200),
    status: (string-ascii 20), ;; active, transferred, retired
    retirement-date: (optional uint),
    retirement-reason: (optional (string-ascii 200))
  }
)

(define-map credit-transfers
  { transfer-id: uint }
  {
    credit-id: uint,
    from-owner: principal,
    to-owner: principal,
    quantity: uint,
    transfer-date: uint,
    transfer-price: uint,
    verified: bool
  }
)

(define-map authorized-verifiers principal
  {
    standards: (list 10 (string-ascii 50)),
    accreditation: (string-ascii 100),
    active: bool
  }
)

(define-map project-monitoring
  { project-id: uint, monitoring-period: uint }
  {
    period-start: uint,
    period-end: uint,
    carbon-sequestered: uint,
    leakage-risk: uint, ;; percentage
    permanence-risk: uint, ;; percentage
    additionality-verified: bool,
    monitoring-report: (string-ascii 500)
  }
)

(define-map reforestation-activities
  { activity-id: uint }
  {
    project-id: uint,
    activity-date: uint,
    trees-planted: uint,
    species-planted: (string-ascii 200),
    survival-rate: uint, ;; percentage
    area-covered: uint, ;; hectares
    expected-sequestration: uint ;; tonnes CO2 over project lifetime
  }
)

(define-data-var next-transfer-id uint u1)
(define-data-var next-activity-id uint u1)

;; Authorization Functions
(define-public (authorize-verifier
  (verifier principal)
  (standards (list 10 (string-ascii 50)))
  (accreditation (string-ascii 100))
)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> (len standards) u0) ERR-INVALID-INPUT)

    (ok (map-set authorized-verifiers verifier {
      standards: standards,
      accreditation: accreditation,
      active: true
    }))
  )
)

;; Carbon Project Management
(define-public (register-carbon-project
  (parcel-id uint)
  (project-name (string-ascii 100))
  (project-type (string-ascii 50))
  (baseline-carbon uint)
  (target-carbon uint)
  (project-area uint)
  (crediting-period uint)
  (methodology (string-ascii 100))
  (verification-standard (string-ascii 50))
)
  (let
    (
      (project-id (var-get next-project-id))
      (next-verification (+ block-height u26280)) ;; ~6 months
    )
    (asserts! (> (len project-name) u0) ERR-INVALID-INPUT)
    (asserts! (> target-carbon baseline-carbon) ERR-INVALID-INPUT)
    (asserts! (> project-area u0) ERR-INVALID-INPUT)
    (asserts! (> crediting-period u0) ERR-INVALID-INPUT)

    ;; Register the project
    (map-set carbon-projects
      { project-id: project-id }
      {
        parcel-id: parcel-id,
        project-owner: tx-sender,
        project-name: project-name,
        project-type: project-type,
        baseline-carbon: baseline-carbon,
        target-carbon: target-carbon,
        project-area: project-area,
        start-date: block-height,
        crediting-period: crediting-period,
        methodology: methodology,
        verification-standard: verification-standard,
        status: "active",
        last-verification: u0,
        next-verification-due: next-verification
      }
    )

    ;; Increment project ID counter
    (var-set next-project-id (+ project-id u1))

    (ok project-id)
  )
)

;; Carbon Measurement
(define-public (record-carbon-measurement
  (project-id uint)
  (biomass-carbon uint)
  (soil-carbon uint)
  (measurement-method (string-ascii 100))
  (confidence-level uint)
)
  (let
    (
      (project (unwrap! (map-get? carbon-projects { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
      (measurement-id (var-get next-measurement-id))
      (total-carbon (+ biomass-carbon soil-carbon))
    )
    (asserts! (is-eq tx-sender (get project-owner project)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status project) "active") ERR-PROJECT-NOT-VERIFIED)
    (asserts! (> total-carbon u0) ERR-INVALID-INPUT)
    (asserts! (and (>= confidence-level u50) (<= confidence-level u100)) ERR-INVALID-INPUT)

    ;; Record the measurement
    (map-set carbon-measurements
      { measurement-id: measurement-id }
      {
        project-id: project-id,
        measurement-date: block-height,
        measurer: tx-sender,
        biomass-carbon: biomass-carbon,
        soil-carbon: soil-carbon,
        total-carbon: total-carbon,
        measurement-method: measurement-method,
        confidence-level: confidence-level,
        verified: false,
        verifier: none,
        verification-date: none
      }
    )

    ;; Increment measurement ID counter
    (var-set next-measurement-id (+ measurement-id u1))

    (ok measurement-id)
  )
)

;; Verify Carbon Measurement
(define-public (verify-carbon-measurement (measurement-id uint))
  (let
    (
      (measurement (unwrap! (map-get? carbon-measurements { measurement-id: measurement-id }) ERR-MEASUREMENT-NOT-FOUND))
      (verifier-info (map-get? authorized-verifiers tx-sender))
    )
    (asserts! (is-some verifier-info) ERR-NOT-AUTHORIZED)
    (asserts! (get active (unwrap-panic verifier-info)) ERR-NOT-AUTHORIZED)
    (asserts! (not (get verified measurement)) ERR-INVALID-INPUT)

    (ok (map-set carbon-measurements
      { measurement-id: measurement-id }
      (merge measurement {
        verified: true,
        verifier: (some tx-sender),
        verification-date: (some block-height)
      })
    ))
  )
)

;; Issue Carbon Credits
(define-public (issue-carbon-credits
  (project-id uint)
  (measurement-id uint)
  (quantity uint)
  (vintage uint)
  (verification-report (string-ascii 200))
)
  (let
    (
      (project (unwrap! (map-get? carbon-projects { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
      (measurement (unwrap! (map-get? carbon-measurements { measurement-id: measurement-id }) ERR-MEASUREMENT-NOT-FOUND))
      (credit-id (var-get next-credit-id))
      (serial-number (concat (concat "CC-" (int-to-ascii project-id)) (concat "-" (int-to-ascii credit-id))))
      (verifier-info (map-get? authorized-verifiers tx-sender))
    )
    (asserts! (is-some verifier-info) ERR-NOT-AUTHORIZED)
    (asserts! (get active (unwrap-panic verifier-info)) ERR-NOT-AUTHORIZED)
    (asserts! (get verified measurement) ERR-PROJECT-NOT-VERIFIED)
    (asserts! (is-eq (get project-id measurement) project-id) ERR-INVALID-INPUT)
    (asserts! (> quantity u0) ERR-INVALID-INPUT)
    (asserts! (<= quantity (get total-carbon measurement)) ERR-INVALID-INPUT)

    ;; Issue the credits
    (map-set carbon-credits
      { credit-id: credit-id }
      {
        project-id: project-id,
        owner: (get project-owner project),
        vintage: vintage,
        quantity: quantity,
        serial-number: serial-number,
        issue-date: block-height,
        verification-report: verification-report,
        status: "active",
        retirement-date: none,
        retirement-reason: none
      }
    )

    ;; Increment credit ID counter
    (var-set next-credit-id (+ credit-id u1))

    (ok credit-id)
  )
)

;; Transfer Carbon Credits
(define-public (transfer-carbon-credits
  (credit-id uint)
  (to-owner principal)
  (quantity uint)
  (transfer-price uint)
)
  (let
    (
      (credit (unwrap! (map-get? carbon-credits { credit-id: credit-id }) ERR-CREDIT-NOT-FOUND))
      (transfer-id (var-get next-transfer-id))
    )
    (asserts! (is-eq tx-sender (get owner credit)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status credit) "active") ERR-CREDIT-RETIRED)
    (asserts! (> quantity u0) ERR-INVALID-INPUT)
    (asserts! (<= quantity (get quantity credit)) ERR-INSUFFICIENT-CREDITS)
    (asserts! (not (is-eq tx-sender to-owner)) ERR-INVALID-INPUT)

    ;; Process payment if price > 0
    (if (> transfer-price u0)
      (try! (stx-transfer? transfer-price to-owner tx-sender))
      true
    )

    ;; Update credit ownership
    (map-set carbon-credits
      { credit-id: credit-id }
      (merge credit {
        owner: to-owner,
        status: "transferred"
      })
    )

    ;; Record transfer
    (map-set credit-transfers
      { transfer-id: transfer-id }
      {
        credit-id: credit-id,
        from-owner: tx-sender,
        to-owner: to-owner,
        quantity: quantity,
        transfer-date: block-height,
        transfer-price: transfer-price,
        verified: false
      }
    )

    ;; Increment transfer ID counter
    (var-set next-transfer-id (+ transfer-id u1))

    (ok transfer-id)
  )
)

;; Retire Carbon Credits
(define-public (retire-carbon-credits
  (credit-id uint)
  (retirement-reason (string-ascii 200))
)
  (let
    (
      (credit (unwrap! (map-get? carbon-credits { credit-id: credit-id }) ERR-CREDIT-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get owner credit)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status credit) "active") ERR-CREDIT-RETIRED)
    (asserts! (> (len retirement-reason) u0) ERR-INVALID-INPUT)

    (ok (map-set carbon-credits
      { credit-id: credit-id }
      (merge credit {
        status: "retired",
        retirement-date: (some block-height),
        retirement-reason: (some retirement-reason)
      })
    ))
  )
)

;; Record Reforestation Activity
(define-public (record-reforestation-activity
  (project-id uint)
  (trees-planted uint)
  (species-planted (string-ascii 200))
  (area-covered uint)
  (expected-sequestration uint)
)
  (let
    (
      (project (unwrap! (map-get? carbon-projects { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
      (activity-id (var-get next-activity-id))
    )
    (asserts! (is-eq tx-sender (get project-owner project)) ERR-NOT-AUTHORIZED)
    (asserts! (> trees-planted u0) ERR-INVALID-INPUT)
    (asserts! (> area-covered u0) ERR-INVALID-INPUT)

    ;; Record the activity
    (map-set reforestation-activities
      { activity-id: activity-id }
      {
        project-id: project-id,
        activity-date: block-height,
        trees-planted: trees-planted,
        species-planted: species-planted,
        survival-rate: u100, ;; Initial assumption, to be updated
        area-covered: area-covered,
        expected-sequestration: expected-sequestration
      }
    )

    ;; Increment activity ID counter
    (var-set next-activity-id (+ activity-id u1))

    (ok activity-id)
  )
)

;; Calculate Expected Carbon Sequestration
(define-public (calculate-sequestration-potential
  (project-area uint)
  (trees-per-hectare uint)
  (years uint)
)
  (let
    (
      (total-trees (* project-area trees-per-hectare))
      (annual-sequestration (* total-trees CARBON-PER-TREE))
      (total-sequestration (* annual-sequestration years))
      (soil-sequestration (* project-area SOIL-CARBON-FACTOR))
    )
    (ok (+ total-sequestration soil-sequestration))
  )
)

;; Read-only Functions
(define-read-only (get-carbon-project (project-id uint))
  (map-get? carbon-projects { project-id: project-id })
)

(define-read-only (get-carbon-measurement (measurement-id uint))
  (map-get? carbon-measurements { measurement-id: measurement-id })
)

(define-read-only (get-carbon-credit (credit-id uint))
  (map-get? carbon-credits { credit-id: credit-id })
)

(define-read-only (get-credit-transfer (transfer-id uint))
  (map-get? credit-transfers { transfer-id: transfer-id })
)

(define-read-only (get-reforestation-activity (activity-id uint))
  (map-get? reforestation-activities { activity-id: activity-id })
)

(define-read-only (get-project-monitoring (project-id uint) (monitoring-period uint))
  (map-get? project-monitoring { project-id: project-id, monitoring-period: monitoring-period })
)

(define-read-only (get-next-project-id)
  (var-get next-project-id)
)

(define-read-only (get-next-credit-id)
  (var-get next-credit-id)
)

(define-read-only (get-carbon-price)
  (var-get carbon-price)
)

(define-read-only (is-authorized-verifier (verifier principal))
  (match (map-get? authorized-verifiers verifier)
    some-info (get active some-info)
    false
  )
)

;; Administrative Functions
(define-public (set-carbon-price (new-price uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> new-price u0) ERR-INVALID-INPUT)
    (ok (var-set carbon-price new-price))
  )
)

(define-public (update-project-status (project-id uint) (new-status (string-ascii 20)))
  (let
    (
      (project (unwrap! (map-get? carbon-projects { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)

    (ok (map-set carbon-projects
      { project-id: project-id }
      (merge project { status: new-status })
    ))
  )
)
