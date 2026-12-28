-- Cloud agenda entries are supplied explicitly by the account owner.
create table public.companion_cloud_agenda (
    firebase_uid text primary key references public.app_accounts(firebase_uid) on delete cascade,
    entries text[] not null check (cardinality(entries) between 1 and 8),
    last_run_day date
);
alter table public.companion_cloud_agenda enable row level security;
revoke all on public.companion_cloud_agenda from public, anon, authenticated;
grant select (firebase_uid, entries) on public.companion_cloud_agenda to anon, authenticated;
create policy cloud_agenda_owner on public.companion_cloud_agenda for select to anon, authenticated
using (firebase_uid = public.companion_authenticated_uid());

create function public.save_companion_cloud_agenda(agenda_entries text[])
returns void language plpgsql security definer set search_path = '' as $$
declare uid text := public.companion_authenticated_uid();
begin
    if coalesce(cardinality(agenda_entries), 0) = 0 then
        delete from public.companion_cloud_agenda where firebase_uid = uid;
        delete from public.companion_summaries
        where firebase_uid = uid and payload->>'origin' = 'cloudAgenda';
        return;
    end if;
    if cardinality(agenda_entries) > 8 or exists (
        select 1 from unnest(agenda_entries) as line(value)
        where value is null or length(btrim(value)) not between 1 and 140
    ) then
        raise exception 'Invalid cloud agenda';
    end if;
    insert into public.companion_cloud_agenda(firebase_uid, entries)
    values (uid, agenda_entries)
    on conflict (firebase_uid) do update set entries = excluded.entries;
end;
$$;
revoke all on function public.save_companion_cloud_agenda(text[]) from public;
grant execute on function public.save_companion_cloud_agenda(text[]) to anon, authenticated;

create function public.prepare_due_cloud_summaries()
returns integer language plpgsql security definer set search_path = '' as $$
declare
    agenda record;
    prepared integer := 0;
    written integer;
begin
    for agenda in
        select a.firebase_uid, a.entries, p.time_zone, slot.today, slot.due
        from public.companion_cloud_agenda a
        join public.companion_preferences p using (firebase_uid)
        cross join lateral (
            select (now() at time zone p.time_zone)::date as today,
                   (date_trunc('day', now() at time zone p.time_zone)
                    + make_interval(hours => p.hour, mins => p.minute)) at time zone p.time_zone as due
        ) slot
        where p.daily_enabled and a.last_run_day is distinct from slot.today
          and now() >= slot.due and now() < slot.due + interval '2 hours'
        order by slot.due, a.firebase_uid
        limit 100
        for update of a skip locked
    loop
        insert into public.companion_summaries(firebase_uid, payload)
        values (agenda.firebase_uid, jsonb_build_object(
            'version', 1, 'origin', 'cloudAgenda', 'generatedAt', to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'localDay', to_char((agenda.today::timestamp at time zone agenda.time_zone) at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'timeZoneIdentifier', agenda.time_zone, 'sources', jsonb_build_array('Cloud Agenda'),
            'checkedSources', jsonb_build_array('Cloud Agenda'),
            'narration', 'Here is your cloud agenda. ' || array_to_string(agenda.entries[1:3], '. '),
            'limitations', jsonb_build_array('Mac sources will update when Suzzme can check them on your Mac.'),
            'items', (select jsonb_agg(jsonb_build_object(
                'id', number, 'title', entry, 'detail', entry, 'source', 'Cloud Agenda', 'kind', 'information'
            ) order by number) from unnest(agenda.entries) with ordinality as e(entry, number))
        ))
        on conflict (firebase_uid) do update
        set payload = excluded.payload, published_at = now()
        where (companion_summaries.payload->>'generatedAt')::timestamptz < agenda.due;
        get diagnostics written = row_count;
        prepared := prepared + written;
        update public.companion_cloud_agenda set last_run_day = agenda.today where firebase_uid = agenda.firebase_uid;
    end loop;
    return prepared;
end;
$$;
revoke all on function public.prepare_due_cloud_summaries() from public, anon, authenticated;
grant execute on function public.prepare_due_cloud_summaries() to service_role;
