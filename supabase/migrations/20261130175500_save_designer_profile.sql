
BEGIN;

-- Saves public and private designer profile details
-- within a single database transaction.

CREATE OR REPLACE FUNCTION public.save_designer_profile(
    p_name text,
    p_bio text,
    p_location text,
    p_instagram text,
    p_years_experience integer,
    p_avatar_url text,
    p_starting_price numeric,
    p_phone text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $function$

DECLARE
    v_user_id uuid := auth.uid();

BEGIN

    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required';
    END IF;

    UPDATE public.profiles
    SET
        name = TRIM(p_name),
        bio = TRIM(p_bio),
        location = TRIM(p_location),
        instagram = TRIM(p_instagram),
        years_experience = p_years_experience,
        avatar_url = p_avatar_url,
        starting_price = p_starting_price
    WHERE id = v_user_id
    AND user_type = 'designer';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Designer profile not found';
    END IF;

    INSERT INTO public.profile_private_details (
        user_id,
        phone
    )
    VALUES (
        v_user_id,
        NULLIF(TRIM(p_phone), '')
    )
    ON CONFLICT (user_id)
    DO UPDATE SET
        phone = EXCLUDED.phone;

    RETURN true;

END;

$function$;

-- Sets the function owner.

ALTER FUNCTION public.save_designer_profile(
    text, text, text, text,
    integer, text, numeric, text
)
OWNER TO postgres;

-- Restricts function execution.

REVOKE ALL PRIVILEGES
ON FUNCTION public.save_designer_profile(
    text, text, text, text,
    integer, text, numeric, text
)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
ON FUNCTION public.save_designer_profile(
    text, text, text, text,
    integer, text, numeric, text
)
TO authenticated, service_role;

COMMIT;
