create table if not exists public.companion_appearance (
    firebase_uid text primary key references public.app_accounts(firebase_uid) on delete cascade,
    mascot_color text not null check (mascot_color in ('blue','pink','red','orange','yellow','green','teal','purple')),
    updated_at timestamptz not null default now()
);
alter table public.companion_appearance enable row level security;
revoke all on public.companion_appearance from public, anon, authenticated;
grant select on public.companion_appearance to anon, authenticated;
create policy companion_appearance_owner on public.companion_appearance
for select to anon, authenticated using (firebase_uid = public.companion_authenticated_uid());

create or replace function public.save_companion_appearance(p_color text)
returns void language plpgsql security definer set search_path = '' as $$
declare uid text := public.companion_authenticated_uid();
begin
    insert into public.companion_appearance(firebase_uid, mascot_color)
    values (uid, p_color)
    on conflict (firebase_uid) do update
    set mascot_color = excluded.mascot_color, updated_at = now();
end;
$$;
revoke all on function public.save_companion_appearance(text) from public;
grant execute on function public.save_companion_appearance(text) to anon, authenticated;
