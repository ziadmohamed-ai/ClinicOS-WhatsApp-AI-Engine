-- =====================================================================
-- ClinicOS Row-Level Security (RLS) Policies — Supabase SQL Editor Template
-- (One Supabase Project per Clinic — Pure SQL alternative to 03_rls_policies.sql)
--
-- Instructions for Supabase SQL Editor (no psql required):
--   1. Copy the contents of this file into the Supabase SQL Editor.
--   2. Replace the single placeholder <CLINIC_UUID> below with your clinic's
--      UUID (printed as CLINIC_ID=<uuid> by scripts/new_clinic.sh, or from
--      SELECT id FROM public.clinics;).
--   3. Click "Run". If the placeholder is left unreplaced or is not a valid
--      UUID, this script fails closed with RAISE EXCEPTION.
-- =====================================================================

DO $$
DECLARE
  -- STEP 1: Replace the placeholder below with your clinic UUID:
  v_raw_clinic_id text := btrim('<CLINIC_UUID>');
  v_placeholder   text := '<' || 'CLINIC_UUID' || '>';
  v_clinic_id     uuid;
BEGIN
  IF v_raw_clinic_id = '' OR v_raw_clinic_id = v_placeholder OR position(v_placeholder in v_raw_clinic_id) > 0 THEN
    RAISE EXCEPTION 'Unreplaced placeholder % in database/03a_rls_policies_template.sql. Replace % with your clinic UUID before running in Supabase SQL Editor.', v_placeholder, v_placeholder;
  END IF;

  BEGIN
    v_clinic_id := v_raw_clinic_id::uuid;
  EXCEPTION WHEN invalid_text_representation THEN
    RAISE EXCEPTION 'Invalid clinic_id UUID "%" in database/03a_rls_policies_template.sql. Replace % with a valid clinic UUID.', v_raw_clinic_id, v_placeholder;
  END;

  ALTER TABLE public.clinics ENABLE ROW LEVEL SECURITY;
  ALTER TABLE public.providers ENABLE ROW LEVEL SECURITY;
  ALTER TABLE public.services ENABLE ROW LEVEL SECURITY;
  ALTER TABLE public.provider_services ENABLE ROW LEVEL SECURITY;
  ALTER TABLE public.working_hours ENABLE ROW LEVEL SECURITY;
  ALTER TABLE public.contacts ENABLE ROW LEVEL SECURITY;
  ALTER TABLE public.conversations ENABLE ROW LEVEL SECURITY;
  ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;
  ALTER TABLE public.appointments ENABLE ROW LEVEL SECURITY;
  ALTER TABLE public.outbox ENABLE ROW LEVEL SECURITY;
  ALTER TABLE public.system_events ENABLE ROW LEVEL SECURITY;

  DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.clinics;
  EXECUTE format(
    'CREATE POLICY clinicos_runtime_clinic_scope ON public.clinics FOR SELECT TO clinicos_api_owner USING (id = (%L)::uuid)',
    v_clinic_id::text
  );

  DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.providers;
  EXECUTE format(
    'CREATE POLICY clinicos_runtime_clinic_scope ON public.providers FOR SELECT TO clinicos_api_owner USING (clinic_id = (%L)::uuid)',
    v_clinic_id::text
  );

  DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.services;
  EXECUTE format(
    'CREATE POLICY clinicos_runtime_clinic_scope ON public.services FOR SELECT TO clinicos_api_owner USING (clinic_id = (%L)::uuid)',
    v_clinic_id::text
  );

  DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.provider_services;
  EXECUTE format(
    'CREATE POLICY clinicos_runtime_clinic_scope ON public.provider_services FOR SELECT TO clinicos_api_owner USING (clinic_id = (%L)::uuid)',
    v_clinic_id::text
  );

  DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.working_hours;
  EXECUTE format(
    'CREATE POLICY clinicos_runtime_clinic_scope ON public.working_hours FOR SELECT TO clinicos_api_owner USING (clinic_id = (%L)::uuid)',
    v_clinic_id::text
  );

  DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.contacts;
  EXECUTE format(
    'CREATE POLICY clinicos_runtime_clinic_scope ON public.contacts FOR ALL TO clinicos_api_owner USING (clinic_id = (%L)::uuid) WITH CHECK (clinic_id = (%L)::uuid)',
    v_clinic_id::text, v_clinic_id::text
  );

  DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.conversations;
  EXECUTE format(
    'CREATE POLICY clinicos_runtime_clinic_scope ON public.conversations FOR ALL TO clinicos_api_owner USING (clinic_id = (%L)::uuid) WITH CHECK (clinic_id = (%L)::uuid)',
    v_clinic_id::text, v_clinic_id::text
  );

  DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.messages;
  EXECUTE format(
    'CREATE POLICY clinicos_runtime_clinic_scope ON public.messages FOR ALL TO clinicos_api_owner USING (clinic_id = (%L)::uuid) WITH CHECK (clinic_id = (%L)::uuid)',
    v_clinic_id::text, v_clinic_id::text
  );

  DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.appointments;
  EXECUTE format(
    'CREATE POLICY clinicos_runtime_clinic_scope ON public.appointments FOR ALL TO clinicos_api_owner USING (clinic_id = (%L)::uuid) WITH CHECK (clinic_id = (%L)::uuid)',
    v_clinic_id::text, v_clinic_id::text
  );

  DROP POLICY IF EXISTS clinicos_runtime_clinic_scope ON public.outbox;
  EXECUTE format(
    'CREATE POLICY clinicos_runtime_clinic_scope ON public.outbox FOR ALL TO clinicos_api_owner USING (clinic_id = (%L)::uuid) WITH CHECK (clinic_id = (%L)::uuid)',
    v_clinic_id::text, v_clinic_id::text
  );

  DROP POLICY IF EXISTS clinicos_runtime_system_events_insert ON public.system_events;
  EXECUTE format(
    'CREATE POLICY clinicos_runtime_system_events_insert ON public.system_events FOR INSERT TO clinicos_api_owner WITH CHECK (clinic_id IS NULL OR clinic_id = (%L)::uuid)',
    v_clinic_id::text
  );

  DROP POLICY IF EXISTS clinicos_runtime_system_events_select ON public.system_events;
  EXECUTE format(
    'CREATE POLICY clinicos_runtime_system_events_select ON public.system_events FOR SELECT TO clinicos_api_owner USING (clinic_id = (%L)::uuid)',
    v_clinic_id::text
  );
