
BEGIN;

-- =============================================
-- NAILSNOW STORAGE BASELINE
-- Draft: not validated for deployment
-- =============================================


-- 1. STORAGE BUCKETS

INSERT INTO storage.buckets (
    id,
    name,
    public
)
VALUES
    ('avatars', 'avatars', true),
    ('designer-portfolios', 'designer-portfolios', true)
ON CONFLICT (id) DO NOTHING;


-- 2. AVATAR POLICIES

CREATE POLICY "Users can upload own avatar 1oj01fe_0"
ON storage.objects
FOR INSERT
TO authenticated
WITH CHECK (
    bucket_id = 'avatars'
    AND auth.uid()::text =
        (storage.foldername(name))[1]
);

CREATE POLICY "Users can update own avatar 1oj01fe_0"
ON storage.objects
FOR UPDATE
TO authenticated
USING (
    bucket_id = 'avatars'
    AND auth.uid()::text =
        (storage.foldername(name))[1]
);

CREATE POLICY "Users can update own avatar 1oj01fe_1"
ON storage.objects
FOR SELECT
TO authenticated
USING (
    bucket_id = 'avatars'
    AND auth.uid()::text =
        (storage.foldername(name))[1]
);


-- 3. DESIGNER PORTFOLIO POLICIES

CREATE POLICY "Designers can upload own portfolio 19y27gt_0"
ON storage.objects
FOR INSERT
TO authenticated
WITH CHECK (
    bucket_id = 'designer-portfolios'
    AND (storage.foldername(name))[1] =
        auth.uid()::text
);

CREATE POLICY "Designers can delete own portfolio 19y27gt_0"
ON storage.objects
FOR DELETE
TO authenticated
USING (
    bucket_id = 'designer-portfolios'
    AND (storage.foldername(name))[1] =
        auth.uid()::text
);

CREATE POLICY "Designers can delete own portfolio 19y27gt_1"
ON storage.objects
FOR SELECT
TO authenticated
USING (
    bucket_id = 'designer-portfolios'
    AND (storage.foldername(name))[1] =
        auth.uid()::text
);


COMMIT;
