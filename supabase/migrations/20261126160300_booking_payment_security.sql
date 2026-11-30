
-- NailsNow - Booking Payment Security
-- Stripe TEST MODE only.
-- Do not execute against the existing database manually.

BEGIN;

-- 1. Enable Row Level Security

ALTER TABLE public.appointment_payments
    ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.appointments
    ENABLE ROW LEVEL SECURITY;

-- 2. Remove unnecessary payment permissions

REVOKE ALL PRIVILEGES
ON TABLE public.appointment_payments
FROM PUBLIC, anon, authenticated;

-- 3. Allow authenticated users to read safe columns

GRANT SELECT (
    id,
    appointment_id,
    customer_id,
    designer_id,
    currency,
    amount_total_cents,
    platform_fee_cents,
    designer_amount_cents,
    payment_status,
    transfer_status,
    livemode,
    paid_at,
    transferred_at,
    refunded_at,
    created_at,
    updated_at
)
ON TABLE public.appointment_payments
TO authenticated;

-- 4. Customer payment access

CREATE POLICY "Customers can view their own appointment payments"
ON public.appointment_payments
AS PERMISSIVE
FOR SELECT
TO authenticated
USING (
    customer_id = (SELECT auth.uid())
);

-- 5. Designer payment access

CREATE POLICY "Designers can view payments for their appointments"
ON public.appointment_payments
AS PERMISSIVE
FOR SELECT
TO authenticated
USING (
    designer_id = (SELECT auth.uid())
);

-- 6. Backend payment permissions

GRANT ALL PRIVILEGES
ON TABLE public.appointment_payments
TO service_role;

-- 7. Remove unnecessary appointment permissions

REVOKE ALL PRIVILEGES
ON TABLE public.appointments
FROM PUBLIC, anon, authenticated;

-- 8. Authenticated appointment permissions

GRANT SELECT, INSERT
ON TABLE public.appointments
TO authenticated;

GRANT UPDATE (status)
ON TABLE public.appointments
TO authenticated;

-- 9. Backend appointment permissions

GRANT ALL PRIVILEGES
ON TABLE public.appointments
TO service_role;

COMMIT;
