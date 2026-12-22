alter table predict_private.wc27_poll add last_changed integer, add last_endpoint text, add retry_endpoint text;
CREATE OR REPLACE FUNCTION public.wc27_bets_claim()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$declare s predict_private.wc27_poll; active boolean; due boolean; e text; begin select * into s from predict_private.wc27_poll where id for update;
if s.last_call>now()-interval '59 seconds' or s.next_try>now() or not exists(select 1 from public.tournaments where id='1f018d5d-eb60-4fdd-a456-3d3e031b2030' and status in('published','active','draft') and ends_at+interval '1 day'>now()) or exists(select 1 from public.matches m join public.tournament_rounds r on r.id=m.round_id where m.tournament_id='1f018d5d-eb60-4fdd-a456-3d3e031b2030' and r.round_order=7 and m.status='finished') then return null;end if;
select exists(select 1 from public.matches where tournament_id='1f018d5d-eb60-4fdd-a456-3d3e031b2030' and status in('scheduled','live') and scheduled_start between now()-interval '6 hours' and now()+interval '20 minutes') into active;
due:=(now() at time zone 'Europe/Amsterdam')::time>=time '12:00' and (s.last_schedule at time zone 'Europe/Amsterdam')::date is distinct from (now() at time zone 'Europe/Amsterdam')::date;
if s.retry_endpoint is null and not due and not active and s.last_call>now()-interval '4 hours' then return null;end if;
e:=coalesce(s.retry_endpoint,case when due then 'upcoming' else 'ended' end);
update predict_private.wc27_poll set last_endpoint=e,retry_endpoint=null,lease=gen_random_uuid(),last_call=clock_timestamp(),calls=calls+1,last_schedule=case when e='upcoming' then now() else last_schedule end where id returning * into s;
return jsonb_build_object('lease',s.lease,'endpoint',e);end $function$
;
CREATE OR REPLACE FUNCTION public.wc27_bets_finish(p_lease uuid, p_endpoint text, p_events jsonb, p_error text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare x jsonb;m public.matches;c public.matches; pid uuid; matches_n int; homefirst boolean; h int;a int; dt timestamptz; applied int:=0; skipped int:=0; matched int:=0;was_open boolean;
begin perform 1 from predict_private.wc27_poll where id and lease=p_lease for update;if not found then raise exception 'Expired request';end if;
if p_error is not null then update predict_private.wc27_poll set lease=null,last_error=left(p_error,120),next_try=now()+interval '5 minutes' where id;return jsonb_build_object('error',p_error);end if;
if p_endpoint not in ('ended','upcoming') or jsonb_typeof(p_events) is distinct from 'array' or jsonb_array_length(p_events)>100 then raise exception 'Invalid batch';end if;
perform 1 from public.tournaments where id in (select tournament_id from predict_private.wc27_api_layout) order by id for update;
for x in select value from jsonb_array_elements(p_events) loop
 if x#>>'{league,id}' is distinct from '35585' or x->>'sport_id' is distinct from '15' or coalesce(x->>'id','')!~'^[0-9]+$' or coalesce(x->>'time','')!~'^[0-9]{10}$' then continue;end if;
 dt:=to_timestamp((x->>'time')::bigint); if dt not between '2026-12-10 00:00+00' and '2027-01-04 01:00+00' then continue;end if;
 select count(*),(array_agg(b.id))[1] into matches_n,pid from public.matches b join predict_private.wc27_api_pairs p on p.copy=b.id where (p.event_id is null or p.event_id=x->>'id') and
 array[predict_private.wc27_name(b.home_name),predict_private.wc27_name(b.away_name)] @> array[predict_private.wc27_name(x#>>'{home,name}'),predict_private.wc27_name(x#>>'{away,name}')] and predict_private.wc27_name(x#>>'{home,name}')<>predict_private.wc27_name(x#>>'{away,name}');
 if matches_n<>1 then skipped:=skipped+1;continue;end if;
 select * into m from public.matches where id=pid for update;
 select b.* into c from public.matches b join predict_private.wc27_api_pairs p on p.copy=b.id where p.copy=pid for update of b;
 homefirst:=predict_private.wc27_name(m.home_name)=predict_private.wc27_name(x#>>'{home,name}');
 if p_endpoint='ended' then
 if x->>'time_status' is distinct from '3' or coalesce(x->>'ss','')!~'^[0-9]{1,2}-[0-9]{1,2}$' or dt>now() then continue;end if;
 h:=split_part(x->>'ss','-',case when homefirst then 1 else 2 end)::int;
 a:=split_part(x->>'ss','-',case when homefirst then 2 else 1 end)::int;
 if m.first_to is null or greatest(h,a)<>m.first_to or h=a or m.status in('cancelled','postponed') or m.needs_review then skipped:=skipped+1;continue;end if;
 update predict_private.wc27_api_pairs set event_id=x->>'id',api_home=h,api_away=a where copy=pid;
 update predict_private.mastercaller_manual_results set source_home_score=h,source_away_score=a,source_checked_at=now(),conflict=(home_score,away_score) is distinct from(h,a) where match_id=pid and (source_home_score,source_away_score) is distinct from (h,a);
 select coalesce(r.home_score,h),coalesce(r.away_score,a) into h,a from (select 1) dummy left join predict_private.mastercaller_manual_results r on r.match_id=pid;
 if (m.status,m.home_score,m.away_score) is distinct from ('finished'::text,h,a) then
 perform predict_private.mc_enter(m.tournament_id);update public.matches set status='finished',home_score=h,away_score=a,predictions_enabled=false,prediction_window_closed=true,updated_at=now() where id=pid;perform predict_private.mc_exit(m.tournament_id);applied:=applied+1;end if;
 elsif x->>'time_status'='0' and c.status='scheduled' and dt>now() then
 update predict_private.wc27_api_pairs set event_id=x->>'id' where copy=pid;
 if predict_private.wc27_time_edit_allowed((select initial_start from predict_private.wc27_api_pairs where copy=pid),c.scheduled_start,dt,clock_timestamp()) then
 update predict_private.wc27_api_pairs set initial_start=coalesce(initial_start,c.scheduled_start,dt) where copy=pid and initial_start is null;
 was_open:=c.predictions_enabled or (c.scheduled_start is null and m.predictions_enabled);
 update public.matches set predictions_enabled=false,scheduled_start=dt,start_time_confirmed=true,source_time_pending=false,updated_at=now() where id=c.id;
 if was_open and not c.prediction_window_closed and not c.needs_review then update public.matches set predictions_enabled=true where id=c.id;end if;
 applied:=applied+1;end if;
 end if;matched:=matched+1;
end loop;
update predict_private.wc27_poll set lease=null,last_changed=applied,last_ok=clock_timestamp(),last_error=null,next_try=null where id;return jsonb_build_object('matched',matched,'changed',applied,'unmatched',skipped);end $function$
;
create function public.admin_predict_api_status(p_id uuid,p_retry boolean default false) returns jsonb language plpgsql security definer set search_path='' as $$
declare s predict_private.wc27_poll; n timestamptz; noon timestamptz; live_due timestamptz; running boolean;
begin perform predict_private.ko_admin();if not exists(select from predict_private.wc27_api_layout where tournament_id=p_id) then raise exception 'Geen API-toernooi';end if;
select * into strict s from predict_private.wc27_poll where id for update;
select exists(select from public.tournaments where id=p_id and status in('published','active','draft') and ends_at+interval '1 day'>now()) and not exists(select from public.matches m join public.tournament_rounds r on r.id=m.round_id where m.tournament_id=p_id and r.round_order=7 and m.status='finished') and exists(select from cron.job where jobname='predict-wc27-betsapi' and active) into running;
if p_retry and s.last_error is not null and running and s.lease is null then update predict_private.wc27_poll set retry_endpoint=coalesce(last_endpoint,'ended'),next_try=null where id returning * into s;end if;
noon:=(((now() at time zone 'Europe/Amsterdam')::date + case when (s.last_schedule at time zone 'Europe/Amsterdam')::date=(now() at time zone 'Europe/Amsterdam')::date then 1 else 0 end)+time '12:00') at time zone 'Europe/Amsterdam';
select min(scheduled_start-interval '20 minutes') into live_due from public.matches where tournament_id=p_id and status in('scheduled','live') and scheduled_start>=now()-interval '6 hours';
n:=greatest(now(),s.next_try,s.last_call+interval '59 seconds',case when s.retry_endpoint is null and s.last_call is not null then least(noon,live_due,s.last_call+interval '4 hours') end);
return jsonb_build_object('ok',s.last_ok,'changed',s.last_changed,'failed',s.last_error is not null,'retry',s.retry_endpoint is not null,'next',case when running then date_trunc('minute',n)+interval '1 minute' end);end$$;
create function public.admin_predict_lock(p_id uuid,p_group text default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare groups jsonb; affected int:=0;
begin perform predict_private.ko_admin();
if not exists(select from public.tournaments where id=p_id and status in('active','published')) then return jsonb_build_object('groups','[]'::jsonb,'affected',0);end if;
if p_group is not null then
 update public.matches m set prediction_window_closed=true,predictions_enabled=false,updated_at=now() where m.tournament_id=p_id and m.status='scheduled' and m.predictions_enabled and not m.prediction_window_closed and m.actual_start is null and predict_private.prediction_time_open(p_id,m.scheduled_start,m.start_time_confirmed)
 and (p_group='r:'||m.round_id::text or p_group='d:'||to_char(m.scheduled_start at time zone 'Europe/Amsterdam','YYYY-MM-DD'));get diagnostics affected=row_count;end if;
with opened as (select m.round_id,(m.scheduled_start at time zone 'Europe/Amsterdam')::date d from public.matches m where m.tournament_id=p_id and m.status='scheduled' and m.predictions_enabled and not m.prediction_window_closed and m.actual_start is null and predict_private.prediction_time_open(p_id,m.scheduled_start,m.start_time_confirmed)),options as
(select 'r:'||r.id::text k,r.name label,count(*) n,0 kind,r.round_order ord from opened o join public.tournament_rounds r on r.id=o.round_id group by r.id,r.name,r.round_order union all select 'd:'||to_char(d,'YYYY-MM-DD'),to_char(d,'DD-MM-YYYY'),count(*),1,0 from opened where d is not null group by d)
select coalesce(jsonb_agg(jsonb_build_object('key',k,'label',label,'n',n) order by kind,ord,k),'[]'::jsonb) into groups from options;
return jsonb_build_object('affected',affected,'groups',groups);end$$;
revoke all on function public.admin_predict_lock(uuid,text), public.admin_predict_api_status(uuid,boolean) from public,anon;
grant execute on function public.admin_predict_lock(uuid,text), public.admin_predict_api_status(uuid,boolean) to authenticated;