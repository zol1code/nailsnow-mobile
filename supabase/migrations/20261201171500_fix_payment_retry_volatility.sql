BEGIN;

ALTER FUNCTION public.get_payment_reconciliation_retry(integer)
STABLE;

COMMIT;