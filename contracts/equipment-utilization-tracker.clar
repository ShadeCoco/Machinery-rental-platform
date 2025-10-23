;; Machinery Rental Platform - Equipment Utilization Tracker
;; Facilitates peer-to-peer rental of industrial and construction equipment

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-invalid-amount (err u102))
(define-constant err-equipment-not-found (err u103))
(define-constant err-equipment-unavailable (err u104))
(define-constant err-rental-not-found (err u105))
(define-constant err-rental-active (err u106))
(define-constant err-insufficient-deposit (err u107))
(define-constant err-invalid-duration (err u108))
(define-constant err-already-rated (err u109))

(define-constant platform-fee-percent u5)

;; Data Variables
(define-data-var next-equipment-id uint u1)
(define-data-var next-rental-id uint u1)
(define-data-var total-equipment-listed uint u0)
(define-data-var total-rentals-completed uint u0)
(define-data-var total-revenue uint u0)

;; Data Maps

;; Equipment listings
(define-map equipment
  { equipment-id: uint }
  {
    owner: principal,
    name: (string-ascii 100),
    category: (string-ascii 50),
    daily-rate: uint,
    deposit-amount: uint,
    is-available: bool,
    total-rentals: uint,
    total-earned: uint,
    last-maintenance: uint,
    next-maintenance-due: uint
  }
)

;; Rental agreements
(define-map rentals
  { rental-id: uint }
  {
    equipment-id: uint,
    renter: principal,
    owner: principal,
    start-date: uint,
    end-date: uint,
    daily-rate: uint,
    total-cost: uint,
    deposit-paid: uint,
    is-active: bool,
    is-completed: bool,
    deposit-returned: bool
  }
)

;; Maintenance records
(define-map maintenance-records
  { equipment-id: uint, record-id: uint }
  {
    performed-by: principal,
    maintenance-type: (string-ascii 50),
    cost: uint,
    date: uint,
    notes: (string-ascii 200)
  }
)

;; User ratings and reputation
(define-map user-ratings
  { user: principal }
  {
    total-score: uint,
    rating-count: uint,
    as-owner: uint,
    as-renter: uint
  }
)

;; Individual rating records to prevent duplicates
(define-map rating-records
  { rental-id: uint, rater: principal }
  { has-rated: bool, rating: uint }
)

;; Deposit escrow
(define-map deposit-escrow
  { rental-id: uint }
  { amount: uint, locked: bool }
)

;; Equipment availability calendar
(define-map equipment-bookings
  { equipment-id: uint, date: uint }
  { is-booked: bool, rental-id: uint }
)

;; Read-only functions

;; Get equipment details
(define-read-only (get-equipment-details (equipment-id uint))
  (ok (map-get? equipment { equipment-id: equipment-id }))
)

;; Get rental details
(define-read-only (get-rental-details (rental-id uint))
  (ok (map-get? rentals { rental-id: rental-id }))
)

;; Get user ratings
(define-read-only (get-user-rating (user principal))
  (match (map-get? user-ratings { user: user })
    rating-data
      (let
        ((rating-count (get rating-count rating-data)))
        (if (> rating-count u0)
          (ok (/ (get total-score rating-data) rating-count))
          (ok u0)
        )
      )
    (ok u0)
  )
)

;; Calculate rental cost
(define-read-only (calculate-rental-cost (daily-rate uint) (days uint))
  (ok (* daily-rate days))
)

;; Check equipment availability for date range
(define-read-only (is-equipment-available (equipment-id uint) (start-date uint) (end-date uint))
  (let
    ((equip (unwrap! (map-get? equipment { equipment-id: equipment-id }) (err err-equipment-not-found))))
    (ok (get is-available equip))
  )
)

