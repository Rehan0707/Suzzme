-- Supabase can grant client roles EXECUTE directly when creating functions.
-- Revoking PUBLIC alone does not remove those explicit role grants.
revoke all on function public.claim_companion_deliveries(),
    public.enqueue_companion_delivery()
    from public, anon, authenticated;
do $$ begin
    if to_regprocedure('public.rls_auto_enable()') is not null then
        execute 'revoke all on function public.rls_auto_enable() from public, anon, authenticated';
    end if;
end $$;
grant execute on function public.claim_companion_deliveries() to service_role;
notify pgrst, 'reload schema';
