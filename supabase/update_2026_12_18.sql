-- ClinicFlow update 8, December 18 2026: "ADHD F/U" follow up reason.
-- Run this in the Supabase SQL Editor AFTER update 6 (clinicflow-update-6-2026-11-04.sql).
-- Safe to run more than once. Nothing is deleted. Patients and history stay as they are.
--
-- What it does:
--   Adds 'adhd' to the follow up reasons the database accepts: the check on the Checking out list
--   (without it, a patient with an ADHD F/U could not be checked out) and the set_followup function.
--   Only set_followup is replaced; every other function is left as it is.

do $$
begin
  if not exists (select 1 from information_schema.columns where table_name = 'checkouts' and column_name = 'school_note') then
    raise exception 'Run update 6 (clinicflow-update-6-2026-11-04.sql) first, then run this one.';
  end if;
end $$;

-- ---- Follow up reason: add 'adhd' -----------------------------------------------------
do $$
declare c record;
begin
  for c in
    select conname from pg_constraint
    where conrelid = 'public.checkouts'::regclass and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%followup_reason%'
  loop
    execute format('alter table public.checkouts drop constraint %I', c.conname);
  end loop;
  alter table public.checkouts add constraint checkouts_followup_reason_check
    check (followup_reason in ('weight_check','asthma','medication_fu','adhd','wcc','generic'));
end $$;

do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as sig
    from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname = 'set_followup'
  loop
    execute 'drop function ' || r.sig;
  end loop;
end $$;

-- Follow up (timeframe and reason, plus an optional note) or clear it (both null).
-- Leaves the school note and Other item as they are.
create or replace function set_followup(p_room_id uuid, p_timeframe text, p_reason text, p_note text default null)
returns void language plpgsql as $$
declare
  v_note text;
  v_cur jsonb;
  v_new jsonb;
begin
  select coalesce(followup, '{}'::jsonb) into v_cur from rooms where id = p_room_id;
  if not found then
    return;
  end if;
  v_cur := v_cur - 'timeframe' - 'reason' - 'note';
  if p_timeframe is null and p_reason is null then
    v_new := v_cur;
  else
    if p_timeframe not in ('1_week', '2_months', '3_months', '6_months', 'other')
       or p_reason not in ('weight_check', 'asthma', 'medication_fu', 'adhd', 'wcc', 'generic') then
      return;
    end if;
    v_note := nullif(left(trim(coalesce(p_note, '')), 300), '');
    v_new := v_cur || jsonb_strip_nulls(jsonb_build_object('timeframe', p_timeframe, 'reason', p_reason, 'note', v_note));
  end if;
  update rooms set
    followup = case when v_new = '{}'::jsonb then null else v_new end,
    claims = coalesce(claims, '{}'::jsonb) - 'followup',
    updated_at = now()
  where id = p_room_id;
end;
$$;

grant execute on all functions in schema public to anon, authenticated, service_role;

notify pgrst, 'reload schema';
