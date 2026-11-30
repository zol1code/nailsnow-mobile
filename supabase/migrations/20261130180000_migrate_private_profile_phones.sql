
BEGIN;

-- Prevents concurrent profile changes during migration.

LOCK TABLE public.profiles
IN SHARE ROW EXCLUSIVE MODE;

LOCK TABLE public.profile_private_details
IN SHARE ROW EXCLUSIVE MODE;

-- Copies existing phone numbers into private profiles.
-- Preserves any existing private records.

INSERT INTO public.profile_private_details (
    user_id,
    phone
)
SELECT
    id,
    NULLIF(TRIM(phone), '')
FROM public.profiles
WHERE NULLIF(TRIM(phone), '') IS NOT NULL
ON CONFLICT (user_id)
DO NOTHING;

-- Verifies that existing phone numbers were preserved.

DO $$
BEGIN

    IF EXISTS (
        SELECT 1
        FROM public.profiles p
        LEFT JOIN public.profile_private_details d
            ON d.user_id = p.id
        WHERE NULLIF(TRIM(p.phone), '') IS NOT NULL
        AND NULLIF(TRIM(p.phone), '')
            IS DISTINCT FROM
            NULLIF(TRIM(d.phone), '')
    ) THEN

        RAISE EXCEPTION
            'Private phone migration verification failed';

    END IF;

END;
$$;

COMMIT;
