
BEGIN;

-- Creates the private profile table.
CREATE TABLE public.profile_private_details (
    user_id uuid PRIMARY KEY
        REFERENCES public.profiles(id)
        ON DELETE CASCADE,

    phone text,

    updated_at timestamptz NOT NULL
        DEFAULT now()
);

-- Enables row-level security.
ALTER TABLE public.profile_private_details
ENABLE ROW LEVEL SECURITY;

-- Removes unrestricted permissions.
REVOKE ALL PRIVILEGES
ON TABLE public.profile_private_details
FROM PUBLIC, anon, authenticated;

-- Allows authenticated users to access
-- their own private information.
GRANT SELECT
ON TABLE public.profile_private_details
TO authenticated;

GRANT INSERT (user_id, phone)
ON TABLE public.profile_private_details
TO authenticated;

GRANT UPDATE (user_id, phone)
ON TABLE public.profile_private_details
TO authenticated;

GRANT ALL PRIVILEGES
ON TABLE public.profile_private_details
TO service_role;

-- Allows users to read their own private profile.
CREATE POLICY "Users can read own private profile"
ON public.profile_private_details
FOR SELECT
TO authenticated
USING (
    user_id = (SELECT auth.uid())
);

-- Allows users to create their own private profile.
CREATE POLICY "Users can insert own private profile"
ON public.profile_private_details
FOR INSERT
TO authenticated
WITH CHECK (
    user_id = (SELECT auth.uid())
);

-- Allows users to update their own private profile.
CREATE POLICY "Users can update own private profile"
ON public.profile_private_details
FOR UPDATE
TO authenticated
USING (
    user_id = (SELECT auth.uid())
)
WITH CHECK (
    user_id = (SELECT auth.uid())
);

COMMIT;
