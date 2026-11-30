
BEGIN;

-- =============================================
-- NAILSNOW INITIAL DATABASE PERMISSIONS
-- Historical baseline reconstruction
-- Draft: not validated for deployment
-- =============================================


-- 1. Remove default unrestricted permissions.

REVOKE ALL PRIVILEGES
ON TABLE
    public.profiles,
    public.designer_services,
    public.portfolio_photos,
    public.appointments,
    public.chat_messages
FROM PUBLIC, anon, authenticated;


-- 2. User profiles.

GRANT SELECT, INSERT, UPDATE
ON TABLE public.profiles
TO authenticated;


-- 3. Designer services.

GRANT SELECT, INSERT, UPDATE, DELETE
ON TABLE public.designer_services
TO authenticated;


-- 4. Portfolio photos.

GRANT SELECT, INSERT, DELETE
ON TABLE public.portfolio_photos
TO authenticated;


-- 5. Appointments.

GRANT SELECT, INSERT
ON TABLE public.appointments
TO authenticated;

GRANT UPDATE (status)
ON TABLE public.appointments
TO authenticated;


-- 6. Chat messages.

GRANT SELECT, INSERT
ON TABLE public.chat_messages
TO authenticated;


-- 7. Designer services sequence.

REVOKE ALL PRIVILEGES
ON SEQUENCE public.designer_services_id_seq
FROM PUBLIC, anon, authenticated;

GRANT USAGE
ON SEQUENCE public.designer_services_id_seq
TO authenticated;


-- 8. Backend permissions.

GRANT ALL PRIVILEGES
ON TABLE
    public.profiles,
    public.designer_services,
    public.portfolio_photos,
    public.appointments,
    public.chat_messages
TO service_role;

GRANT ALL PRIVILEGES
ON SEQUENCE public.designer_services_id_seq
TO service_role;


COMMIT;