;; Get maintenance history
(define-read-only (get-maintenance-record (equipment-id uint) (record-id uint))
  (ok (map-get? maintenance-records { equipment-id: equipment-id, record-id: record-id }))
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  (ok {
    total-equipment: (var-get total-equipment-listed),
    total-rentals: (var-get total-rentals-completed),
    total-revenue: (var-get total-revenue)
  })
)

;; Public functions

;; List new equipment
(define-public (list-equipment 
    (name (string-ascii 100))
    (category (string-ascii 50))
    (daily-rate uint)
    (deposit-amount uint)
    (next-maintenance-due uint))
  (let
    ((equipment-id (var-get next-equipment-id)))
    (asserts! (> daily-rate u0) err-invalid-amount)
    (asserts! (> deposit-amount u0) err-invalid-amount)
    
    (map-set equipment
      { equipment-id: equipment-id }
      {
        owner: tx-sender,
        name: name,
        category: category,
        daily-rate: daily-rate,
        deposit-amount: deposit-amount,
        is-available: true,
        total-rentals: u0,
        total-earned: u0,
        last-maintenance: stacks-block-height,
        next-maintenance-due: next-maintenance-due
      }
    )
    
    (var-set next-equipment-id (+ equipment-id u1))
    (var-set total-equipment-listed (+ (var-get total-equipment-listed) u1))
    (ok equipment-id)
  )
)

;; Update equipment availability
(define-public (update-equipment-availability (equipment-id uint) (is-available bool))
  (let
    ((equip (unwrap! (map-get? equipment { equipment-id: equipment-id }) err-equipment-not-found)))
    (asserts! (is-eq (get owner equip) tx-sender) err-not-authorized)
    
    (map-set equipment
      { equipment-id: equipment-id }
      (merge equip { is-available: is-available })
    )
    (ok true)
  )
)

;; Book equipment rental
(define-public (book-rental (equipment-id uint) (start-date uint) (end-date uint))
  (let
    (
      (equip (unwrap! (map-get? equipment { equipment-id: equipment-id }) err-equipment-not-found))
      (rental-id (var-get next-rental-id))
      (days (- end-date start-date))
      (total-cost (* (get daily-rate equip) days))
      (deposit (get deposit-amount equip))
    )
    (asserts! (get is-available equip) err-equipment-unavailable)
    (asserts! (> days u0) err-invalid-duration)
    (asserts! (not (is-eq tx-sender (get owner equip))) err-not-authorized)
    
    ;; Transfer deposit to escrow
    (try! (stx-transfer? deposit tx-sender (as-contract tx-sender)))
    
    ;; Create rental agreement
    (map-set rentals
      { rental-id: rental-id }
      {
        equipment-id: equipment-id,
        renter: tx-sender,
        owner: (get owner equip),
        start-date: start-date,
        end-date: end-date,
        daily-rate: (get daily-rate equip),
        total-cost: total-cost,
        deposit-paid: deposit,
        is-active: true,
        is-completed: false,
        deposit-returned: false
      }
    )
    
    ;; Store deposit in escrow
    (map-set deposit-escrow
      { rental-id: rental-id }
      { amount: deposit, locked: true }
    )
    
    ;; Update equipment availability
    (map-set equipment
      { equipment-id: equipment-id }
      (merge equip { is-available: false })
    )
    
    (var-set next-rental-id (+ rental-id u1))
    (ok rental-id)
  )
)

