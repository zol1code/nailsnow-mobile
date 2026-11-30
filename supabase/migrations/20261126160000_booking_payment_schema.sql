
-- NailsNow - Booking Payment Schema
-- Stripe TEST MODE only.
-- Do not execute against the existing database manually.

BEGIN;

-- 1. Financial columns on appointments

ALTER TABLE public.appointments
    ADD COLUMN payment_status text NOT NULL DEFAULT 'unpaid',
    ADD COLUMN stripe_payment_intent_id text,
    ADD COLUMN paid_at timestamptz,
    ADD COLUMN currency text NOT NULL DEFAULT 'eur',
    ADD COLUMN service_fee numeric(10,2) NOT NULL DEFAULT 0;

CREATE UNIQUE INDEX appointments_stripe_payment_intent_unique
ON public.appointments (stripe_payment_intent_id)
WHERE stripe_payment_intent_id IS NOT NULL;

-- 2. Appointment payments

CREATE TABLE public.appointment_payments (
    id uuid NOT NULL DEFAULT gen_random_uuid(),
    appointment_id uuid NOT NULL,
    customer_id uuid NOT NULL,
    designer_id uuid NOT NULL,

    stripe_payment_intent_id text,
    stripe_checkout_session_id text,
    stripe_transfer_id text,
    stripe_refund_id text,

    currency text NOT NULL DEFAULT 'eur',
    amount_total_cents bigint NOT NULL,
    platform_fee_cents bigint NOT NULL DEFAULT 0,

    designer_amount_cents bigint
        GENERATED ALWAYS AS (
            amount_total_cents - platform_fee_cents
        ) STORED,

    payment_status text NOT NULL DEFAULT 'pending',
    transfer_status text NOT NULL DEFAULT 'not_started',
    livemode boolean NOT NULL DEFAULT false,

    paid_at timestamptz,
    transferred_at timestamptz,
    refunded_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),

    -- Checkout protection

    stripe_idempotency_key text,
    checkout_creation_started_at timestamptz,
    checkout_expires_at timestamptz,
    checkout_request jsonb,
    last_checkout_error text,

    -- Cancellation

    cancellation_requested_at timestamptz,
    cancellation_requested_by uuid,
    cancellation_reason text,
    cancellation_target_status text,

    -- Refunds

    refund_requested_at timestamptz,
    refund_idempotency_key text,
    refund_status text,
    refund_amount_cents bigint,
    last_refund_error text,

    -- Automatic reconciliation

    reconciliation_attempts integer NOT NULL DEFAULT 0,
    last_reconciliation_at timestamptz,
    next_reconciliation_at timestamptz,
    reconciliation_locked_until timestamptz,
    reconciliation_lock_token uuid,
    reconciliation_required boolean NOT NULL DEFAULT false,
    reconciliation_error text,

    -- Primary key

    CONSTRAINT appointment_payments_pkey
        PRIMARY KEY (id),

    -- Foreign keys

    CONSTRAINT appointment_payments_appointment_id_fkey
        FOREIGN KEY (appointment_id)
        REFERENCES public.appointments(id)
        ON DELETE RESTRICT,

    CONSTRAINT appointment_payments_customer_id_fkey
        FOREIGN KEY (customer_id)
        REFERENCES auth.users(id)
        ON DELETE RESTRICT,

    CONSTRAINT appointment_payments_designer_id_fkey
        FOREIGN KEY (designer_id)
        REFERENCES auth.users(id)
        ON DELETE RESTRICT,

    -- Unique constraints

    CONSTRAINT appointment_payments_one_per_appointment
        UNIQUE (appointment_id),

    CONSTRAINT appointment_payments_stripe_checkout_session_id_key
        UNIQUE (stripe_checkout_session_id),

    CONSTRAINT appointment_payments_stripe_payment_intent_id_key
        UNIQUE (stripe_payment_intent_id),

    CONSTRAINT appointment_payments_stripe_transfer_id_key
        UNIQUE (stripe_transfer_id),

    -- Financial validation

    CONSTRAINT appointment_payments_amount_total_cents_check
        CHECK (amount_total_cents > 0),

    CONSTRAINT appointment_payments_platform_fee_cents_check
        CHECK (platform_fee_cents >= 0),

    CONSTRAINT appointment_payments_fee_limit
        CHECK (platform_fee_cents <= amount_total_cents),

    CONSTRAINT appointment_payments_currency_check
        CHECK (currency = 'eur'),

    CONSTRAINT appointment_payments_livemode_check
        CHECK (livemode = false),

    -- Payment lifecycle

    CONSTRAINT appointment_payments_payment_status_check
        CHECK (
            payment_status IN (
                'pending',
                'processing',
                'paid',
                'failed',
                'cancelled',
                'expired',
                'refund_pending',
                'partially_refunded',
                'refunded'
            )
        ),

    CONSTRAINT appointment_payments_transfer_status_check
        CHECK (
            transfer_status IN (
                'not_started',
                'pending',
                'transferred',
                'reversed'
            )
        ),

    -- Cancellation validation

    CONSTRAINT appointment_payments_cancellation_target_check
        CHECK (
            cancellation_target_status IN (
                'cancelled',
                'declined'
            )
        ),

    -- Refund validation

    CONSTRAINT appointment_payments_refund_status_check
        CHECK (
            refund_status IN (
                'pending',
                'requires_action',
                'succeeded',
                'failed',
                'cancelled'
            )
        ),

    CONSTRAINT appointment_payments_refund_amount_check
        CHECK (
            refund_amount_cents >= 0
            AND refund_amount_cents <= amount_total_cents
        )
);

-- 3. Independent indexes

CREATE INDEX appointment_payments_customer_idx
ON public.appointment_payments (customer_id);

CREATE INDEX appointment_payments_designer_idx
ON public.appointment_payments (designer_id);

CREATE INDEX appointment_payments_status_idx
ON public.appointment_payments (payment_status);

CREATE UNIQUE INDEX appointment_payments_idempotency_key_unique
ON public.appointment_payments (stripe_idempotency_key)
WHERE stripe_idempotency_key IS NOT NULL;

CREATE UNIQUE INDEX appointment_payments_refund_idempotency_unique
ON public.appointment_payments (refund_idempotency_key)
WHERE refund_idempotency_key IS NOT NULL;

CREATE INDEX appointment_payments_reconciliation_idx
ON public.appointment_payments (
    next_reconciliation_at,
    updated_at
)
WHERE livemode = false
AND payment_status IN (
    'pending',
    'processing',
    'refund_pending'
);

-- 4. Initial security

ALTER TABLE public.appointment_payments
    ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.appointment_payments
    NO FORCE ROW LEVEL SECURITY;

REVOKE ALL PRIVILEGES
ON TABLE public.appointment_payments
FROM PUBLIC, anon, authenticated;

GRANT ALL PRIVILEGES
ON TABLE public.appointment_payments
TO service_role;

COMMIT;
