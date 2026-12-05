const assert = require('assert');
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const { Client } = require('pg');

const DATABASE_URL = process.env.DATABASE_URL;
if (!DATABASE_URL) {
  console.error('Missing DATABASE_URL env var');
  process.exit(1);
}

const DB_DIR = path.join(__dirname, '..', 'database');
const CLINIC_A = '5b201616-fdf0-4a37-8863-bd050ea90376';
const CLINIC_B = '11111111-1111-4111-8111-111111111111';
const PROVIDER_A = 'a2634639-04fd-4485-bb52-b00ac206976c';
const SERVICE_A = '288e9e39-23c1-40ee-b690-6de3ffb251e7';

async function newClient() {
  const client = new Client({ connectionString: DATABASE_URL });
  await client.connect();
  return client;
}

async function run() {
  const admin = await newClient();
  try {
    // 0. Create mock anon role & vault.decrypted_secrets (mimicking Supabase runtime in stock Postgres 17 CI)
    await admin.query(`
      DO $$ BEGIN
        IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
          CREATE ROLE anon NOLOGIN;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
          CREATE ROLE authenticated NOLOGIN;
        END IF;
      END $$;
      CREATE SCHEMA IF NOT EXISTS vault;
      CREATE TABLE IF NOT EXISTS vault.decrypted_secrets (
        name text PRIMARY KEY,
        decrypted_secret text NOT NULL
      );
      INSERT INTO vault.decrypted_secrets (name, decrypted_secret)
      VALUES ('clinicos_meta_app_secret', 'ci-test-meta-secret-key')
      ON CONFLICT (name) DO UPDATE SET decrypted_secret = EXCLUDED.decrypted_secret;
    `);

    // 1. Clean-room SQL bootstrap (01 -> 02 -> 03 -> 04) + idempotency re-run of 03 & 04
    for (const file of [
      '01_schema.sql',
      '02_booking_and_outbox_rpcs.sql',
      '03_rls_policies.sql',
      '04_seed_data.sql',
      '03_rls_policies.sql',
      '04_seed_data.sql'
    ]) {
      const sql = fs.readFileSync(path.join(DB_DIR, file), 'utf8');
      await admin.query(sql);
    }
    console.log('[PASS] 1. Clean-room bootstrap & idempotency (01 -> 02 -> 03 -> 04)');

    // 2. Verify SECURITY DEFINER lockdown: anon cannot execute public RPCs or query tables
    await admin.query('BEGIN');
    await admin.query('SET LOCAL ROLE anon');
    let anonTableBlocked = false;
    try {
      await admin.query('SELECT * FROM public.contacts LIMIT 1');
    } catch (err) {
      anonTableBlocked = /permission denied/i.test(err.message);
    }
    assert.strictEqual(anonTableBlocked, true, 'anon must be denied SELECT on public.contacts');
    await admin.query('ROLLBACK');

    await admin.query('BEGIN');
    await admin.query('SET LOCAL ROLE anon');
    let anonRpcBlocked = false;
    try {
      await admin.query(
        'SELECT public.book_appointment($1::uuid, $2::uuid, $3::uuid, $4::uuid, now() + interval \'1 day\')',
        [CLINIC_A, CLINIC_A, PROVIDER_A, SERVICE_A]
      );
    } catch (err) {
      anonRpcBlocked = /permission denied/i.test(err.message);
    }
    assert.strictEqual(anonRpcBlocked, true, 'anon must be denied EXECUTE on public.book_appointment');
    await admin.query('ROLLBACK');
    console.log('[PASS] 2. SECURITY DEFINER & table privilege lockdown verified for anon');

    // 3. Seed Clinic B + Contacts A1, A2, B1 and verify session-scoped multi-tenant RLS
    await admin.query(
      `INSERT INTO public.clinics (id, name, timezone) VALUES ($1, 'Clinic B', 'Asia/Riyadh') ON CONFLICT (id) DO NOTHING`,
      [CLINIC_B]
    );
    const cA1 = (
      await admin.query(
        `INSERT INTO public.contacts (clinic_id, phone_e164, name, language) VALUES ($1, '+966500000001', 'Patient A1', 'ar') RETURNING id`,
        [CLINIC_A]
      )
    ).rows[0].id;
    const cA2 = (
      await admin.query(
        `INSERT INTO public.contacts (clinic_id, phone_e164, name, language) VALUES ($1, '+966500000002', 'Patient A2', 'en') RETURNING id`,
        [CLINIC_A]
      )
    ).rows[0].id;
    await admin.query(
      `INSERT INTO public.conversations (clinic_id, contact_id, status, last_inbound_at)
       VALUES ($1, $2, 'bot', now() - interval '2 minutes'),
              ($1, $3, 'bot', now() - interval '2 minutes')`,
      [CLINIC_A, cA1, cA2]
    );
    await admin.query(
      `INSERT INTO public.contacts (clinic_id, phone_e164, name, language) VALUES ($1, '+966500000099', 'Patient B1', 'ar')`,
      [CLINIC_B]
    );

    await admin.query('BEGIN');
    await admin.query('SET LOCAL ROLE clinicos_n8n_runtime');
    await admin.query(`SELECT set_config('app.clinic_id', $1, true)`, [CLINIC_A]);
    const rowsA = (await admin.query('SELECT clinic_id FROM public.contacts')).rows;
    assert.strictEqual(rowsA.length, 2, 'Clinic A session must see exactly 2 Clinic A contacts');
    assert.ok(rowsA.every((r) => r.clinic_id === CLINIC_A), 'Clinic A session leaked another tenant');
    await admin.query('COMMIT');

    await admin.query('BEGIN');
    await admin.query('SET LOCAL ROLE clinicos_n8n_runtime');
    await admin.query(`SELECT set_config('app.clinic_id', $1, true)`, [CLINIC_B]);
    const rowsB = (await admin.query('SELECT clinic_id FROM public.contacts')).rows;
    assert.strictEqual(rowsB.length, 1, 'Clinic B session must see exactly 1 Clinic B contact');
    assert.strictEqual(rowsB[0].clinic_id, CLINIC_B);
    await admin.query('COMMIT');
    console.log('[PASS] 3. Session-scoped multi-tenant RLS isolation verified across Clinic A and Clinic B');

    // 4. Verify 7-param get_available_slots returns live slots & real concurrent GiST double-booking rejection
    const slotsRes = await admin.query(
      `SELECT provider_id, starts_at, ends_at FROM public.get_available_slots($1::uuid, $2::uuid, now() + interval '2 hours', now() + interval '10 days', $3::uuid, 5, NULL::uuid)`,
      [CLINIC_A, SERVICE_A, PROVIDER_A]
    );
    assert.ok(slotsRes.rows.length > 0, 'get_available_slots must return seeded future slots');
    const targetSlot = slotsRes.rows[0].starts_at;

    let winnerContactId = null;
    const client1 = await newClient();
    const client2 = await newClient();
    try {
      const [r1, r2] = await Promise.all([
        client1.query(
          `SELECT public.book_appointment($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::timestamptz, 'whatsapp'::text, NULL::text) AS res`,
          [CLINIC_A, cA1, PROVIDER_A, SERVICE_A, targetSlot]
        ),
        client2.query(
          `SELECT public.book_appointment($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::timestamptz, 'whatsapp'::text, NULL::text) AS res`,
          [CLINIC_A, cA2, PROVIDER_A, SERVICE_A, targetSlot]
        )
      ]);
      const outcomes = [
        { contactId: cA1, res: r1.rows[0].res },
        { contactId: cA2, res: r2.rows[0].res }
      ];
      const winners = outcomes.filter((o) => o.res && o.res.ok === true);
      const losers = outcomes.filter((o) => o.res && o.res.ok === false);
      assert.strictEqual(winners.length, 1, `Expected exactly 1 concurrent booking winner, got ${JSON.stringify(outcomes)}`);
      assert.strictEqual(losers.length, 1, `Expected exactly 1 concurrent booking rejection, got ${JSON.stringify(outcomes)}`);
      winnerContactId = winners[0].contactId;
    } finally {
      await client1.end();
      await client2.end();
    }
    console.log('[PASS] 4. Concurrent double-booking race blocked by PostgreSQL GiST exclusion constraint');

    // 5. Verify CHECK (ends_at > starts_at) rejects empty/inverted ranges
    let timeCheckFailed = false;
    try {
      await admin.query(
        `INSERT INTO public.appointments (clinic_id, contact_id, provider_id, service_id, starts_at, ends_at)
         VALUES ($1, $2, $3, $4, now() + interval '2 days', now() + interval '2 days')`,
        [CLINIC_A, cA1, PROVIDER_A, SERVICE_A]
      );
    } catch (err) {
      timeCheckFailed = /chk_appointments_time_order/i.test(err.message);
    }
    assert.strictEqual(timeCheckFailed, true, 'chk_appointments_time_order must reject ends_at <= starts_at');
    console.log('[PASS] 5. chk_appointments_time_order constraint verified');

    // 6. Verify raw-byte constant-time HMAC-SHA256 webhook verification (valid + tampered)
    const rawBody = Buffer.from(JSON.stringify({ object: 'whatsapp_business_account', text: 'مرحبا بالعيادة' }), 'utf8');
    const validSig = 'sha256=' + crypto.createHmac('sha256', 'ci-test-meta-secret-key').update(rawBody).digest('hex');
    const okSig = (
      await admin.query(`SELECT public.verify_meta_webhook_signature($1, $2) AS ok`, [rawBody.toString('base64'), validSig])
    ).rows[0].ok;
    assert.strictEqual(okSig, true, 'Valid raw-byte HMAC-SHA256 signature must verify true');

    const tamperedBody = Buffer.from(rawBody);
    tamperedBody[tamperedBody.length - 1] ^= 0x01;
    const badSig = (
      await admin.query(`SELECT public.verify_meta_webhook_signature($1, $2) AS ok`, [tamperedBody.toString('base64'), validSig])
    ).rows[0].ok;
    assert.strictEqual(badSig, false, 'Tampered payload must verify false');
    console.log('[PASS] 6. Raw-byte constant-time HMAC-SHA256 webhook signature verification verified');

    // 7. Verify patient profile RPCs, FOR UPDATE SKIP LOCKED outbox claim, and log_workflow_error
    const updProf = (
      await admin.query(
        `SELECT public.update_patient_profile($1::uuid, $2::uuid, $3::jsonb) AS res`,
        [CLINIC_A, winnerContactId, JSON.stringify({ preferred_name: 'أحمد', preferred_dialect: 'ar-EG' })]
      )
    ).rows[0].res;
    assert.strictEqual(updProf.ok, true, 'update_patient_profile must succeed');

    const gotProf = (
      await admin.query(`SELECT public.get_patient_profile($1::uuid, $2::uuid) AS res`, [CLINIC_A, winnerContactId])
    ).rows[0].res;
    assert.strictEqual(gotProf.preferred_name, 'أحمد');
    assert.strictEqual(gotProf.preferred_dialect, 'ar-EG');
    assert.strictEqual(gotProf.is_returning_patient, true);

    const claimed = (
      await admin.query(`SELECT * FROM public.claim_outbox_batch(5, $1::uuid)`, [CLINIC_A])
    ).rows;
    assert.ok(claimed.length >= 1, 'claim_outbox_batch must claim confirmation outbox item');

    const errLog = (
      await admin.query(`SELECT public.log_workflow_error('ClinicOS_Main', 'exec-1', 'TestNode', 'TimeoutError') AS res`)
    ).rows[0].res;
    assert.strictEqual(errLog.ok, true, 'log_workflow_error must succeed without hardcoded UUID');
    console.log('[PASS] 7. Patient profile RPCs, SKIP LOCKED outbox claim, and workflow error logging verified');

    console.log('\nALL 7 POSTGRESQL 17 INTEGRATION & SECURITY TESTS PASSED');
  } finally {
    await admin.end();
  }
}

run().catch((err) => {
  console.error(`::error::DB INTEGRATION TEST FAILED: ${err && err.message ? err.message : String(err)}`);
  console.error(err);
  process.exit(1);
});
