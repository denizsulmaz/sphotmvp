-- =============================================================================
-- SPHOT Security & Onboarding RLS Fix Migration
-- Run this in the Supabase SQL Editor (idempotent, safe to re-run).
-- =============================================================================

-- 1. Fix assign_photographer_code() trigger so:
--    - Non-admin authenticated inserts always receive a server-generated code
--      (prevents public_code spoofing).
--    - Service-role / signup triggers / admin inserts without a code still get
--      a sequential code when public_code is blank.
CREATE SEQUENCE IF NOT EXISTS public.photographer_code_seq START 1024;

CREATE OR REPLACE FUNCTION public.assign_photographer_code()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    NEW.public_code := 'S0' || nextval('public.photographer_code_seq');
  ELSIF NEW.public_code IS NULL OR NEW.public_code = '' THEN
    NEW.public_code := 'S0' || nextval('public.photographer_code_seq');
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_assign_photographer_code ON public.photographer_profiles;
CREATE TRIGGER trg_assign_photographer_code
  BEFORE INSERT ON public.photographer_profiles
  FOR EACH ROW EXECUTE FUNCTION public.assign_photographer_code();

-- 2. Fix "Allow photographers to insert own profile" RLS policy:
--    - Remove contradictory `AND public_code IS NULL` (the BEFORE INSERT trigger
--      populates public_code before WITH CHECK evaluates).
--    - Require current_user_role() = 'photographer' so clients cannot create
--      photographer_profiles rows.
DROP POLICY IF EXISTS "Allow photographers to insert own profile" ON public.photographer_profiles;
CREATE POLICY "Allow photographers to insert own profile" ON public.photographer_profiles
  FOR INSERT WITH CHECK (
    auth.uid() = id
    AND public.current_user_role() = 'photographer'
    AND is_approved IS NOT TRUE
    AND approved_at IS NULL
  );

-- 3. Close bookings direct client INSERT bypass:
--    All bookings are created through /api/booking/create (service-role),
--    preventing clients from directly inserting fake status='completed' rows
--    to forge reviews or bypass slot locking.
DROP POLICY IF EXISTS "Allow clients to create bookings" ON public.bookings;

-- 4. Prevent forging kind = 'system' chat messages from browser clients:
DROP POLICY IF EXISTS "Allow booking participants to insert messages" ON public.messages;
CREATE POLICY "Allow booking participants to insert messages" ON public.messages
  FOR INSERT WITH CHECK (
    auth.uid() = sender_id
    AND kind = 'user'
    AND EXISTS (
      SELECT 1 FROM public.bookings b
      WHERE b.id = booking_id
        AND (auth.uid() = b.client_id OR auth.uid() = b.photographer_id)
    )
  );

-- 5. Tighten availability_slots owner policy with explicit WITH CHECK:
DROP POLICY IF EXISTS "Allow photographers to manage own slots" ON public.availability_slots;
CREATE POLICY "Allow photographers to manage own slots" ON public.availability_slots
  FOR ALL USING (auth.uid() = photographer_id)
  WITH CHECK (auth.uid() = photographer_id);

NOTIFY pgrst, 'reload schema';

