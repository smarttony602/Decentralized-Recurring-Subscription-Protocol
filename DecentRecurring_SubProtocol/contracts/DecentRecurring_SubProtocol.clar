;; Decentralized Recurring Subscription Protocol
;; A protocol for managing recurring payments using burn-block-height

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-invalid-interval (err u104))
(define-constant err-subscription-inactive (err u105))
(define-constant err-payment-not-due (err u106))
(define-constant err-insufficient-balance (err u107))
(define-constant err-already-exists (err u108))
(define-constant err-payment-failed (err u109))

;; Minimum interval: ~1 day in blocks (assuming ~10 min blocks = 144 blocks/day)
(define-constant min-interval u144)

;; Data Variables
(define-data-var platform-fee-percentage uint u250) ;; 2.5% (basis points)
(define-data-var treasury principal contract-owner)

;; Data Maps

;; Subscription Plans created by merchants
(define-map subscription-plans
    { plan-id: uint }
    {
        merchant: principal,
        name: (string-ascii 50),
        amount: uint,
        interval: uint, ;; in blocks
        active: bool,
        created-at: uint
    }
)

;; User subscriptions to plans
(define-map user-subscriptions
    { subscriber: principal, plan-id: uint }
    {
        active: bool,
        last-payment-block: uint,
        next-payment-block: uint,
        total-payments: uint,
        merchant: principal
    }
)

;; Merchant balances (pending withdrawals)
(define-map merchant-balances
    { merchant: principal }
    { balance: uint }
)

;; Auto-incrementing plan ID
(define-data-var next-plan-id uint u1)

;; Read-only functions

(define-read-only (get-subscription-plan (plan-id uint))
    (map-get? subscription-plans { plan-id: plan-id })
)

(define-read-only (get-user-subscription (subscriber principal) (plan-id uint))
    (map-get? user-subscriptions { subscriber: subscriber, plan-id: plan-id })
)

(define-read-only (get-merchant-balance (merchant principal))
    (default-to u0 (get balance (map-get? merchant-balances { merchant: merchant })))
)

(define-read-only (get-platform-fee-percentage)
    (var-get platform-fee-percentage)
)

(define-read-only (get-treasury)
    (var-get treasury)
)

(define-read-only (get-current-block-height)
    burn-block-height
)

(define-read-only (is-payment-due (subscriber principal) (plan-id uint))
    (let (
        (subscription (unwrap! (get-user-subscription subscriber plan-id) false))
        (current-block burn-block-height)
    )
        (and 
            (get active subscription)
            (>= current-block (get next-payment-block subscription))
        )
    )
)

(define-read-only (calculate-platform-fee (amount uint))
    (/ (* amount (var-get platform-fee-percentage)) u10000)
)

;; Private functions

(define-private (add-to-merchant-balance (merchant principal) (amount uint))
    (begin
        (map-set merchant-balances
            { merchant: merchant }
            { balance: (+ (get-merchant-balance merchant) amount) }
        )
        true
    )
)

;; Public functions

;; Create a new subscription plan
(define-public (create-plan (name (string-ascii 50)) (amount uint) (interval uint))
    (let (
        (plan-id (var-get next-plan-id))
        (current-block burn-block-height)
    )
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (>= interval min-interval) err-invalid-interval)
        
        (map-set subscription-plans
            { plan-id: plan-id }
            {
                merchant: tx-sender,
                name: name,
                amount: amount,
                interval: interval,
                active: true,
                created-at: current-block
            }
        )
        
        (var-set next-plan-id (+ plan-id u1))
        (ok plan-id)
    )
)

