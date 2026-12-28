-- Cloud Agenda preparation runs independently of APNs and the Mac.
-- Push delivery stays paused until its credentials are configured.
-- Before enabling that job, add the SAME COMPANION_WORKER_SECRET
-- in Edge Function Secrets and Vault (name: companion_worker_secret).
-- No Apple private key or service-role key belongs in this SQL file.
create extension if not exists pg_cron;
create extension if not exists pg_net with schema extensions;
select cron.unschedule(jobid) from cron.job where jobname in ('suzzme-companion-delivery', 'suzzme-cloud-summary-prepare');
select cron.schedule('suzzme-cloud-summary-prepare', '* * * * *', 'select public.prepare_due_cloud_summaries();');
select cron.schedule('suzzme-companion-delivery', '* * * * *', $cron$
  select net.http_post(
    url := 'https://xkddrfkdesagugtxuwzu.supabase.co/functions/v1/companion-delivery',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' ||
      (select decrypted_secret from vault.decrypted_secrets where name='companion_gateway_anon_jwt' limit 1),
      'x-companion-worker-secret', (select decrypted_secret from vault.decrypted_secrets where name='companion_worker_secret' limit 1)),
    body := '{}'::jsonb,
    timeout_milliseconds := 10000
  ) where exists(select 1 from vault.decrypted_secrets where name='companion_worker_secret')
    and exists(select 1 from vault.decrypted_secrets where name='companion_gateway_anon_jwt');
$cron$);

-- Activate only after the worker secret, gateway JWT and Apple APNs signing
-- credentials have been configured and a push-enabled device has registered.
select cron.alter_job(jobid, active := false) from cron.job where jobname = 'suzzme-companion-delivery';
