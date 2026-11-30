-- NailsNow: financial functions (Stripe TEST MODE only).
-- Source: database function export; ACLs updated after the export.
-- Do not run manually against the existing database.
BEGIN;

CREATE OR REPLACE FUNCTION public.cancel_unstarted_checkout(p_appointment_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
    v_appointment public.appointments%ROWTYPE;
    v_payment public.appointment_payments%ROWTYPE;
BEGIN
    SELECT *
    INTO STRICT v_appointment
    FROM public.appointments
    WHERE id = p_appointment_id
    FOR UPDATE;

    SELECT *
    INTO STRICT v_payment
    FROM public.appointment_payments
    WHERE appointment_id = p_appointment_id
    FOR UPDATE;

    IF v_payment.livemode IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'LIVE_PAYMENTS_DISABLED';
    END IF;

    IF v_payment.cancellation_requested_at IS NULL
       OR v_payment.cancellation_target_status IS NULL
       OR v_appointment.status <> 'pending'
       OR v_appointment.payment_status <> 'unpaid'
       OR v_payment.payment_status <> 'pending' THEN
        RETURN false;
    END IF;

    IF v_payment.stripe_checkout_session_id IS NOT NULL
       OR v_payment.stripe_payment_intent_id IS NOT NULL
       OR v_payment.checkout_creation_started_at IS NOT NULL
       OR v_payment.checkout_request IS NOT NULL
       OR v_payment.stripe_idempotency_key IS NOT NULL THEN
        RETURN false;
    END IF;

    UPDATE public.appointment_payments
    SET payment_status = 'cancelled',
        updated_at = now()
    WHERE id = v_payment.id;

    UPDATE public.appointments
    SET status = v_payment.cancellation_target_status
    WHERE id = p_appointment_id;

    RETURN true;
END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.cancel_unstarted_checkout(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cancel_unstarted_checkout(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.claim_payment_reconciliation(p_limit integer DEFAULT 10)
 RETURNS SETOF public.appointment_payments
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN

    IF p_limit IS NULL
       OR p_limit < 1
       OR p_limit > 50 THEN
        RAISE EXCEPTION 'INVALID_BATCH_LIMIT';
    END IF;

    RETURN QUERY

    WITH candidates AS (
        SELECT p.id
        FROM public.appointment_payments p
        WHERE p.livemode = false

          AND p.payment_status IN (
              'pending',
              'processing',
              'refund_pending'
          )

          AND p.reconciliation_required = false

          AND (
              p.next_reconciliation_at IS NULL
              OR p.next_reconciliation_at <= now()
          )

          AND (
              p.reconciliation_locked_until IS NULL
              OR p.reconciliation_locked_until <= now()
          )

          AND (
              p.cancellation_requested_at IS NOT NULL
              OR p.payment_status = 'refund_pending'
              OR p.updated_at <= now() - interval '5 minutes'
          )

        ORDER BY
            p.next_reconciliation_at NULLS FIRST,
            p.updated_at,
            p.id

        LIMIT p_limit

        FOR UPDATE SKIP LOCKED
    )

    UPDATE public.appointment_payments p

    SET reconciliation_attempts =
            p.reconciliation_attempts + 1,

        last_reconciliation_at = now(),

        reconciliation_locked_until =
            now() + interval '5 minutes',

        reconciliation_lock_token =
            gen_random_uuid()

    FROM candidates c

    WHERE p.id = c.id

    RETURNING p.*;

END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.claim_payment_reconciliation(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_payment_reconciliation(integer) TO service_role;

CREATE OR REPLACE FUNCTION public.complete_booking_refund(p_appointment_id uuid, p_refund_id text, p_payment_intent_id text, p_amount_cents bigint, p_refund_status text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
    v_appointment public.appointments%ROWTYPE;
    v_payment public.appointment_payments%ROWTYPE;
    v_target_status text;
BEGIN
    SELECT *
    INTO STRICT v_appointment
    FROM public.appointments
    WHERE id = p_appointment_id
    FOR UPDATE;

    SELECT *
    INTO STRICT v_payment
    FROM public.appointment_payments
    WHERE appointment_id = p_appointment_id
    FOR UPDATE;

    IF v_payment.livemode IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'LIVE_PAYMENTS_DISABLED';
    END IF;

    IF p_refund_id IS NULL
       OR left(p_refund_id, 3) <> 're_'
       OR p_payment_intent_id IS NULL
       OR p_payment_intent_id
           IS DISTINCT FROM v_payment.stripe_payment_intent_id
       OR p_amount_cents IS NULL
       OR p_amount_cents
           IS DISTINCT FROM v_payment.refund_amount_cents
       OR p_amount_cents
           IS DISTINCT FROM v_payment.amount_total_cents
       OR v_payment.refund_requested_at IS NULL THEN
        RAISE EXCEPTION 'INVALID_REFUND';
    END IF;

    IF v_payment.stripe_refund_id IS NOT NULL
       AND v_payment.stripe_refund_id
           IS DISTINCT FROM p_refund_id THEN
        RAISE EXCEPTION 'REFUND_CONFLICT';
    END IF;

    IF v_payment.payment_status = 'refunded' THEN
        RETURN;
    END IF;

    IF v_payment.payment_status
        IS DISTINCT FROM 'refund_pending' THEN
        RAISE EXCEPTION 'INVALID_REFUND_STATE';
    END IF;

    IF p_refund_status = 'canceled' THEN
            p_refund_status := 'cancelled';
        END IF;

        IF p_refund_status IS NULL
       OR p_refund_status NOT IN (
           'pending',
           'requires_action',
           'succeeded',
           'failed',
           'cancelled'
       ) THEN
        RAISE EXCEPTION 'INVALID_REFUND_STATUS';
    END IF;

    IF v_payment.refund_status IN ('failed', 'cancelled')
       AND p_refund_status <> 'succeeded' THEN
        RETURN;
    END IF;

    UPDATE public.appointment_payments
    SET stripe_refund_id = p_refund_id,
        refund_status = p_refund_status,
        updated_at = now()
    WHERE id = v_payment.id;

    IF p_refund_status = 'succeeded' THEN

        v_target_status := COALESCE(
            v_payment.cancellation_target_status,
            CASE
                WHEN v_appointment.status = 'declined'
                THEN 'declined'
                ELSE 'cancelled'
            END
        );

        UPDATE public.appointment_payments
        SET payment_status = 'refunded',
            refunded_at = now(),
            updated_at = now()
        WHERE id = v_payment.id;

        UPDATE public.appointments
        SET payment_status = 'refunded',
            status = v_target_status
        WHERE id = p_appointment_id;

    END IF;
END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.complete_booking_refund(uuid, text, text, bigint, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.complete_booking_refund(uuid, text, text, bigint, text) TO service_role;

CREATE OR REPLACE FUNCTION public.confirm_booking_payment(p_session_id text, p_payment_intent_id text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
    v_payment public.appointment_payments%ROWTYPE;
    v_appointment public.appointments%ROWTYPE;
    v_appointment_id uuid;
    v_paid_at timestamptz;
    v_payment_status text;
BEGIN
    IF p_session_id IS NULL
       OR p_payment_intent_id IS NULL
       OR left(p_session_id, 8) <> 'cs_test_'
       OR left(p_payment_intent_id, 3) <> 'pi_' THEN
        RAISE EXCEPTION 'INVALID_PAYMENT';
    END IF;

    SELECT appointment_id
    INTO STRICT v_appointment_id
    FROM public.appointment_payments
    WHERE stripe_checkout_session_id = p_session_id;

    SELECT *
    INTO STRICT v_appointment
    FROM public.appointments
    WHERE id = v_appointment_id
    FOR UPDATE;

    SELECT *
    INTO STRICT v_payment
    FROM public.appointment_payments
    WHERE stripe_checkout_session_id = p_session_id
      AND appointment_id = v_appointment.id
    FOR UPDATE;

    IF v_payment.livemode IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'LIVE_PAYMENTS_DISABLED';
    END IF;

    IF v_appointment.customer_id
           IS DISTINCT FROM v_payment.customer_id
       OR v_appointment.designer_id
           IS DISTINCT FROM v_payment.designer_id
       OR v_appointment.price * 100
           IS DISTINCT FROM v_payment.amount_total_cents
       OR v_appointment.currency
           IS DISTINCT FROM v_payment.currency THEN
        RAISE EXCEPTION 'PAYMENT_DETAILS_MISMATCH';
    END IF;

    IF v_payment.payment_status IN (
        'paid',
        'refund_pending',
        'partially_refunded',
        'refunded'
    ) THEN
        IF v_payment.stripe_payment_intent_id
            = p_payment_intent_id THEN
            RETURN;
        END IF;

        RAISE EXCEPTION 'PAYMENT_CONFLICT';
    END IF;

    IF v_payment.payment_status NOT IN (
        'pending',
        'processing',
        'cancelled',
        'expired',
        'failed'
    ) THEN
        RAISE EXCEPTION 'INVALID_PAYMENT_STATE';
    END IF;

    IF v_appointment.payment_status
        IS DISTINCT FROM 'unpaid' THEN
        RAISE EXCEPTION 'INVALID_APPOINTMENT_PAYMENT_STATE';
    END IF;

    IF v_appointment.status IN (
        'cancelled',
        'declined'
    ) THEN
        v_payment_status := 'refund_pending';

    ELSIF v_appointment.status = 'pending' THEN

        IF v_payment.cancellation_requested_at
            IS NOT NULL THEN
            v_payment_status := 'refund_pending';
        ELSE
            v_payment_status := 'paid';
        END IF;

    ELSE
        RAISE EXCEPTION 'INVALID_APPOINTMENT_STATE';
    END IF;

    v_paid_at := now();

    UPDATE public.appointment_payments
    SET payment_status = v_payment_status,
        stripe_payment_intent_id = p_payment_intent_id,
        paid_at = v_paid_at,
        updated_at = v_paid_at
    WHERE id = v_payment.id;

    UPDATE public.appointments
    SET payment_status = v_payment_status,
        stripe_payment_intent_id = p_payment_intent_id,
        paid_at = v_paid_at
    WHERE id = v_appointment.id;

END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.confirm_booking_payment(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.confirm_booking_payment(text, text) TO service_role;

CREATE OR REPLACE FUNCTION public.expire_booking_payment(p_session_id text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
    v_appointment_id uuid;
    v_appointment public.appointments%ROWTYPE;
    v_payment public.appointment_payments%ROWTYPE;
    v_target_status text;
BEGIN
    IF p_session_id IS NULL
       OR left(p_session_id, 8) <> 'cs_test_' THEN
        RAISE EXCEPTION 'INVALID_TEST_SESSION';
    END IF;

    SELECT appointment_id
    INTO STRICT v_appointment_id
    FROM public.appointment_payments
    WHERE stripe_checkout_session_id = p_session_id;

    SELECT *
    INTO STRICT v_appointment
    FROM public.appointments
    WHERE id = v_appointment_id
    FOR UPDATE;

    SELECT *
    INTO STRICT v_payment
    FROM public.appointment_payments
    WHERE appointment_id = v_appointment_id
    FOR UPDATE;

    IF v_payment.livemode IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'LIVE_PAYMENTS_DISABLED';
    END IF;

    IF v_payment.stripe_checkout_session_id
        IS DISTINCT FROM p_session_id THEN
        RAISE EXCEPTION 'SESSION_CONFLICT';
    END IF;

    IF v_payment.payment_status NOT IN (
        'pending',
        'processing'
    ) THEN
        RETURN;
    END IF;

    IF v_appointment.payment_status
        IS DISTINCT FROM 'unpaid' THEN
        RAISE EXCEPTION 'PAYMENT_REVIEW_REQUIRED';
    END IF;

    v_target_status := COALESCE(
        v_payment.cancellation_target_status,
        'cancelled'
    );

    UPDATE public.appointment_payments
    SET payment_status = 'expired',
        updated_at = now()
    WHERE id = v_payment.id;

    UPDATE public.appointments
    SET status = v_target_status
    WHERE id = v_appointment_id
      AND status = 'pending';

END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.expire_booking_payment(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.expire_booking_payment(text) TO service_role;

CREATE OR REPLACE FUNCTION public.finish_payment_reconciliation(p_payment_id uuid, p_lock_token uuid, p_result text, p_error text DEFAULT NULL::text, p_retry_minutes integer DEFAULT 5)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
    v_updated_id uuid;
BEGIN

    IF p_payment_id IS NULL
       OR p_lock_token IS NULL THEN
        RAISE EXCEPTION 'INVALID_RECONCILIATION_IDENTIFIERS';
    END IF;

    IF p_result IS NULL OR p_result NOT IN (
        'resolved',
        'retry',
        'manual_review'
    ) THEN
        RAISE EXCEPTION 'INVALID_RECONCILIATION_RESULT';
    END IF;

    IF p_retry_minutes IS NULL
       OR p_retry_minutes < 1
       OR p_retry_minutes > 1440 THEN
        RAISE EXCEPTION 'INVALID_RETRY_INTERVAL';
    END IF;

    UPDATE public.appointment_payments
    SET
        reconciliation_locked_until = NULL,
        reconciliation_lock_token = NULL,
        last_reconciliation_at = now(),

        next_reconciliation_at = CASE
            WHEN p_result = 'retry'
            THEN now() + make_interval(
                mins => p_retry_minutes
            )
            ELSE NULL
        END,

        reconciliation_required =
            (p_result = 'manual_review'),

        reconciliation_error = CASE
            WHEN p_result = 'resolved'
            THEN NULL
            ELSE left(p_error, 500)
        END,

        reconciliation_attempts = CASE
            WHEN p_result = 'resolved'
            THEN 0

            WHEN p_result = 'retry'
                 AND p_error IS NULL
            THEN 0

            ELSE reconciliation_attempts
        END

    WHERE id = p_payment_id
      AND livemode = false
      AND reconciliation_lock_token = p_lock_token
      AND reconciliation_locked_until > now()

    RETURNING id INTO v_updated_id;

    RETURN v_updated_id IS NOT NULL;

END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.finish_payment_reconciliation(uuid, uuid, text, text, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.finish_payment_reconciliation(uuid, uuid, text, text, integer) TO service_role;

CREATE OR REPLACE FUNCTION public.get_payment_reconciliation_retry(p_attempts integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
BEGIN

    IF p_attempts IS NULL
       OR p_attempts < 1 THEN
        RAISE EXCEPTION 'INVALID_ATTEMPT_COUNT';
    END IF;

    IF p_attempts >= 10 THEN

        RETURN jsonb_build_object(
            'result', 'manual_review',
            'retry_minutes', 5
        );

    END IF;

    RETURN jsonb_build_object(
        'result', 'retry',
        'retry_minutes',
        CASE
            WHEN p_attempts <= 3 THEN 5
            WHEN p_attempts <= 5 THEN 15
            WHEN p_attempts <= 7 THEN 30
            ELSE 60
        END
    );

END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.get_payment_reconciliation_retry(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_payment_reconciliation_retry(integer) TO service_role;

CREATE OR REPLACE FUNCTION public.prepare_booking_checkout(p_appointment_id uuid, p_checkout_request jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
    v_payment public.appointment_payments%ROWTYPE;
    v_appointment public.appointments%ROWTYPE;
    v_expires_at timestamptz;
    v_request jsonb;
BEGIN
    SELECT *
    INTO STRICT v_appointment
    FROM public.appointments
    WHERE id = p_appointment_id
    FOR UPDATE;

    SELECT *
    INTO STRICT v_payment
    FROM public.appointment_payments
    WHERE appointment_id = p_appointment_id
    FOR UPDATE;

    IF v_appointment.status IS DISTINCT FROM 'pending'
       OR v_appointment.payment_status IS DISTINCT FROM 'unpaid'
       OR v_payment.payment_status IS DISTINCT FROM 'pending'
       OR v_payment.livemode IS DISTINCT FROM false
       OR v_payment.stripe_checkout_session_id IS NOT NULL
       OR v_payment.cancellation_requested_at IS NOT NULL THEN
        RAISE EXCEPTION 'CHECKOUT_NOT_AVAILABLE';
    END IF;

    IF v_payment.checkout_request IS NULL THEN

        IF p_checkout_request IS NULL
           OR jsonb_typeof(p_checkout_request) <> 'object' THEN
            RAISE EXCEPTION 'INVALID_CHECKOUT_REQUEST';
        END IF;

        v_expires_at := date_trunc('second', now())
            + interval '45 minutes';

        v_request := p_checkout_request ||
            jsonb_build_object(
                'expires_at',
                extract(epoch FROM v_expires_at)::bigint::text
            );

        UPDATE public.appointment_payments
        SET stripe_idempotency_key =
                'nailsnow-booking-' || p_appointment_id::text,
            checkout_creation_started_at = now(),
            checkout_expires_at = v_expires_at,
            checkout_request = v_request,
            updated_at = now()
        WHERE id = v_payment.id
        RETURNING * INTO v_payment;

    END IF;

    RETURN jsonb_build_object(
        'idempotency_key', v_payment.stripe_idempotency_key,
        'checkout_request', v_payment.checkout_request,
        'started_at', v_payment.checkout_creation_started_at,
        'expires_at', v_payment.checkout_expires_at
    );
END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.prepare_booking_checkout(uuid, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.prepare_booking_checkout(uuid, jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.prepare_booking_refund(p_appointment_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
    v_appointment public.appointments%ROWTYPE;
    v_payment public.appointment_payments%ROWTYPE;
BEGIN
    SELECT *
    INTO STRICT v_appointment
    FROM public.appointments
    WHERE id = p_appointment_id
    FOR UPDATE;

    SELECT *
    INTO STRICT v_payment
    FROM public.appointment_payments
    WHERE appointment_id = p_appointment_id
    FOR UPDATE;

    IF v_payment.livemode IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'LIVE_PAYMENTS_DISABLED';
    END IF;

    IF v_payment.payment_status = 'refunded' THEN
        RETURN jsonb_build_object(
            'result', 'refund_completed',
            'refund_id', v_payment.stripe_refund_id
        );
    END IF;

    IF v_payment.payment_status NOT IN (
        'paid',
        'refund_pending'
    ) THEN
        RAISE EXCEPTION 'PAYMENT_NOT_REFUNDABLE';
    END IF;

    IF v_payment.cancellation_requested_at IS NULL
       AND v_appointment.status NOT IN (
           'cancelled',
           'declined'
       ) THEN
        RAISE EXCEPTION 'CANCELLATION_REQUIRED';
    END IF;

    IF v_payment.transfer_status
        IS DISTINCT FROM 'not_started' THEN
        RAISE EXCEPTION 'TRANSFER_REVIEW_REQUIRED';
    END IF;

    IF v_payment.stripe_payment_intent_id IS NULL
       OR v_payment.paid_at IS NULL
       OR v_payment.amount_total_cents <= 0 THEN
        RAISE EXCEPTION 'INVALID_PAYMENT';
    END IF;

    IF v_payment.stripe_refund_id IS NOT NULL THEN
        RETURN jsonb_build_object(
            'result', 'refund_already_registered',
            'refund_id', v_payment.stripe_refund_id
        );
    END IF;

    IF v_payment.refund_requested_at IS NOT NULL THEN

        IF v_payment.refund_requested_at
                < now() - interval '1 hour'
           OR v_payment.refund_idempotency_key IS NULL
           OR v_payment.refund_amount_cents
                IS DISTINCT FROM v_payment.amount_total_cents
           OR v_payment.refund_status
                IS DISTINCT FROM 'pending'
           OR v_payment.payment_status
                IS DISTINCT FROM 'refund_pending' THEN

            RETURN jsonb_build_object(
                'result',
                'refund_reconciliation_required'
            );

        END IF;

        RETURN jsonb_build_object(
            'result', 'refund_prepared',
            'payment_intent_id',
                v_payment.stripe_payment_intent_id,
            'amount',
                v_payment.refund_amount_cents,
            'idempotency_key',
                v_payment.refund_idempotency_key
        );

    END IF;

    UPDATE public.appointment_payments
    SET payment_status = 'refund_pending',
        refund_requested_at = now(),
        refund_status = 'pending',
        refund_amount_cents = amount_total_cents,
        refund_idempotency_key =
            'nailsnow-refund-' || id::text,
        updated_at = now()
    WHERE id = v_payment.id
    RETURNING * INTO v_payment;

    UPDATE public.appointments
    SET payment_status = 'refund_pending'
    WHERE id = p_appointment_id;

    RETURN jsonb_build_object(
        'result', 'refund_prepared',
        'payment_intent_id',
            v_payment.stripe_payment_intent_id,
        'amount',
            v_payment.refund_amount_cents,
        'idempotency_key',
            v_payment.refund_idempotency_key
    );
END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.prepare_booking_refund(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.prepare_booking_refund(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.prevent_checkout_after_cancellation()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
    IF OLD.cancellation_requested_at IS NOT NULL
       AND (
           NEW.checkout_request
               IS DISTINCT FROM OLD.checkout_request
           OR NEW.stripe_idempotency_key
               IS DISTINCT FROM OLD.stripe_idempotency_key
           OR NEW.checkout_creation_started_at
               IS DISTINCT FROM OLD.checkout_creation_started_at
           OR NEW.checkout_expires_at
               IS DISTINCT FROM OLD.checkout_expires_at
       ) THEN

        RAISE EXCEPTION 'CANCELLATION_ALREADY_REQUESTED';

    END IF;

    RETURN NEW;
END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.prevent_checkout_after_cancellation() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.prevent_checkout_after_cancellation() TO service_role;

CREATE OR REPLACE FUNCTION public.protect_appointment_payment()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  IF current_user IN ('postgres', 'service_role') THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.payment_status IS DISTINCT FROM 'unpaid'
       OR NEW.stripe_payment_intent_id IS NOT NULL
       OR NEW.paid_at IS NOT NULL
       OR NEW.currency IS DISTINCT FROM 'eur'
       OR NEW.service_fee IS DISTINCT FROM 0 THEN
      RAISE EXCEPTION 'Payment fields cannot be set by the client';
    END IF;
  ELSIF TG_OP = 'UPDATE' THEN
    IF NEW.payment_status IS DISTINCT FROM OLD.payment_status
       OR NEW.stripe_payment_intent_id IS DISTINCT FROM OLD.stripe_payment_intent_id
       OR NEW.paid_at IS DISTINCT FROM OLD.paid_at
       OR NEW.currency IS DISTINCT FROM OLD.currency
       OR NEW.service_fee IS DISTINCT FROM OLD.service_fee THEN
      RAISE EXCEPTION 'Payment fields cannot be modified by the client';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.protect_appointment_payment() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.protect_appointment_payment() TO service_role;

CREATE OR REPLACE FUNCTION public.protect_booking_cancellation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
    IF NEW.status IS DISTINCT FROM OLD.status
       AND NEW.status IN ('cancelled', 'declined')
    THEN
        IF EXISTS (
            SELECT 1
            FROM public.appointment_payments
            WHERE appointment_id = OLD.id
              AND payment_status IN (
                  'pending',
                  'processing',
                  'paid',
                  'refund_pending',
                  'partially_refunded'
              )
        ) THEN
            RAISE EXCEPTION
                'PAYMENT_ACTION_REQUIRED: Payment must be resolved before cancellation';
        END IF;
    END IF;

    RETURN NEW;
END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.protect_booking_cancellation() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.protect_booking_cancellation() TO service_role;

CREATE OR REPLACE FUNCTION public.recover_booking_checkout(p_appointment_id uuid, p_session_id text, p_customer_id uuid, p_designer_id uuid, p_amount_cents bigint, p_currency text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
    v_appointment public.appointments%ROWTYPE;
    v_payment public.appointment_payments%ROWTYPE;
BEGIN
    IF p_session_id IS NULL
       OR left(p_session_id, 8) <> 'cs_test_' THEN
        RAISE EXCEPTION 'INVALID_TEST_SESSION';
    END IF;

    SELECT *
    INTO STRICT v_appointment
    FROM public.appointments
    WHERE id = p_appointment_id
    FOR UPDATE;

    SELECT *
    INTO STRICT v_payment
    FROM public.appointment_payments
    WHERE appointment_id = p_appointment_id
    FOR UPDATE;

    IF v_payment.livemode IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'LIVE_PAYMENTS_DISABLED';
    END IF;

    IF p_customer_id IS DISTINCT FROM v_payment.customer_id
       OR p_designer_id IS DISTINCT FROM v_payment.designer_id
       OR p_amount_cents IS DISTINCT FROM v_payment.amount_total_cents
       OR p_currency IS DISTINCT FROM v_payment.currency
       OR p_currency IS DISTINCT FROM 'eur'
       OR v_appointment.customer_id IS DISTINCT FROM p_customer_id
       OR v_appointment.designer_id IS DISTINCT FROM p_designer_id
       OR v_appointment.price * 100 IS DISTINCT FROM p_amount_cents
       OR v_appointment.currency IS DISTINCT FROM p_currency THEN
        RAISE EXCEPTION 'CHECKOUT_DETAILS_MISMATCH';
    END IF;

    IF v_payment.stripe_checkout_session_id IS NOT NULL THEN

        IF v_payment.stripe_checkout_session_id
            IS DISTINCT FROM p_session_id THEN
            RAISE EXCEPTION 'CHECKOUT_SESSION_CONFLICT';
        END IF;

        RETURN;
    END IF;

    IF v_payment.checkout_creation_started_at IS NULL
       OR v_payment.checkout_request IS NULL
       OR v_payment.stripe_idempotency_key IS NULL THEN
        RAISE EXCEPTION 'CHECKOUT_NOT_PREPARED';
    END IF;

    IF v_payment.payment_status NOT IN (
        'pending',
        'processing'
    ) THEN
        RAISE EXCEPTION 'INVALID_CHECKOUT_STATE';
    END IF;

    UPDATE public.appointment_payments
    SET stripe_checkout_session_id = p_session_id,
        updated_at = now()
    WHERE id = v_payment.id;

END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.recover_booking_checkout(uuid, text, uuid, uuid, bigint, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.recover_booking_checkout(uuid, text, uuid, uuid, bigint, text) TO service_role;

CREATE OR REPLACE FUNCTION public.request_booking_cancellation(p_appointment_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_user_id uuid := auth.uid();
    v_appointment public.appointments%ROWTYPE;
    v_payment public.appointment_payments%ROWTYPE;
    v_target_status text;
    v_has_payment boolean;
BEGIN
    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'AUTHENTICATION_REQUIRED';
    END IF;

    SELECT *
    INTO v_appointment
    FROM public.appointments
    WHERE id = p_appointment_id
      AND (
          customer_id = v_user_id
          OR designer_id = v_user_id
      )
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'APPOINTMENT_NOT_FOUND';
    END IF;

    SELECT *
    INTO v_payment
    FROM public.appointment_payments
    WHERE appointment_id = p_appointment_id
    FOR UPDATE;

    v_has_payment := FOUND;

    IF v_has_payment THEN

        IF v_payment.livemode IS DISTINCT FROM false THEN
            RAISE EXCEPTION 'LIVE_PAYMENTS_DISABLED';
        END IF;

        IF v_payment.payment_status = 'refunded'
           AND v_appointment.status IN (
               'cancelled', 'declined'
           ) THEN

            RETURN jsonb_build_object(
                'result', 'refund_completed',
                'status', v_appointment.status
            );

        END IF;

        IF v_payment.cancellation_requested_at IS NOT NULL
           AND v_appointment.status IN (
               'pending', 'cancelled', 'declined'
           ) THEN

            RETURN jsonb_build_object(
                'result', 'already_requested',
                'status', v_appointment.status,
                'payment_status', v_payment.payment_status
            );

        END IF;

    END IF;

    IF v_appointment.status IN ('cancelled', 'declined') THEN

        RETURN jsonb_build_object(
            'result', 'already_closed',
            'status', v_appointment.status
        );

    END IF;

    IF v_appointment.status <> 'pending' THEN
        RAISE EXCEPTION 'CANCELLATION_NOT_AVAILABLE';
    END IF;

    IF v_appointment.customer_id = v_user_id THEN
        v_target_status := 'cancelled';
    ELSE
        v_target_status := 'declined';
    END IF;

    IF NOT v_has_payment THEN

        IF v_appointment.payment_status
            IS DISTINCT FROM 'unpaid' THEN
            RAISE EXCEPTION 'PAYMENT_REVIEW_REQUIRED';
        END IF;

        UPDATE public.appointments
        SET status = v_target_status
        WHERE id = p_appointment_id;

        RETURN jsonb_build_object(
            'result', v_target_status
        );

    END IF;

    IF v_payment.payment_status IN (
        'pending',
        'processing',
        'paid',
        'refund_pending',
        'partially_refunded'
    ) THEN

        UPDATE public.appointment_payments
        SET payment_status = CASE
                WHEN payment_status = 'paid'
                THEN 'refund_pending'
                ELSE payment_status
            END,
            cancellation_requested_at = now(),
            cancellation_requested_by = v_user_id,
            cancellation_target_status = v_target_status,
            cancellation_reason =
                CASE
                    WHEN v_target_status = 'declined'
                    THEN 'designer_declined'
                    ELSE 'customer_cancelled'
                END,
            updated_at = now()
        WHERE id = v_payment.id;

        IF v_payment.payment_status = 'paid' THEN
            UPDATE public.appointments
            SET payment_status = 'refund_pending'
            WHERE id = p_appointment_id;
        END IF;

        RETURN jsonb_build_object(
            'result', 'cancellation_requested'
        );

    END IF;

    RETURN jsonb_build_object(
        'result', 'payment_review_required'
    );

END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.request_booking_cancellation(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.request_booking_cancellation(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.request_booking_cancellation(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.require_payment_before_confirmation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
    IF NEW.status = 'confirmed'
       AND OLD.status IS DISTINCT FROM 'confirmed' THEN

        IF NEW.payment_status IS DISTINCT FROM 'paid'
           OR NEW.paid_at IS NULL THEN
            RAISE EXCEPTION 'PAYMENT_REQUIRED';
        END IF;

        IF NOT EXISTS (
            SELECT 1
            FROM public.appointment_payments
            WHERE appointment_id = OLD.id
              AND payment_status = 'paid'
              AND stripe_payment_intent_id =
                  NEW.stripe_payment_intent_id
              AND cancellation_requested_at IS NULL
              AND livemode = false
        ) THEN
            RAISE EXCEPTION 'PAYMENT_NOT_AVAILABLE_FOR_CONFIRMATION';
        END IF;

    END IF;

    RETURN NEW;
END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.require_payment_before_confirmation() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.require_payment_before_confirmation() TO service_role;

CREATE OR REPLACE FUNCTION public.reserve_booking_payment(p_appointment_id uuid, p_customer_id uuid, p_amount_cents bigint)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
    v_appointment public.appointments%ROWTYPE;
    v_payment_id uuid;
BEGIN
    SELECT *
    INTO STRICT v_appointment
    FROM public.appointments
    WHERE id = p_appointment_id
    FOR UPDATE;

    IF v_appointment.customer_id
        IS DISTINCT FROM p_customer_id THEN
        RAISE EXCEPTION 'INVALID_CUSTOMER';
    END IF;

    IF v_appointment.status IS DISTINCT FROM 'pending'
       OR v_appointment.payment_status IS DISTINCT FROM 'unpaid' THEN
        RAISE EXCEPTION 'APPOINTMENT_NOT_AVAILABLE';
    END IF;

    IF p_amount_cents IS NULL
       OR p_amount_cents < 50
       OR v_appointment.price * 100
           IS DISTINCT FROM p_amount_cents
       OR v_appointment.currency IS DISTINCT FROM 'eur'
       OR v_appointment.service_fee IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION 'INVALID_PAYMENT_AMOUNT';
    END IF;

    INSERT INTO public.appointment_payments (
        appointment_id,
        customer_id,
        designer_id,
        currency,
        amount_total_cents,
        platform_fee_cents,
        payment_status,
        livemode
    )
    VALUES (
        v_appointment.id,
        v_appointment.customer_id,
        v_appointment.designer_id,
        'eur',
        p_amount_cents,
        0,
        'pending',
        false
    )
    ON CONFLICT (appointment_id)
    DO NOTHING
    RETURNING id INTO v_payment_id;

    RETURN v_payment_id IS NOT NULL;
END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.reserve_booking_payment(uuid, uuid, bigint) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reserve_booking_payment(uuid, uuid, bigint) TO service_role;

CREATE OR REPLACE FUNCTION public.reset_reconciliation_on_payment_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN

    IF NEW.livemode = false
       AND NEW.payment_status = 'refund_pending'
       AND OLD.payment_status IS DISTINCT FROM
           NEW.payment_status
    THEN

        NEW.reconciliation_required := false;
        NEW.reconciliation_error := NULL;
        NEW.reconciliation_attempts := 0;
        NEW.next_reconciliation_at := now();
        NEW.reconciliation_locked_until := NULL;
        NEW.reconciliation_lock_token := NULL;

    END IF;

    RETURN NEW;

END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.reset_reconciliation_on_payment_change() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reset_reconciliation_on_payment_change() TO service_role;

CREATE OR REPLACE FUNCTION public.route_payment_to_refund()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
    IF NEW.payment_status = 'paid'
       AND OLD.payment_status IN (
           'pending',
           'processing'
       )
       AND NEW.cancellation_requested_at IS NOT NULL
    THEN
        NEW.payment_status := 'refund_pending';
    END IF;

    RETURN NEW;
END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.route_payment_to_refund() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.route_payment_to_refund() TO service_role;

CREATE OR REPLACE FUNCTION public.sync_booking_refund_pending()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
    IF NEW.payment_status = 'paid'
       AND EXISTS (
           SELECT 1
           FROM public.appointment_payments
           WHERE appointment_id = NEW.id
             AND payment_status = 'refund_pending'
             AND stripe_payment_intent_id =
                 NEW.stripe_payment_intent_id
       )
    THEN
        NEW.payment_status := 'refund_pending';
    END IF;

    RETURN NEW;
END;
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.sync_booking_refund_pending() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.sync_booking_refund_pending() TO service_role;

CREATE OR REPLACE FUNCTION public.validate_payment_reconciliation_lock(p_payment_id uuid, p_lock_token uuid)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.appointment_payments p
        WHERE p.id = p_payment_id
          AND p.livemode = false
          AND p.reconciliation_lock_token = p_lock_token
          AND p.reconciliation_locked_until >
              now() + interval '60 seconds'
          AND p.reconciliation_required = false
          AND p.payment_status IN (
              'pending',
              'processing',
              'refund_pending'
          )
    );
$function$;
REVOKE ALL PRIVILEGES ON FUNCTION public.validate_payment_reconciliation_lock(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.validate_payment_reconciliation_lock(uuid, uuid) TO service_role;

COMMIT;
