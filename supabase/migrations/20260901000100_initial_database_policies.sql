
BEGIN;

-- =============================================
-- NAILSNOW INITIAL ROW LEVEL SECURITY POLICIES
-- Historical baseline reconstruction
-- Draft: not validated for deployment
-- =============================================


-- 1. PROFILES

CREATE POLICY "Customers can view designer profiles"
ON public.profiles
FOR SELECT
TO authenticated
USING (
    user_type = 'designer'
);

CREATE POLICY "Users can read own profile"
ON public.profiles
FOR SELECT
TO authenticated
USING (
    auth.uid() = id
);

CREATE POLICY "Users can insert own profile"
ON public.profiles
FOR INSERT
TO authenticated
WITH CHECK (
    auth.uid() = id
);

CREATE POLICY "Users can update own profile"
ON public.profiles
FOR UPDATE
TO authenticated
USING (
    auth.uid() = id
)
WITH CHECK (
    auth.uid() = id
);


-- 2. DESIGNER SERVICES

CREATE POLICY "Authenticated users can view designer services"
ON public.designer_services
FOR SELECT
TO authenticated
USING (true);

CREATE POLICY "Designers can insert own services"
ON public.designer_services
FOR INSERT
TO authenticated
WITH CHECK (
    designer_id = auth.uid()
);

CREATE POLICY "Designers can update own services"
ON public.designer_services
FOR UPDATE
TO authenticated
USING (
    designer_id = auth.uid()
)
WITH CHECK (
    designer_id = auth.uid()
);

CREATE POLICY "Designers can delete own services"
ON public.designer_services
FOR DELETE
TO authenticated
USING (
    designer_id = auth.uid()
);


-- 3. PORTFOLIO PHOTOS

CREATE POLICY "Authenticated users can view portfolio photos"
ON public.portfolio_photos
FOR SELECT
TO authenticated
USING (true);

CREATE POLICY "Designers can insert own portfolio photos"
ON public.portfolio_photos
FOR INSERT
TO authenticated
WITH CHECK (
    designer_id = auth.uid()
);

CREATE POLICY "Designers can delete own portfolio photos"
ON public.portfolio_photos
FOR DELETE
TO authenticated
USING (
    designer_id = auth.uid()
);


-- 4. APPOINTMENTS

CREATE POLICY "Customers and designers can view their appointments"
ON public.appointments
FOR SELECT
TO authenticated
USING (
    auth.uid() = customer_id
    OR auth.uid() = designer_id
);

CREATE POLICY "Customers can create their own appointments"
ON public.appointments
FOR INSERT
TO authenticated
WITH CHECK (
    customer_id = auth.uid()
    AND status = 'pending'
);

CREATE POLICY "Customer can cancel pending appointments"
ON public.appointments
FOR UPDATE
TO authenticated
USING (
    customer_id = auth.uid()
    AND status = 'pending'
)
WITH CHECK (
    customer_id = auth.uid()
    AND status = 'cancelled'
);

CREATE POLICY "Designer can confirm pending appointments"
ON public.appointments
FOR UPDATE
TO authenticated
USING (
    designer_id = auth.uid()
    AND status = 'pending'
)
WITH CHECK (
    designer_id = auth.uid()
    AND status = 'confirmed'
);

CREATE POLICY "Designer can decline pending appointments"
ON public.appointments
FOR UPDATE
TO authenticated
USING (
    designer_id = auth.uid()
    AND status = 'pending'
)
WITH CHECK (
    designer_id = auth.uid()
    AND status = 'declined'
);


-- 5. CHAT MESSAGES

CREATE POLICY "Participants can read messages"
ON public.chat_messages
FOR SELECT
TO authenticated
USING (
    EXISTS (
        SELECT 1
        FROM public.appointments a
        WHERE a.id = chat_messages.appointment_id
        AND (
            auth.uid() = a.customer_id
            OR auth.uid() = a.designer_id
        )
    )
);

CREATE POLICY "Participants can send messages"
ON public.chat_messages
FOR INSERT
TO authenticated
WITH CHECK (
    sender_id = auth.uid()
    AND EXISTS (
        SELECT 1
        FROM public.appointments a
        WHERE a.id = chat_messages.appointment_id
        AND (
            auth.uid() = a.customer_id
            OR auth.uid() = a.designer_id
        )
    )
);

COMMIT;
