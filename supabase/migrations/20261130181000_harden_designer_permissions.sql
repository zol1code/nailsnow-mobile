
BEGIN;

-- Removes unnecessary privileges from designer tables.

REVOKE TRUNCATE, REFERENCES, TRIGGER
ON TABLE
    public.designer_services,
    public.portfolio_photos
FROM PUBLIC, anon, authenticated;

-- Restricts access to the designer services sequence.

REVOKE ALL PRIVILEGES
ON SEQUENCE public.designer_services_id_seq
FROM PUBLIC, anon, authenticated;

-- Allows authenticated users to generate service IDs.

GRANT USAGE
ON SEQUENCE public.designer_services_id_seq
TO authenticated;

-- Preserves backend permissions.

GRANT ALL PRIVILEGES
ON TABLE
    public.designer_services,
    public.portfolio_photos
TO service_role;

GRANT ALL PRIVILEGES
ON SEQUENCE public.designer_services_id_seq
TO service_role;

-- Ensures row-level security remains enabled.

ALTER TABLE public.designer_services
ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.portfolio_photos
ENABLE ROW LEVEL SECURITY;

COMMIT;
