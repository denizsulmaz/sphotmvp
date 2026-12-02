-- ============================================================
-- SPHOT V3 Supabase Schema — idempotent & hardened
-- Safe to run repeatedly. Run via: node scripts/db.js exec supabase-schema.sql
-- ============================================================

-- ─── 0. Helpers ─────────────────────────────────────────────
-- SECURITY DEFINER admin check avoids RLS recursion on profiles.
-- plpgsql (not sql) so the body is resolved at call time, letting this run
-- before public.profiles exists on a clean database.
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
STABLE
AS $$
DECLARE result boolean;
BEGIN
  SELECT EXISTS (
    SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role = 'admin'
  ) INTO result;
  RETURN result;
END;
$$;

-- SECURITY DEFINER role lookup for column-lock checks in RLS WITH CHECK
-- clauses (avoids recursive policy evaluation on profiles).
CREATE OR REPLACE FUNCTION public.current_user_role()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
STABLE
AS $$
DECLARE result text;
BEGIN
  SELECT role INTO result FROM public.profiles WHERE id = auth.uid();
  RETURN result;
END;
$$;

-- Generic updated_at touch trigger fn.
CREATE OR REPLACE FUNCTION public.touch_updated_at()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$;

-- ─── 1. Photographer view counts ────────────────────────────
CREATE TABLE IF NOT EXISTS public.photographer_views (
  photographer_id TEXT PRIMARY KEY,
  count           INTEGER NOT NULL DEFAULT 0,
  updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
ALTER TABLE public.photographer_views ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "public_read_views" ON public.photographer_views;
CREATE POLICY "public_read_views" ON public.photographer_views FOR SELECT USING (true);
-- Writes happen only through the SECURITY DEFINER increment RPC below, which
-- can only add exactly 1. No direct INSERT/UPDATE policies on purpose —
-- otherwise anyone could set an arbitrary count from the browser.
DROP POLICY IF EXISTS "public_upsert_views" ON public.photographer_views;
DROP POLICY IF EXISTS "public_update_views" ON public.photographer_views;

CREATE OR REPLACE FUNCTION public.increment_photographer_view(p_id TEXT)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE new_count INTEGER;
BEGIN
  INSERT INTO public.photographer_views (photographer_id, count, updated_at)
    VALUES (p_id, 1, NOW())
  ON CONFLICT (photographer_id)
  DO UPDATE SET count = public.photographer_views.count + 1, updated_at = NOW()
  RETURNING count INTO new_count;
  RETURN new_count;
END;
$$;

-- ─── 2. User Profiles & Roles ──────────────────────────────
CREATE TABLE IF NOT EXISTS public.profiles (
  id          UUID REFERENCES auth.users ON DELETE CASCADE PRIMARY KEY,
  role        TEXT NOT NULL CHECK (role IN ('admin', 'photographer', 'client')),
  full_name   TEXT,
  avatar_url  TEXT,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Allow public read for profiles" ON public.profiles;
CREATE POLICY "Allow public read for profiles" ON public.profiles FOR SELECT USING (true);
DROP POLICY IF EXISTS "Allow users to update their own profile" ON public.profiles;
CREATE POLICY "Allow users to update their own profile" ON public.profiles
  FOR UPDATE USING (auth.uid() = id)
  WITH CHECK (auth.uid() = id AND role IS NOT DISTINCT FROM public.current_user_role());
DROP POLICY IF EXISTS "Allow admins to manage profiles" ON public.profiles;
CREATE POLICY "Allow admins to manage profiles" ON public.profiles
  FOR ALL USING (public.is_admin());

-- ─── 3. Photographer Profiles ───────────────────────────────
CREATE TABLE IF NOT EXISTS public.photographer_profiles (
  id              UUID REFERENCES public.profiles(id) ON DELETE CASCADE PRIMARY KEY,
  bio             TEXT,
  base_price      INTEGER DEFAULT 0,
  locations       TEXT[] DEFAULT '{}',
  categories      TEXT[] DEFAULT '{}',
  portfolio_urls  TEXT[] DEFAULT '{}',
  instagram       TEXT,
  instagram_url   TEXT,
  languages       TEXT[] DEFAULT '{}',
  english_level   TEXT DEFAULT 'Basic',
  response_speed  TEXT DEFAULT '1–3 hours',
  delivery_time   TEXT DEFAULT '1 week',
  styles          TEXT[] DEFAULT '{}',
  is_approved     BOOLEAN DEFAULT false,
  approved_at     TIMESTAMPTZ,
  public_code     TEXT,
  timezone        TEXT DEFAULT 'Asia/Seoul',
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
ALTER TABLE public.photographer_profiles ADD COLUMN IF NOT EXISTS public_code TEXT;
ALTER TABLE public.photographer_profiles ADD COLUMN IF NOT EXISTS timezone TEXT DEFAULT 'Asia/Seoul';
ALTER TABLE public.photographer_profiles ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Allow public read for approved photographers" ON public.photographer_profiles;
CREATE POLICY "Allow public read for approved photographers" ON public.photographer_profiles
  FOR SELECT USING (is_approved = true OR auth.uid() = id OR public.is_admin());
-- SECURITY DEFINER check that approval/identity fields are unchanged in an
-- owner UPDATE (compares the NEW values against the stored row; STABLE means
-- the lookup sees the pre-update snapshot). Admins bypass via their own policy.
CREATE OR REPLACE FUNCTION public.photographer_locked_fields_unchanged(
  p_id UUID, p_is_approved BOOLEAN, p_approved_at TIMESTAMPTZ, p_public_code TEXT
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
STABLE
AS $$
DECLARE result boolean;
BEGIN
  SELECT p_is_approved IS NOT DISTINCT FROM pp.is_approved
     AND p_approved_at IS NOT DISTINCT FROM pp.approved_at
     AND p_public_code IS NOT DISTINCT FROM pp.public_code
    INTO result
    FROM public.photographer_profiles pp
   WHERE pp.id = p_id;
  RETURN COALESCE(result, false);
END;
$$;

-- Owners may create their own photographer_profiles row (recovery path when the
-- signup trigger didn't fire) — requires photographer role, never pre-approved.
DROP POLICY IF EXISTS "Allow photographers to insert own profile" ON public.photographer_profiles;
CREATE POLICY "Allow photographers to insert own profile" ON public.photographer_profiles
  FOR INSERT WITH CHECK (
    auth.uid() = id
    AND public.current_user_role() = 'photographer'
    AND is_approved IS NOT TRUE
    AND approved_at IS NULL
  );

-- Auto-assign sequential public_code on insert and prevent non-admin spoofing.
CREATE SEQUENCE IF NOT EXISTS public.photographer_code_seq START 1024;
CREATE OR REPLACE FUNCTION public.assign_photographer_code()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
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

DROP POLICY IF EXISTS "Allow photographers to update own profile" ON public.photographer_profiles;
CREATE POLICY "Allow photographers to update own profile" ON public.photographer_profiles
  FOR UPDATE USING (auth.uid() = id)
  WITH CHECK (
    auth.uid() = id
    AND public.photographer_locked_fields_unchanged(id, is_approved, approved_at, public_code)
  );
DROP POLICY IF EXISTS "Allow admins to manage photographer profiles" ON public.photographer_profiles;
CREATE POLICY "Allow admins to manage photographer profiles" ON public.photographer_profiles
  FOR ALL USING (public.is_admin());

-- ─── 4. Availability Slots ──────────────────────────────────
CREATE TABLE IF NOT EXISTS public.availability_slots (
  id              UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  photographer_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE NOT NULL,
  start_time      TIMESTAMPTZ NOT NULL,
  end_time        TIMESTAMPTZ NOT NULL,
  status          TEXT NOT NULL DEFAULT 'available' CHECK (status IN ('available', 'booked')),
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
ALTER TABLE public.availability_slots ENABLE ROW LEVEL SECURITY;
CREATE INDEX IF NOT EXISTS idx_slots_photographer ON public.availability_slots (photographer_id, start_time);
CREATE INDEX IF NOT EXISTS idx_slots_status ON public.availability_slots (status);
-- No duplicate slots at the same start time for a photographer (stale-tab guard).
CREATE UNIQUE INDEX IF NOT EXISTS uniq_slots_photographer_start
  ON public.availability_slots (photographer_id, start_time);

DROP POLICY IF EXISTS "Allow public read for availability slots" ON public.availability_slots;
CREATE POLICY "Allow public read for availability slots" ON public.availability_slots
  FOR SELECT USING (true);
DROP POLICY IF EXISTS "Allow photographers to manage own slots" ON public.availability_slots;
CREATE POLICY "Allow photographers to manage own slots" ON public.availability_slots
  FOR ALL USING (auth.uid() = photographer_id)
  WITH CHECK (auth.uid() = photographer_id);
DROP POLICY IF EXISTS "Allow admins to manage all slots" ON public.availability_slots;
CREATE POLICY "Allow admins to manage all slots" ON public.availability_slots
  FOR ALL USING (public.is_admin());

-- ─── 4b. Recurrence rules ─────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.availability_rules (
  id              UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  photographer_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE NOT NULL,
  -- Days of week the rule applies to. 0=Sunday … 6=Saturday.
  days_of_week    SMALLINT[] NOT NULL DEFAULT '{0,1,2,3,4,5,6}',
  -- Daily window in minutes from local midnight (studio timezone at
  -- expansion time). 19:00–23:00 => 1140 / 1380.
  start_minute    INTEGER NOT NULL CHECK (start_minute >= 0 AND start_minute < 1440),
  end_minute      INTEGER NOT NULL CHECK (end_minute > 0 AND end_minute <= 1440),
  valid_from      DATE NOT NULL,
  valid_until     DATE NOT NULL,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CHECK (end_minute > start_minute),
  CHECK (valid_until >= valid_from),
  -- Hard cap: one rule spans at most ~1 year. Renew yearly.
  CHECK (valid_until <= valid_from + 370)
);
CREATE INDEX IF NOT EXISTS idx_rules_photographer ON public.availability_rules (photographer_id, valid_until);
ALTER TABLE public.availability_rules ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Allow public read for availability rules" ON public.availability_rules;
CREATE POLICY "Allow public read for availability rules" ON public.availability_rules
  FOR SELECT USING (true);
DROP POLICY IF EXISTS "Allow photographers to manage own rules" ON public.availability_rules;
CREATE POLICY "Allow photographers to manage own rules" ON public.availability_rules
  FOR ALL USING (auth.uid() = photographer_id) WITH CHECK (auth.uid() = photographer_id);
DROP POLICY IF EXISTS "Allow admins to manage rules" ON public.availability_rules;
CREATE POLICY "Allow admins to manage rules" ON public.availability_rules
  FOR ALL USING (public.is_admin());

-- ─── 4c. Exceptions (days/hours off) ──────────────────────────
CREATE TABLE IF NOT EXISTS public.availability_exceptions (
  id              UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  photographer_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE NOT NULL,
  -- Local calendar date in the studio timezone.
  date            DATE NOT NULL,
  -- NULL start/end = the whole day is off; otherwise a minute range is off.
  start_minute    INTEGER CHECK (start_minute IS NULL OR (start_minute >= 0 AND start_minute < 1440)),
  end_minute      INTEGER CHECK (end_minute IS NULL OR (end_minute > 0 AND end_minute <= 1440)),
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CHECK ((start_minute IS NULL AND end_minute IS NULL) OR (start_minute IS NOT NULL AND end_minute IS NOT NULL AND end_minute > start_minute))
);
-- One exception per (photographer, date, window); COALESCE folds whole-day NULLs.
CREATE UNIQUE INDEX IF NOT EXISTS uniq_exceptions_photographer_date
  ON public.availability_exceptions (photographer_id, date, COALESCE(start_minute, -1));
CREATE INDEX IF NOT EXISTS idx_exceptions_photographer ON public.availability_exceptions (photographer_id, date);
ALTER TABLE public.availability_exceptions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Allow public read for availability exceptions" ON public.availability_exceptions;
CREATE POLICY "Allow public read for availability exceptions" ON public.availability_exceptions
  FOR SELECT USING (true);
DROP POLICY IF EXISTS "Allow photographers to manage own exceptions" ON public.availability_exceptions;
CREATE POLICY "Allow photographers to manage own exceptions" ON public.availability_exceptions
  FOR ALL USING (auth.uid() = photographer_id) WITH CHECK (auth.uid() = photographer_id);
DROP POLICY IF EXISTS "Allow admins to manage exceptions" ON public.availability_exceptions;
CREATE POLICY "Allow admins to manage exceptions" ON public.availability_exceptions
  FOR ALL USING (public.is_admin());

-- ─── 5. Bookings ────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.bookings (
  id               UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  client_id        UUID REFERENCES public.profiles(id) ON DELETE CASCADE NOT NULL,
  photographer_id  UUID REFERENCES public.profiles(id) ON DELETE CASCADE NOT NULL,
  slot_id          UUID REFERENCES public.availability_slots(id) ON DELETE SET NULL,
  status           TEXT NOT NULL DEFAULT 'pending'
                     CHECK (status IN ('pending', 'paid', 'confirmed', 'booking', 'shooted', 'edited', 'sent', 'completed', 'cancellation_requested', 'cancelled', 'refunded')),
  fee_krw          INTEGER NOT NULL DEFAULT 25000,
  checkout_id      TEXT,
  -- structured shoot details (mirrors checkout wizard)
  shoot_location   TEXT,
  location_type    TEXT,
  shoot_style      TEXT,
  group_size       TEXT,
  preferred_language TEXT,
  duration_label   TEXT,
  details          TEXT,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
-- Add columns if upgrading an older bookings table.
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS shoot_location TEXT;
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS location_type TEXT;
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS shoot_style TEXT;
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS group_size TEXT;
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS preferred_language TEXT;
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS duration_label TEXT;
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS details TEXT;
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW();
-- Refund bookkeeping (internal record only; null until refunded).
-- refund_amount is stored in the order's own currency minor units (e.g. KRW=won, USD=cents),
-- and refund_currency records which — so the value is correct regardless of store currency.
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS refunded_at TIMESTAMPTZ;
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS refund_amount INTEGER;
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS refund_currency TEXT;
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS refund_id TEXT;
-- Who/why a cancellation was requested (set when a user requests cancellation).
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS cancel_requested_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL;
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS cancel_reason TEXT;
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS cancel_requested_at TIMESTAMPTZ;
-- Extra availability slots reserved by a multi-slot booking (released on cancel/refund).
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS extra_slot_ids UUID[] NOT NULL DEFAULT '{}';
-- Widen status check to include workflow statuses and cancellation/refund states.
ALTER TABLE public.bookings DROP CONSTRAINT IF EXISTS bookings_status_check;
ALTER TABLE public.bookings ADD CONSTRAINT bookings_status_check
  CHECK (status IN ('pending', 'paid', 'confirmed', 'booking', 'shooted', 'edited', 'sent', 'completed', 'cancellation_requested', 'cancelled', 'refunded'));

ALTER TABLE public.bookings ENABLE ROW LEVEL SECURITY;
CREATE INDEX IF NOT EXISTS idx_bookings_client ON public.bookings (client_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_bookings_photographer ON public.bookings (photographer_id, created_at DESC);
-- One active booking per slot — DB-level double-booking guard.
CREATE UNIQUE INDEX IF NOT EXISTS uniq_bookings_active_slot ON public.bookings (slot_id)
  WHERE slot_id IS NOT NULL AND status NOT IN ('cancelled', 'refunded');

DROP TRIGGER IF EXISTS trg_bookings_touch ON public.bookings;
CREATE TRIGGER trg_bookings_touch BEFORE UPDATE ON public.bookings
  FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

DROP POLICY IF EXISTS "Allow users to view their own bookings" ON public.bookings;
CREATE POLICY "Allow users to view their own bookings" ON public.bookings
  FOR SELECT USING (auth.uid() = client_id OR auth.uid() = photographer_id OR public.is_admin());
-- All bookings go through /api/booking/create (service-role), preventing
-- clients from directly inserting fake status='completed' rows.
DROP POLICY IF EXISTS "Allow clients to create bookings" ON public.bookings;
-- All legitimate status/fee changes go through service-role API routes
-- (booking/update-status, cancel-request, refund, mock-pay, webhooks), which
-- bypass RLS. No participant UPDATE policy on purpose — browsers must not be
-- able to flip status or fee_krw directly. Admins keep UPDATE for tooling.
DROP POLICY IF EXISTS "Allow participants to update bookings" ON public.bookings;
DROP POLICY IF EXISTS "Allow admins to update bookings" ON public.bookings;
CREATE POLICY "Allow admins to update bookings" ON public.bookings
  FOR UPDATE USING (public.is_admin());

-- ─── 5b. Refunds (admin-issued, reason-required audit trail) ──
-- One row per refund issued. This table records the internal audit context:
-- which admin, why, how much, when. (No external payment processor is involved.)
-- amount is stored in the order currency's minor units; currency records which.
CREATE TABLE IF NOT EXISTS public.refunds (
  id            UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  booking_id    UUID REFERENCES public.bookings(id) ON DELETE CASCADE NOT NULL,
  issued_by     UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  reason        TEXT NOT NULL,
  amount        INTEGER NOT NULL,
  currency      TEXT NOT NULL DEFAULT 'KRW',
  ls_refund_id  TEXT,            -- legacy external refund id (always null; kept for old rows)
  is_live       BOOLEAN NOT NULL DEFAULT false,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_refunds_booking ON public.refunds (booking_id, created_at DESC);
ALTER TABLE public.refunds ENABLE ROW LEVEL SECURITY;
-- Participants can read refunds tied to their booking; admins can read all.
DROP POLICY IF EXISTS "Read own or admin refunds" ON public.refunds;
CREATE POLICY "Read own or admin refunds" ON public.refunds
  FOR SELECT USING (
    public.is_admin()
    OR EXISTS (
      SELECT 1 FROM public.bookings b
      WHERE b.id = booking_id
        AND (b.client_id = auth.uid() OR b.photographer_id = auth.uid())
    )
  );
-- Writes happen only via the service-role API route, which bypasses RLS; no
-- client-side insert policy is granted on purpose.

-- ─── 6. Real-time Messages ──────────────────────────────────
CREATE TABLE IF NOT EXISTS public.messages (
  id          UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  booking_id  UUID REFERENCES public.bookings(id) ON DELETE CASCADE NOT NULL,
  sender_id   UUID REFERENCES public.profiles(id) ON DELETE CASCADE NOT NULL,
  content     TEXT NOT NULL,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
-- System messages (booking confirmation, cancellation/refund notices) have no
-- human sender and a 'kind' discriminator. Allow null sender + add 'kind'.
ALTER TABLE public.messages ALTER COLUMN sender_id DROP NOT NULL;
ALTER TABLE public.messages ADD COLUMN IF NOT EXISTS kind TEXT NOT NULL DEFAULT 'user';
ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;
CREATE INDEX IF NOT EXISTS idx_messages_booking ON public.messages (booking_id, created_at);

-- Chat is unlocked only after the reservation fee is paid (status not 'pending').
DROP POLICY IF EXISTS "Allow booking participants to view messages" ON public.messages;
CREATE POLICY "Allow booking participants to view messages" ON public.messages
  FOR SELECT USING (
    EXISTS (SELECT 1 FROM public.bookings b WHERE b.id = booking_id
            AND (auth.uid() = b.client_id OR auth.uid() = b.photographer_id))
    OR public.is_admin()
  );
DROP POLICY IF EXISTS "Allow booking participants to insert messages" ON public.messages;
CREATE POLICY "Allow booking participants to insert messages" ON public.messages
  FOR INSERT WITH CHECK (
    auth.uid() = sender_id AND
    kind = 'user' AND
    EXISTS (SELECT 1 FROM public.bookings b WHERE b.id = booking_id
            AND (auth.uid() = b.client_id OR auth.uid() = b.photographer_id))
  );

-- ─── 6b. Unread messages: read tracking + email log ───────────
-- One row per (conversation, user): when they last had the chat open.
CREATE TABLE IF NOT EXISTS public.conversation_reads (
  booking_id   UUID REFERENCES public.bookings(id) ON DELETE CASCADE NOT NULL,
  user_id      UUID REFERENCES public.profiles(id) ON DELETE CASCADE NOT NULL,
  last_read_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (booking_id, user_id)
);
ALTER TABLE public.conversation_reads ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Users manage own read markers" ON public.conversation_reads;
CREATE POLICY "Users manage own read markers" ON public.conversation_reads
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- New-message email cooldown per (conversation, recipient). Service-role only.
CREATE TABLE IF NOT EXISTS public.message_email_log (
  booking_id   UUID REFERENCES public.bookings(id) ON DELETE CASCADE NOT NULL,
  recipient_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE NOT NULL,
  last_sent_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (booking_id, recipient_id)
);
ALTER TABLE public.message_email_log ENABLE ROW LEVEL SECURITY;
-- No policies on purpose: only the service role reads/writes it.

-- Count conversations with messages newer than the caller's read marker.
CREATE OR REPLACE FUNCTION public.unread_conversations_count()
RETURNS integer
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
STABLE
AS $$
  SELECT COUNT(DISTINCT m.booking_id)::int
  FROM public.messages m
  JOIN public.bookings b ON b.id = m.booking_id
  LEFT JOIN public.conversation_reads r
    ON r.booking_id = m.booking_id AND r.user_id = auth.uid()
  WHERE (b.client_id = auth.uid() OR b.photographer_id = auth.uid())
    AND m.sender_id IS DISTINCT FROM auth.uid()
    AND m.created_at > COALESCE(r.last_read_at, 'epoch'::timestamptz);
$$;

-- Booking ids with unread messages for the caller (per-conversation dots).
CREATE OR REPLACE FUNCTION public.unread_booking_ids()
RETURNS uuid[]
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
STABLE
AS $$
  SELECT COALESCE(array_agg(DISTINCT m.booking_id), '{}')
  FROM public.messages m
  JOIN public.bookings b ON b.id = m.booking_id
  LEFT JOIN public.conversation_reads r
    ON r.booking_id = m.booking_id AND r.user_id = auth.uid()
  WHERE (b.client_id = auth.uid() OR b.photographer_id = auth.uid())
    AND m.sender_id IS DISTINCT FROM auth.uid()
    AND m.created_at > COALESCE(r.last_read_at, 'epoch'::timestamptz);
$$;

-- ─── 6c. Client error logs ───────────────────────────────────
CREATE TABLE IF NOT EXISTS public.error_logs (
  id          UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  user_id     UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  message     TEXT NOT NULL,
  stack       TEXT,
  page        TEXT,
  user_agent  TEXT,
  source      TEXT NOT NULL DEFAULT 'client', -- client | boundary | unhandledrejection
  created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_error_logs_created ON public.error_logs (created_at DESC);
ALTER TABLE public.error_logs ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admins read error logs" ON public.error_logs;
CREATE POLICY "Admins read error logs" ON public.error_logs
  FOR SELECT USING (public.is_admin());
DROP POLICY IF EXISTS "Admins manage error logs" ON public.error_logs;
CREATE POLICY "Admins manage error logs" ON public.error_logs
  FOR DELETE USING (public.is_admin());
-- No INSERT policy: writes go through the service role only.

-- ─── 6d. Availability reminder log (cron) ───────────────────
CREATE TABLE IF NOT EXISTS public.availability_reminder_log (
  photographer_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE PRIMARY KEY,
  last_sent_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
ALTER TABLE public.availability_reminder_log ENABLE ROW LEVEL SECURITY;
-- No policies on purpose: only the service role reads/writes it.

-- ─── 7. Reviews (linked to bookings, gated post-completion) ──
CREATE TABLE IF NOT EXISTS public.reviews (
  id                 UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  photographer_id    TEXT NOT NULL,
  photographer_name  TEXT NOT NULL,
  reviewer_name      TEXT NOT NULL,
  reviewer_country   TEXT,
  category           TEXT,
  quote              TEXT NOT NULL,
  result_photo_url   TEXT,
  rating             INTEGER DEFAULT 5 CHECK (rating BETWEEN 1 AND 5),
  is_visible         BOOLEAN DEFAULT true,
  created_at         TIMESTAMPTZ DEFAULT NOW()
);
ALTER TABLE public.reviews ADD COLUMN IF NOT EXISTS booking_id UUID REFERENCES public.bookings(id) ON DELETE SET NULL;
ALTER TABLE public.reviews ADD COLUMN IF NOT EXISTS reviewer_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL;
ALTER TABLE public.reviews ENABLE ROW LEVEL SECURITY;
CREATE INDEX IF NOT EXISTS idx_reviews_photographer ON public.reviews (photographer_id);

DROP POLICY IF EXISTS "public_read_reviews" ON public.reviews;
CREATE POLICY "public_read_reviews" ON public.reviews FOR SELECT USING (is_visible = true OR public.is_admin());
-- Clients may insert a review only for their own completed booking.
DROP POLICY IF EXISTS "clients_insert_review" ON public.reviews;
CREATE POLICY "clients_insert_review" ON public.reviews
  FOR INSERT WITH CHECK (
    auth.uid() = reviewer_id AND
    EXISTS (SELECT 1 FROM public.bookings b
            WHERE b.id = booking_id AND b.client_id = auth.uid() AND b.status = 'completed')
  );
DROP POLICY IF EXISTS "admins_manage_reviews" ON public.reviews;
CREATE POLICY "admins_manage_reviews" ON public.reviews FOR ALL USING (public.is_admin());

-- ─── 7b. Email OTP store (custom 6-digit codes, 15-min expiry) ──
CREATE TABLE IF NOT EXISTS public.email_otps (
  id          UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  email       TEXT NOT NULL,
  code_hash   TEXT NOT NULL,
  purpose     TEXT NOT NULL DEFAULT 'signup',
  attempts    INTEGER NOT NULL DEFAULT 0,
  consumed    BOOLEAN NOT NULL DEFAULT false,
  expires_at  TIMESTAMPTZ NOT NULL,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_email_otps_email ON public.email_otps (email, created_at DESC);
-- RLS on, no policies → only the service-role key (API routes) can touch it.
ALTER TABLE public.email_otps ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.purge_expired_otps()
RETURNS void LANGUAGE sql AS $$
  DELETE FROM public.email_otps WHERE expires_at < NOW() - INTERVAL '1 day';
$$;

-- ─── 7c. Admin: claim tokens + conversation reports ─────────
CREATE TABLE IF NOT EXISTS public.claim_tokens (
  id               UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  photographer_id  UUID REFERENCES public.profiles(id) ON DELETE CASCADE NOT NULL,
  token_hash       TEXT NOT NULL,
  invited_email    TEXT NOT NULL,
  consumed         BOOLEAN NOT NULL DEFAULT false,
  expires_at       TIMESTAMPTZ NOT NULL,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_claim_tokens_photographer ON public.claim_tokens (photographer_id, created_at DESC);
ALTER TABLE public.claim_tokens ENABLE ROW LEVEL SECURITY;
-- (no policies → service-role only)

CREATE TABLE IF NOT EXISTS public.reports (
  id           UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  booking_id   UUID REFERENCES public.bookings(id) ON DELETE CASCADE NOT NULL,
  reporter_id  UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  reason       TEXT,
  status       TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open','reviewed','dismissed')),
  created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_reports_status ON public.reports (status, created_at DESC);
ALTER TABLE public.reports ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "participants_create_report" ON public.reports;
CREATE POLICY "participants_create_report" ON public.reports
  FOR INSERT WITH CHECK (
    auth.uid() = reporter_id AND
    EXISTS (SELECT 1 FROM public.bookings b
            WHERE b.id = booking_id AND (auth.uid() = b.client_id OR auth.uid() = b.photographer_id))
  );
DROP POLICY IF EXISTS "admins_manage_reports" ON public.reports;
CREATE POLICY "admins_manage_reports" ON public.reports FOR ALL USING (public.is_admin());
DROP POLICY IF EXISTS "reporters_read_own" ON public.reports;
CREATE POLICY "reporters_read_own" ON public.reports FOR SELECT USING (auth.uid() = reporter_id OR public.is_admin());

-- ─── 8. Auth Trigger: auto-create profile on signup ─────────
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  INSERT INTO public.profiles (id, full_name, role, avatar_url)
  VALUES (
    new.id,
    COALESCE(new.raw_user_meta_data->>'full_name', new.raw_user_meta_data->>'name', ''),
    -- Only 'photographer' or 'client' can come from signup metadata; 'admin'
    -- must never be self-assignable (admins are promoted via service role).
    CASE WHEN new.raw_user_meta_data->>'role' = 'photographer' THEN 'photographer' ELSE 'client' END,
    COALESCE(new.raw_user_meta_data->>'avatar_url', '')
  )
  ON CONFLICT (id) DO NOTHING;

  IF COALESCE(new.raw_user_meta_data->>'role', 'client') = 'photographer' THEN
    INSERT INTO public.photographer_profiles (id, instagram, instagram_url)
    VALUES (
      new.id,
      COALESCE(new.raw_user_meta_data->>'instagram', ''),
      COALESCE(new.raw_user_meta_data->>'instagram_url', '')
    )
    ON CONFLICT (id) DO NOTHING;
  END IF;

  RETURN new;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- ─── 9. Realtime: publish chat + bookings ───────────────────
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    CREATE PUBLICATION supabase_realtime;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='messages') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.messages;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='bookings') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.bookings;
  END IF;
END $$;