END $$;

GRANT SELECT ON TABLE public.clinics, public.providers, public.services, public.provider_services, public.working_hours, public.system_events TO clinicos_api_owner;
GRANT SELECT, INSERT, UPDATE ON TABLE public.contacts, public.conversations, public.messages, public.appointments, public.outbox TO clinicos_api_owner;
GRANT INSERT ON TABLE public.system_events TO clinicos_api_owner;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO clinicos_api_owner;

-- Enforce least-privilege RPC grants for clinicos_api_owner (SQL-01 & SQL-02)
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA private FROM clinicos_api_owner;
GRANT USAGE ON SCHEMA private TO clinicos_api_owner;
GRANT EXECUTE ON FUNCTION private.claim_outbox_batch_with_route(integer, uuid) TO clinicos_api_owner;

DO $$
DECLARE
  v_sig text;
  v_sigs text[] := ARRAY[
    'public.apply_outbox_delivery_status(uuid, text, text, timestamptz, text)',
    'public.apply_voice_transcription(jsonb, text)',
    'public.authorize_outbox_send(uuid, uuid)',
    'public.book_appointment(uuid, uuid, uuid, uuid, timestamptz, text)',
    'public.book_appointment(uuid, uuid, uuid, uuid, timestamptz, text, text)',
    'public.cancel_appointment(uuid, uuid, uuid, text)',
    'public.cancel_patient_appointments_from_chat(uuid, uuid)',
    'public.claim_outbox_batch(integer, uuid)',
    'public.classify_whatsapp_opt_out_scope(text)',
    'public.enqueue_message(uuid, uuid, text, jsonb, text, boolean)',
    'public.get_available_slots(uuid, uuid, timestamptz, timestamptz, uuid, integer)',
    'public.get_available_slots(uuid, uuid, timestamptz, timestamptz, uuid, integer, uuid)',
    'public.get_clinic_snapshot(uuid)',
    'public.get_conversation_context(uuid, uuid, integer, uuid)',
    'public.get_conversation_fresh_state(uuid, uuid, uuid)',
    'public.get_patient_profile(uuid, uuid)',
    'public.get_patient_upcoming_appointments(uuid, uuid)',
    'public.ingest_inbound_message(uuid, text, text, text, text, text, jsonb, timestamptz)',
    'public.ingest_meta_webhook_batch(jsonb)',
    'public.log_workflow_error(text, text, text, text)',
    'public.mark_outbox_failure(uuid, uuid, text, text)',
    'public.mark_outbox_sent(uuid, uuid, text)',
    'public.reschedule_appointment(uuid, uuid, uuid, timestamptz)',
    'public.resolve_whatsapp_clinic(text)',
    'public.set_communications_opt_out(uuid, uuid, boolean)',
    'public.set_contact_language(uuid, uuid, text)',
    'public.set_opt_out(uuid, uuid, boolean)',
    'public.update_conversation(uuid, uuid, text, jsonb, boolean)',
    'public.update_message_transcription(uuid, uuid, text)',
    'public.update_patient_profile(uuid, uuid, jsonb)',
    'public.verify_meta_webhook_challenge(text, text, text)',
    'public.verify_meta_webhook_signature(text, text)'
  ];
BEGIN
  FOREACH v_sig IN ARRAY v_sigs LOOP
    IF to_regprocedure(v_sig) IS NOT NULL THEN
      EXECUTE 'GRANT EXECUTE ON FUNCTION ' || v_sig || ' TO clinicos_api_owner';
    END IF;
  END LOOP;
END $$;
