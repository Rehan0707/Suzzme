alter table public.companion_summaries
    add column if not exists iphone_received_at timestamptz,
    add column if not exists iphone_received_generation text;

create or replace function public.acknowledge_companion_summary(summary_generation text)
returns void
language sql
security invoker
set search_path = ''
as $$
    update public.companion_summaries
    set iphone_received_at = now(), iphone_received_generation = summary_generation
    where firebase_uid = (select auth.jwt()->>'sub')
      and payload->>'generatedAt' = summary_generation
      and iphone_received_generation is distinct from summary_generation;
$$;
revoke all on function public.acknowledge_companion_summary(text) from public;
grant execute on function public.acknowledge_companion_summary(text) to anon, authenticated;

-- Reading on iPhone updates the receipt only. It must not enqueue another push.
drop trigger if exists companion_summary_delivery on public.companion_summaries;
create trigger companion_summary_delivery
after insert or update of payload, published_at or delete on public.companion_summaries
for each row execute function public.enqueue_companion_delivery();
