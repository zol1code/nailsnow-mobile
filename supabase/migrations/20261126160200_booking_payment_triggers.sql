
-- NailsNow - Booking Payment Triggers
-- Stripe TEST MODE only.
-- Requires booking_payment_schema and booking_payment_functions.
-- Do not execute against the existing database manually.

BEGIN;

-- 1. Prevent checkout after cancellation

CREATE TRIGGER prevent_checkout_after_cancellation_trigger
BEFORE UPDATE
ON public.appointment_payments
FOR EACH ROW
EXECUTE FUNCTION public.prevent_checkout_after_cancellation();

-- 2. Route cancelled payments to refund

CREATE TRIGGER route_payment_to_refund_trigger
BEFORE UPDATE OF payment_status
ON public.appointment_payments
FOR EACH ROW
EXECUTE FUNCTION public.route_payment_to_refund();

-- 3. Reset reconciliation when refund becomes necessary

CREATE TRIGGER zz_reset_reconciliation_on_payment_change_trigger
BEFORE UPDATE OF payment_status
ON public.appointment_payments
FOR EACH ROW
EXECUTE FUNCTION public.reset_reconciliation_on_payment_change();

-- 4. Protect appointment financial fields

CREATE TRIGGER protect_appointment_payment_trigger
BEFORE INSERT OR UPDATE
ON public.appointments
FOR EACH ROW
EXECUTE FUNCTION public.protect_appointment_payment();

-- 5. Protect booking cancellation

CREATE TRIGGER protect_booking_cancellation_trigger
BEFORE UPDATE OF status
ON public.appointments
FOR EACH ROW
EXECUTE FUNCTION public.protect_booking_cancellation();

-- 6. Require payment before booking confirmation

CREATE TRIGGER require_payment_before_confirmation_trigger
BEFORE UPDATE OF status
ON public.appointments
FOR EACH ROW
EXECUTE FUNCTION public.require_payment_before_confirmation();

-- 7. Synchronize pending refunds

CREATE TRIGGER sync_booking_refund_pending_trigger
BEFORE UPDATE OF payment_status
ON public.appointments
FOR EACH ROW
EXECUTE FUNCTION public.sync_booking_refund_pending();

COMMIT;