;; Subscribe to a plan
(define-public (subscribe (plan-id uint))
    (let (
        (plan (unwrap! (get-subscription-plan plan-id) err-not-found))
        (current-block burn-block-height)
        (existing-sub (get-user-subscription tx-sender plan-id))
    )
        (asserts! (get active plan) err-subscription-inactive)
        (asserts! (is-none existing-sub) err-already-exists)
        
        ;; Process first payment
        (let (
            (amount (get amount plan))
            (merchant (get merchant plan))
            (platform-fee (calculate-platform-fee amount))
            (merchant-amount (- amount platform-fee))
        )
            ;; Transfer payment from subscriber
            (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
            
            ;; Add to merchant balance
            (add-to-merchant-balance merchant merchant-amount)
            
            ;; Transfer platform fee to treasury
            (try! (as-contract (stx-transfer? platform-fee tx-sender (var-get treasury))))
            
            ;; Create subscription record
            (map-set user-subscriptions
                { subscriber: tx-sender, plan-id: plan-id }
                {
                    active: true,
                    last-payment-block: current-block,
                    next-payment-block: (+ current-block (get interval plan)),
                    total-payments: u1,
                    merchant: merchant
                }
            )
            
            (ok true)
        )
    )
)

;; Process a recurring payment (can be called by anyone)
(define-public (process-payment (subscriber principal) (plan-id uint))
    (let (
        (subscription (unwrap! (get-user-subscription subscriber plan-id) err-not-found))
        (plan (unwrap! (get-subscription-plan plan-id) err-not-found))
        (current-block burn-block-height)
    )
        (asserts! (get active subscription) err-subscription-inactive)
        (asserts! (get active plan) err-subscription-inactive)
        (asserts! (>= current-block (get next-payment-block subscription)) err-payment-not-due)
        
        (let (
            (amount (get amount plan))
            (merchant (get merchant subscription))
            (platform-fee (calculate-platform-fee amount))
            (merchant-amount (- amount platform-fee))
        )
            ;; Transfer payment from subscriber
            (try! (stx-transfer? amount subscriber (as-contract tx-sender)))
            
            ;; Add to merchant balance
            (add-to-merchant-balance merchant merchant-amount)
            
            ;; Transfer platform fee to treasury
            (try! (as-contract (stx-transfer? platform-fee tx-sender (var-get treasury))))
            
            ;; Update subscription
            (map-set user-subscriptions
                { subscriber: subscriber, plan-id: plan-id }
                (merge subscription {
                    last-payment-block: current-block,
                    next-payment-block: (+ current-block (get interval plan)),
                    total-payments: (+ (get total-payments subscription) u1)
                })
            )
            
            (ok true)
        )
    )
)

;; Unsubscribe from a plan
(define-public (unsubscribe (plan-id uint))
    (let (
        (subscription (unwrap! (get-user-subscription tx-sender plan-id) err-not-found))
    )
        (asserts! (get active subscription) err-subscription-inactive)
        
        (map-set user-subscriptions
            { subscriber: tx-sender, plan-id: plan-id }
            (merge subscription { active: false })
        )
        
        (ok true)
    )
)

;; Reactivate a subscription (requires payment)
(define-public (reactivate-subscription (plan-id uint))
    (let (
        (subscription (unwrap! (get-user-subscription tx-sender plan-id) err-not-found))
        (plan (unwrap! (get-subscription-plan plan-id) err-not-found))
        (current-block burn-block-height)
    )
        (asserts! (not (get active subscription)) err-already-exists)
        (asserts! (get active plan) err-subscription-inactive)
        
        (let (
            (amount (get amount plan))
            (merchant (get merchant plan))
            (platform-fee (calculate-platform-fee amount))
            (merchant-amount (- amount platform-fee))
        )
            ;; Process reactivation payment
            (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
            (add-to-merchant-balance merchant merchant-amount)
            (try! (as-contract (stx-transfer? platform-fee tx-sender (var-get treasury))))
            
            ;; Reactivate subscription
            (map-set user-subscriptions
                { subscriber: tx-sender, plan-id: plan-id }
                (merge subscription {
                    active: true,
                    last-payment-block: current-block,
                    next-payment-block: (+ current-block (get interval plan)),
                    total-payments: (+ (get total-payments subscription) u1)
                })
            )
            
            (ok true)
        )
    )
)

;; Merchant withdraws their balance
(define-public (withdraw-merchant-balance)
    (let (
        (balance (get-merchant-balance tx-sender))
    )
        (asserts! (> balance u0) err-insufficient-balance)
        
        ;; Reset merchant balance
        (map-set merchant-balances
            { merchant: tx-sender }
            { balance: u0 }
        )
        
        ;; Transfer funds to merchant
        (try! (as-contract (stx-transfer? balance tx-sender tx-sender)))
        
        (ok balance)
    )
)

;; Deactivate a plan (merchant only)
(define-public (deactivate-plan (plan-id uint))
    (let (
        (plan (unwrap! (get-subscription-plan plan-id) err-not-found))
    )
        (asserts! (is-eq tx-sender (get merchant plan)) err-unauthorized)
        
        (map-set subscription-plans
            { plan-id: plan-id }
            (merge plan { active: false })
        )
        
        (ok true)
    )
)

;; Admin functions

(define-public (set-platform-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= new-fee u1000) err-invalid-amount) ;; Max 10%
        (var-set platform-fee-percentage new-fee)
        (ok true)
    )
)

(define-public (set-treasury (new-treasury principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set treasury new-treasury)
        (ok true)
    )
)