
BEGIN;

CREATE OR REPLACE FUNCTION public.get_booking_customers()
RETURNS TABLE (
    customer_id uuid,
    customer_name text,
    customer_avatar_url text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$

    SELECT
        p.id,
        p.name::text,
        p.avatar_url::text
    FROM public.profiles p
    WHERE EXISTS (
        SELECT 1
        FROM public.appointments a
        WHERE a.customer_id = p.id
        AND a.designer_id = (
            SELECT auth.uid()
        )
    );

$function$;

ALTER FUNCTION public.get_booking_customers()
OWNER TO postgres;

REVOKE ALL PRIVILEGES
ON FUNCTION public.get_booking_customers()
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
ON FUNCTION public.get_booking_customers()
TO authenticated, service_role;

COMMIT;
