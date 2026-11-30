
BEGIN;

-- Protects the private profile owner and timestamp.
CREATE OR REPLACE FUNCTION
public.update_profile_private_details_timestamp()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $function$
BEGIN

    IF NEW.user_id IS DISTINCT FROM OLD.user_id THEN
        RAISE EXCEPTION
            'Private profile owner cannot be changed';
    END IF;

    NEW.updated_at := now();

    RETURN NEW;

END;
$function$;

-- Sets the function owner.
ALTER FUNCTION
public.update_profile_private_details_timestamp()
OWNER TO postgres;

-- Restricts direct function execution.
REVOKE ALL PRIVILEGES
ON FUNCTION
public.update_profile_private_details_timestamp()
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
ON FUNCTION
public.update_profile_private_details_timestamp()
TO service_role;

-- Creates the protection trigger.
CREATE TRIGGER update_profile_private_details_timestamp_trigger
BEFORE UPDATE
ON public.profile_private_details
FOR EACH ROW
EXECUTE FUNCTION
public.update_profile_private_details_timestamp();

COMMIT;
