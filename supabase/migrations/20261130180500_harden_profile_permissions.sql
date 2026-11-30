
BEGIN;

-- Restricts valid account types.

ALTER TABLE public.profiles
ALTER COLUMN user_type SET NOT NULL;

ALTER TABLE public.profiles
ADD CONSTRAINT profiles_user_type_check
CHECK (user_type IN ('customer', 'designer'));

-- Removes unrestricted table permissions.

REVOKE SELECT, INSERT, UPDATE,
TRUNCATE, REFERENCES, TRIGGER
ON TABLE public.profiles
FROM PUBLIC, anon, authenticated;

-- Removes existing column-level permissions.

REVOKE
    SELECT (
        id, created_at, name, user_type,
        bio, location, avatar_url, phone,
        instagram, years_experience,
        available_now, starting_price,
        rating, distance
    ),
    INSERT (
        id, created_at, name, user_type,
        bio, location, avatar_url, phone,
        instagram, years_experience,
        available_now, starting_price,
        rating, distance
    ),
    UPDATE (
        id, created_at, name, user_type,
        bio, location, avatar_url, phone,
        instagram, years_experience,
        available_now, starting_price,
        rating, distance
    )
ON TABLE public.profiles
FROM PUBLIC, anon, authenticated;

-- Allows access to non-private profile fields.

GRANT SELECT (
    id,
    created_at,
    name,
    user_type,
    bio,
    location,
    avatar_url,
    instagram,
    years_experience,
    available_now,
    starting_price,
    rating,
    distance
)
ON TABLE public.profiles
TO authenticated;

-- Allows account creation.

GRANT INSERT (
    id,
    name,
    user_type
)
ON TABLE public.profiles
TO authenticated;

-- Allows editing approved profile fields.

GRANT UPDATE (
    name,
    bio,
    location,
    avatar_url,
    instagram,
    years_experience,
    starting_price,
    available_now
)
ON TABLE public.profiles
TO authenticated;

-- Preserves backend permissions.

GRANT ALL PRIVILEGES
ON TABLE public.profiles
TO service_role;

-- Ensures row-level security remains enabled.

ALTER TABLE public.profiles
ENABLE ROW LEVEL SECURITY;

COMMIT;