;; Complete rental and process payment
(define-public (complete-rental (rental-id uint) (damage-deduction uint))
  (let
    (
      (rental (unwrap! (map-get? rentals { rental-id: rental-id }) err-rental-not-found))
      (equipment-id (get equipment-id rental))
      (equip (unwrap! (map-get? equipment { equipment-id: equipment-id }) err-equipment-not-found))
      (escrow (unwrap! (map-get? deposit-escrow { rental-id: rental-id }) err-rental-not-found))
      (platform-fee (/ (* (get total-cost rental) platform-fee-percent) u100))
      (owner-payment (- (get total-cost rental) platform-fee))
      (deposit-return (- (get deposit-paid rental) damage-deduction))
    )
    (asserts! (is-eq tx-sender (get owner rental)) err-not-authorized)
    (asserts! (get is-active rental) err-rental-not-found)
    (asserts! (<= damage-deduction (get deposit-paid rental)) err-invalid-amount)
    
    ;; Pay owner (minus platform fee)
    (try! (stx-transfer? owner-payment (get renter rental) (get owner rental)))
    
    ;; Return deposit (minus damage deduction) from escrow
    (if (> deposit-return u0)
      (try! (as-contract (stx-transfer? deposit-return tx-sender (get renter rental))))
      true
    )
    
    ;; Update rental status
    (map-set rentals
      { rental-id: rental-id }
      (merge rental { 
        is-active: false,
        is-completed: true,
        deposit-returned: true
      })
    )
    
    ;; Update equipment stats and availability
    (map-set equipment
      { equipment-id: equipment-id }
      (merge equip {
        is-available: true,
        total-rentals: (+ (get total-rentals equip) u1),
        total-earned: (+ (get total-earned equip) (get total-cost rental))
      })
    )
    
    ;; Update escrow
    (map-set deposit-escrow
      { rental-id: rental-id }
      { amount: u0, locked: false }
    )
    
    (var-set total-rentals-completed (+ (var-get total-rentals-completed) u1))
    (var-set total-revenue (+ (var-get total-revenue) (get total-cost rental)))
    (ok true)
  )
)

;; Log maintenance record
(define-public (log-maintenance 
    (equipment-id uint)
    (record-id uint)
    (maintenance-type (string-ascii 50))
    (cost uint)
    (notes (string-ascii 200)))
  (let
    ((equip (unwrap! (map-get? equipment { equipment-id: equipment-id }) err-equipment-not-found)))
    (asserts! (is-eq (get owner equip) tx-sender) err-not-authorized)
    
    (map-set maintenance-records
      { equipment-id: equipment-id, record-id: record-id }
      {
        performed-by: tx-sender,
        maintenance-type: maintenance-type,
        cost: cost,
        date: stacks-block-height,
        notes: notes
      }
    )
    
    ;; Update last maintenance date
    (map-set equipment
      { equipment-id: equipment-id }
      (merge equip { last-maintenance: stacks-block-height })
    )
    (ok true)
  )
)

;; Rate user after rental
(define-public (rate-user (rental-id uint) (rating uint))
  (let
    (
      (rental (unwrap! (map-get? rentals { rental-id: rental-id }) err-rental-not-found))
      (rated-user (if (is-eq tx-sender (get owner rental)) (get renter rental) (get owner rental)))
    )
    (asserts! (get is-completed rental) err-rental-active)
    (asserts! (or (is-eq tx-sender (get owner rental)) (is-eq tx-sender (get renter rental))) err-not-authorized)
    (asserts! (and (>= rating u1) (<= rating u5)) err-invalid-amount)
    (asserts! (is-none (map-get? rating-records { rental-id: rental-id, rater: tx-sender })) err-already-rated)
    
    ;; Update user ratings
    (match (map-get? user-ratings { user: rated-user })
      existing-rating
        (map-set user-ratings
          { user: rated-user }
          {
            total-score: (+ (get total-score existing-rating) rating),
            rating-count: (+ (get rating-count existing-rating) u1),
            as-owner: (get as-owner existing-rating),
            as-renter: (get as-renter existing-rating)
          }
        )
      (map-set user-ratings
        { user: rated-user }
        {
          total-score: rating,
          rating-count: u1,
          as-owner: u0,
          as-renter: u0
        }
      )
    )
    
    ;; Record rating to prevent duplicates
    (map-set rating-records
      { rental-id: rental-id, rater: tx-sender }
      { has-rated: true, rating: rating }
    )
    (ok true)
  )
)

;; title: equipment-utilization-tracker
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

