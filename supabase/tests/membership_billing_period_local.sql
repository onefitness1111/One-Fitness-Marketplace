-- Local-only check of the billing-period helpers. Not for the live project.
\set ON_ERROR_STOP on

do $$
declare
  w record;
begin
  select * into w from public.membership_billing_window(
    '{"billingPeriodStart":"2026-12-21","billingPeriodEnd":"2027-01-21"}'::jsonb,
    21,
    date '2027-01-01'
  );
  if w.period_start <> date '2026-12-21' or w.period_end <> date '2027-01-21' or w.open_ended then
    raise exception 'Jan 1 left the Dec 21 paid period: % % %', w.period_start, w.period_end, w.open_ended;
  end if;
  if not public.membership_date_in_window(date '2026-12-22', w.period_start, w.period_end, w.open_ended) then
    raise exception 'Dec 22 should count in the Dec 21 period';
  end if;
  if public.membership_date_in_window(date '2027-01-21', w.period_start, w.period_end, w.open_ended) then
    raise exception 'Jan 21 is the next period';
  end if;

  select * into w from public.membership_billing_window(
    '{"billingPeriodStart":"2026-12-21","billingPeriodEnd":"2027-01-21"}'::jsonb,
    21,
    date '2027-01-25'
  );
  if not w.open_ended then
    raise exception 'an unpaid renewal must keep the old period open';
  end if;
  if not public.membership_date_in_window(date '2027-01-25', w.period_start, w.period_end, w.open_ended) then
    raise exception 'usage after a failed renewal must keep counting';
  end if;

  select * into w from public.membership_billing_window(
    '{"startDate":"2026-06-21"}'::jsonb,
    null,
    date '2027-01-05'
  );
  if w.period_start <> date '2026-12-21' or w.period_end <> date '2027-01-21' then
    raise exception 'missing anchor should fall back to the start day, got % %', w.period_start, w.period_end;
  end if;

  if not public.membership_override_applies('2026-12', '2026-12-21', date '2027-01-01', date '2026-12-21') then
    raise exception 'a December override should still apply on Jan 1 of a Dec 21 period';
  end if;
  if public.membership_override_applies('2026-12', '2027-01-21', date '2027-01-21', date '2027-01-21') then
    raise exception 'a December override must not follow the client into the next paid period';
  end if;
  if public.membership_override_applies('2026-12', '2026-12-21', date '2027-01-01', date '2026-12-21')
     and public.enrollment_session_allowance(
       '{"kind":"membership","maxSessions":10}'::jsonb,
       '{"maxSessionsOverride":16,"maxSessionsOverrideMonth":"2026-12","billingPeriodStart":"2026-12-21","billingPeriodEnd":"2027-01-21"}'::jsonb,
       '2027-01',
       null, null, false
     ) <> 16 then
    raise exception 'December override of 16 was not applied once';
  end if;
end $$;
