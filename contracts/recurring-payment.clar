;; Recurring Payment Contract
;; Subscription services with automated monthly/yearly billing on-chain

;; Error codes
(define-constant err-invalid-amount (err u400))
(define-constant err-withdraw-insufficient-balance (err u401))
(define-constant err-no-deposit (err u402))
(define-constant err-invalid-period (err u403))
(define-constant err-subscription-not-active (err u100))
(define-constant err-too-early (err u101))
(define-constant err-insufficient-deposit (err u102))
(define-constant err-transfer-failed (err u103))
(define-constant err-no-subscription (err u104))

;; Period constants (for demo we keep block periods small)
(define-constant period-monthly u1)
(define-constant period-yearly u2)

(define-constant blocks-per-month u1)
(define-constant blocks-per-year u12)

(define-map deposits
  ((subscriber principal))
  ((balance uint)))

(define-map subscriptions
  ((subscriber principal))
  ((amount uint)
   (period uint)
   (next-charge uint)
   (recipient principal)
   (active bool)))

(define-read-only (get-deposit (who principal))
  (match (map-get? deposits { subscriber: who })
    deposit (ok (get balance deposit))
    (ok u0)))

(define-read-only (get-subscription (who principal))
  (map-get? subscriptions { subscriber: who }))

(define-private (get-period-blocks (period uint))
  (if (is-eq period period-monthly)
      blocks-per-month
      (if (is-eq period period-yearly)
          blocks-per-year
          u0)))

;; Users deposit STX into the contract. These funds are later used
;; to execute recurring subscription payments.
(define-public (deposit-funds (amount uint))
  (begin
    (asserts! (> amount u0) err-invalid-amount)
    (let
      ((sender tx-sender)
       (current (map-get? deposits { subscriber: tx-sender })))
      (let
        ((existing-balance (match current d (get balance d) u0)))
        (map-set deposits
          { subscriber: sender }
          { balance: (+ existing-balance amount) })
        (ok true))))

;; Users can withdraw unused funds from the contract.
(define-public (withdraw-funds (amount uint))
  (let
    ((caller tx-sender)
     (maybe-deposit (map-get? deposits { subscriber: tx-sender })))
    (match maybe-deposit deposit
      (let
        ((current-balance (get balance deposit)))
        (begin
          (asserts! (> amount u0) err-invalid-amount)
          (asserts! (>= current-balance amount) err-withdraw-insufficient-balance)
          (map-set deposits
            { subscriber: caller }
            { balance: (- current-balance amount) })
          (let
            ((transfer-result (as-contract (stx-transfer? amount tx-sender caller))))
            (match transfer-result success
              (ok success)
              failure err-transfer-failed))))
      err-no-deposit)))

;; Create or update a subscription.
;; amount   - charge amount in micro-STX per period
;; period   - period-monthly (u1) or period-yearly (u2)
;; recipient - merchant/creator who receives the funds
(define-public (create-subscription (amount uint) (period uint) (recipient principal))
  (begin
    (asserts! (> amount u0) err-invalid-amount)
    (let ((period-blocks (get-period-blocks period)))
      (asserts! (> period-blocks u0) err-invalid-period)
      (let ((sender tx-sender))
        (map-set subscriptions
          { subscriber: sender }
          { amount: amount
            period: period
            next-charge: (+ block-height period-blocks)
            recipient: recipient
            active: true })
        (ok true))))

(define-public (cancel-subscription)
  (let
    ((sender tx-sender)
     (maybe-sub (map-get? subscriptions { subscriber: tx-sender })))
    (match maybe-sub subscription
      (begin
        (map-set subscriptions
          { subscriber: sender }
          { amount: (get amount subscription)
            period: (get period subscription)
            next-charge: (get next-charge subscription)
            recipient: (get recipient subscription)
            active: false })
        (ok true))
      err-no-subscription)))

;; Anyone (e.g. a keeper bot) can call this to process the next
;; charge for a subscriber, as long as the subscription is due and
;; there is enough deposited balance.
(define-public (process-subscription (subscriber principal))
  (let
    ((maybe-sub (map-get? subscriptions { subscriber: subscriber })))
    (match maybe-sub subscription
      (let
        ((amount (get amount subscription))
         (period (get period subscription))
         (next-charge (get next-charge subscription))
         (recipient (get recipient subscription))
         (active (get active subscription))
         (maybe-deposit (map-get? deposits { subscriber: subscriber })))
        (begin
          (asserts! active err-subscription-not-active)
          (asserts! (>= block-height next-charge) err-too-early)
          (let
            ((available (match maybe-deposit d (get balance d) u0)))
            (asserts! (>= available amount) err-insufficient-deposit)
            (map-set deposits
              { subscriber: subscriber }
              { balance: (- available amount) })
            (let
              ((transfer-result (as-contract (stx-transfer? amount tx-sender recipient))))
              (match transfer-result success
                (begin
                  (let ((period-blocks (get-period-blocks period)))
                    (map-set subscriptions
                      { subscriber: subscriber }
                      { amount: amount
                        period: period
                        next-charge: (+ next-charge period-blocks)
                        recipient: recipient
                        active: active }))
                  (ok success))
                failure err-transfer-failed)))))
      err-no-subscription)))
