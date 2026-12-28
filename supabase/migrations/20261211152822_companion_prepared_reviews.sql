-- Prepared reviews travel in the existing UID-owned summary row. The queue
-- stores an opaque review ID and expiry so alert generation needs no content.
alter table public.companion_delivery_jobs
  drop constraint companion_delivery_jobs_kind_check,
  add constraint companion_delivery_jobs_kind_check
    check (kind in ('routine', 'urgent', 'prepared', 'end'));

create schema if not exists companion_internal;
revoke all on schema companion_internal from public, anon, authenticated;
grant usage on schema companion_internal to service_role;

create function companion_internal.prepared_review_alerts(p_payload jsonb)
returns table(review_id text, expires_at timestamptz)
language sql immutable security invoker set search_path = '' as $$
  select card->>'id', case
    when card->>'notifyUntil' ~ '^[0-9]{10}$'
    then pg_catalog.to_timestamp((card->>'notifyUntil')::double precision)
    end
  from pg_catalog.jsonb_array_elements(
    case when pg_catalog.jsonb_typeof(p_payload->'preparedReviews') = 'array'
      then case when pg_catalog.jsonb_array_length(p_payload->'preparedReviews') <= 3
        then p_payload->'preparedReviews' else '[]'::jsonb end
      else '[]'::jsonb
    end
  ) as card
  where card->>'id' ~ '^[a-f0-9]{64}$'
    and card->>'kind' in ('meetingBrief', 'calendarOverlap')
    and p_payload->>'origin' is distinct from 'cloudAgenda';
$$;
revoke all on function companion_internal.prepared_review_alerts(jsonb) from public, anon, authenticated, service_role;
grant execute on function companion_internal.prepared_review_alerts(jsonb) to service_role;

-- The row writer owns the summary via RLS and has no queue write permission.
-- Definer privileges are limited to this trigger and its own row's UID.
create function companion_internal.enqueue_prepared_review_delivery()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  prefs public.companion_preferences;
  generated timestamptz;
  current_time_local timestamp;
begin
  -- Retire an old lease as soon as the underlying card leaves the summary.
  delete from public.companion_delivery_jobs j
  where j.firebase_uid = new.firebase_uid and j.kind = 'prepared'
    and j.state in ('pending', 'sending')
    and not exists (
      select 1 from companion_internal.prepared_review_alerts(new.payload) a
      where j.event_key = 'prepared:' || a.review_id and a.expires_at > now()
    );

  select * into prefs from public.companion_preferences where firebase_uid = new.firebase_uid;
  if not found or not prefs.urgent_enabled then return new; end if;
  generated := (new.payload->>'generatedAt')::timestamptz;
  if generated is null or generated > now() + interval '5 minutes' or generated < now() - interval '15 minutes' then
    return new;
  end if;
  current_time_local := now() at time zone prefs.time_zone;
  if extract(hour from current_time_local) not between 8 and 21 then return new; end if;

  -- Keep at most two prepared-review alerts per installation per local day.
  -- Take one eligible unseen review per publication and collapse its push with
  -- other prepared alerts on the phone.
  insert into public.companion_delivery_jobs(firebase_uid, installation_id, event_key, kind, generated_at, expires_at)
    select d.firebase_uid, d.installation_id, 'prepared:' || choice.review_id, 'prepared', generated, choice.expires_at
    from public.companion_devices d
    cross join lateral (
      select a.review_id, a.expires_at
      from companion_internal.prepared_review_alerts(new.payload) a
      where a.expires_at > now() and a.expires_at <= now() + interval '15 minutes'
        and not exists (
          select 1 from public.companion_delivery_jobs j
          where j.installation_id = d.installation_id and j.event_key = 'prepared:' || a.review_id
        )
      order by a.expires_at, a.review_id limit 1
    ) choice
    where d.firebase_uid = new.firebase_uid and d.urgent_enabled and d.device_token is not null
      and (
        select count(*) from public.companion_delivery_jobs j
        where j.installation_id = d.installation_id and j.kind = 'prepared'
          and j.state in ('pending', 'sending', 'sent')
          and (j.created_at at time zone prefs.time_zone)::date = current_time_local::date
      ) < 2
    on conflict(installation_id, event_key) do nothing;
  return new;
end $$;
revoke all on function companion_internal.enqueue_prepared_review_delivery() from public, anon, authenticated, service_role;

create trigger companion_summary_prepared_review_delivery
after insert or update of payload on public.companion_summaries
for each row execute function companion_internal.enqueue_prepared_review_delivery();

create function companion_internal.cancel_disabled_prepared_deliveries()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not new.urgent_enabled then
    delete from public.companion_delivery_jobs j
    where j.firebase_uid = new.firebase_uid and j.kind = 'prepared' and j.state in ('pending', 'sending')
      and (tg_table_name = 'companion_preferences' or j.installation_id::text = pg_catalog.to_jsonb(new)->>'installation_id');
  end if;
  return new;
end $$;
revoke all on function companion_internal.cancel_disabled_prepared_deliveries() from public, anon, authenticated, service_role;

create trigger companion_preferences_cancel_prepared_delivery
after update of urgent_enabled on public.companion_preferences
for each row execute function companion_internal.cancel_disabled_prepared_deliveries();
create trigger companion_devices_cancel_prepared_delivery
after update of urgent_enabled on public.companion_devices
for each row execute function companion_internal.cancel_disabled_prepared_deliveries();

-- The existing DELETE trigger cancels outstanding jobs of every kind.
-- Recheck the lease, current payload and both notification settings at send.
grant select on public.companion_summaries to service_role;
create function public.companion_prepared_delivery_current(p_id bigint, p_lease uuid)
returns boolean language sql stable security invoker set search_path = '' as $$
  select exists (
    select 1 from public.companion_delivery_jobs j
    join public.companion_summaries s on s.firebase_uid = j.firebase_uid
    join public.companion_preferences p on p.firebase_uid = j.firebase_uid
    join public.companion_devices d on d.installation_id = j.installation_id and d.firebase_uid = j.firebase_uid
    cross join lateral companion_internal.prepared_review_alerts(s.payload) a
    where j.id = p_id and j.lease_id = p_lease and j.kind = 'prepared' and j.state = 'sending'
      and j.expires_at > now() and a.expires_at > now() and j.event_key = 'prepared:' || a.review_id
      and p.urgent_enabled and d.urgent_enabled and d.device_token is not null
      and extract(hour from now() at time zone p.time_zone) between 8 and 21
  );
$$;
revoke all on function public.companion_prepared_delivery_current(bigint, uuid) from public, anon, authenticated, service_role;
grant execute on function public.companion_prepared_delivery_current(bigint, uuid) to service_role;
