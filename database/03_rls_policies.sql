-- =====================================================================
-- ClinicOS Multi-Tenant Row-Level Security (RLS) & Least-Privilege Grants
-- Session-scoped tenant isolation via: SET LOCAL app.clinic_id = '<uuid>';
-- Idempotent and compatible with both Supabase and stock PostgreSQL 17.
-- =====================================================================

-- 1. Create dedicated least-privilege runtime role (matches .env.example)
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'clinicos_n8n_runtime') THEN
    CREATE ROLE clinicos_n8n_runtime NOLOGIN;
  END IF;
END $$;

-- 2. Enable and FORCE Row-Level Security on all 11 tables
ALTER TABLE public.clinics ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.clinics FORCE ROW LEVEL SECURITY;

ALTER TABLE public.providers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.providers FORCE ROW LEVEL SECURITY;

ALTER TABLE public.services ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.services FORCE ROW LEVEL SECURITY;

ALTER TABLE public.provider_services ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.provider_services FORCE ROW LEVEL SECURITY;

ALTER TABLE public.working_hours ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.working_hours FORCE ROW LEVEL SECURITY;

ALTER TABLE public.contacts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.contacts FORCE ROW LEVEL SECURITY;

ALTER TABLE public.conversations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.conversations FORCE ROW LEVEL SECURITY;

ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.messages FORCE ROW LEVEL SECURITY;

ALTER TABLE public.appointments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.appointments FORCE ROW LEVEL SECURITY;

ALTER TABLE public.outbox ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.outbox FORCE ROW LEVEL SECURITY;

ALTER TABLE public.system_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.system_events FORCE ROW LEVEL SECURITY;

-- 3. Session-scoped multi-tenant policies (app.clinic_id)
DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.clinics;
CREATE POLICY clinicos_runtime_clinic_scope ON public.clinics
  FOR SELECT TO clinicos_n8n_runtime
  USING (id = NULLIF(current_setting('app.clinic_id', true), '')::uuid);

DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.providers;
CREATE POLICY clinicos_runtime_clinic_scope ON public.providers
  FOR SELECT TO clinicos_n8n_runtime
  USING (clinic_id = NULLIF(current_setting('app.clinic_id', true), '')::uuid);

DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.services;
CREATE POLICY clinicos_runtime_clinic_scope ON public.services
  FOR SELECT TO clinicos_n8n_runtime
  USING (clinic_id = NULLIF(current_setting('app.clinic_id', true), '')::uuid);

DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.provider_services;
CREATE POLICY clinicos_runtime_clinic_scope ON public.provider_services
  FOR SELECT TO clinicos_n8n_runtime
  USING (clinic_id = NULLIF(current_setting('app.clinic_id', true), '')::uuid);

DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.working_hours;
CREATE POLICY clinicos_runtime_clinic_scope ON public.working_hours
  FOR SELECT TO clinicos_n8n_runtime
  USING (clinic_id = NULLIF(current_setting('app.clinic_id', true), '')::uuid);

DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.contacts;
CREATE POLICY clinicos_runtime_clinic_scope ON public.contacts
  FOR ALL TO clinicos_n8n_runtime
  USING (clinic_id = NULLIF(current_setting('app.clinic_id', true), '')::uuid)
  WITH CHECK (clinic_id = NULLIF(current_setting('app.clinic_id', true), '')::uuid);

DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.conversations;
CREATE POLICY clinicos_runtime_clinic_scope ON public.conversations
  FOR ALL TO clinicos_n8n_runtime
  USING (clinic_id = NULLIF(current_setting('app.clinic_id', true), '')::uuid)
  WITH CHECK (clinic_id = NULLIF(current_setting('app.clinic_id', true), '')::uuid);

DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.messages;
CREATE POLICY clinicos_runtime_clinic_scope ON public.messages
  FOR ALL TO clinicos_n8n_runtime
  USING (clinic_id = NULLIF(current_setting('app.clinic_id', true), '')::uuid)
  WITH CHECK (clinic_id = NULLIF(current_setting('app.clinic_id', true), '')::uuid);

DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.appointments;
CREATE POLICY clinicos_runtime_clinic_scope ON public.appointments
  FOR ALL TO clinicos_n8n_runtime
  USING (clinic_id = NULLIF(current_setting('app.clinic_id', true), '')::uuid)
  WITH CHECK (clinic_id = NULLIF(current_setting('app.clinic_id', true), '')::uuid);

DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.outbox;
CREATE POLICY clinicos_runtime_clinic_scope ON public.outbox
  FOR ALL TO clinicos_n8n_runtime
  USING (clinic_id = NULLIF(current_setting('app.clinic_id', true), '')::uuid)
  WITH CHECK (clinic_id = NULLIF(current_setting('app.clinic_id', true), '')::uuid);

DROP POLICY IF EXISTS clinicos_runtime_system_events_insert ON public.system_events;
CREATE POLICY clinicos_runtime_system_events_insert ON public.system_events
  FOR INSERT TO clinicos_n8n_runtime
  WITH CHECK (
    clinic_id IS NULL
    OR clinic_id = NULLIF(current_setting('app.clinic_id', true), '')::uuid
  );

DROP POLICY IF EXISTS clinicos_runtime_system_events_select ON public.system_events;
CREATE POLICY clinicos_runtime_system_events_select ON public.system_events
  FOR SELECT TO clinicos_n8n_runtime
  USING (clinic_id = NULLIF(current_setting('app.clinic_id', true), '')::uuid);

-- 4. Close SECURITY DEFINER RLS bypass: revoke default PUBLIC/anon/authenticated execute & schema rights
REVOKE ALL ON SCHEMA private FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA private FROM PUBLIC;

DO $$
DECLARE
  r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
      EXECUTE format('REVOKE ALL ON SCHEMA private FROM %I', r);
      EXECUTE format('REVOKE ALL ON ALL TABLES IN SCHEMA public FROM %I', r);
      EXECUTE format('REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM %I', r);
      EXECUTE format('REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM %I', r);
      EXECUTE format('REVOKE ALL ON ALL FUNCTIONS IN SCHEMA private FROM %I', r);
    END IF;
  END LOOP;
END $$;

-- 5. Least-privilege grants to the n8n runtime role only (no access to private schema)
GRANT USAGE ON SCHEMA public TO clinicos_n8n_runtime;
GRANT SELECT ON TABLE public.clinics, public.providers, public.services, public.provider_services, public.working_hours, public.system_events TO clinicos_n8n_runtime;
GRANT SELECT, INSERT, UPDATE ON TABLE public.contacts, public.conversations, public.messages, public.appointments, public.outbox TO clinicos_n8n_runtime;
GRANT INSERT ON TABLE public.system_events TO clinicos_n8n_runtime;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO clinicos_n8n_runtime;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO clinicos_n8n_runtime;
