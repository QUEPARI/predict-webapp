CREATE OR REPLACE FUNCTION predict_private.ko_catalog()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform predict_private.ko_admin();
  return jsonb_build_object('sports',(select jsonb_agg(jsonb_build_object('id',id,'name',name,'slug',slug)) from public.sports where slug in ('darts','football')),
    'tournaments',(select coalesce(jsonb_agg(jsonb_build_object('id',t.id,'name',t.name,'status',t.status)),'[]') from public.tournaments t join predict_private.knockout_tournaments k on k.tournament_id=t.id where t.results_archived_at is null));
end $function$
;
CREATE OR REPLACE FUNCTION predict_private.set_score_source(p_tournament uuid, p_source text, p_url text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cfg predict_private.mastercaller_sources%rowtype;
begin
 perform predict_private.ko_admin();
 if exists(select 1 from predict_private.wc27_api_layout where tournament_id=p_tournament) then raise exception 'BETS.API is de vaste uitslagenbron';end if;
 perform 1 from public.tournaments where id=p_tournament for update;
 select * into cfg from predict_private.mastercaller_sources where tournament_id=p_tournament for update;
 if cfg.automatic_setup then
  if p_source is distinct from 'mastercaller_test' or predict_private.mastercaller_url(p_url) is distinct from cfg.url then raise exception 'De Mastercaller-bron staat vast bij een automatisch aangemaakt toernooi' using errcode='42501';end if;
  return true;
 end if;
 return predict_private.set_score_source_internal(p_tournament,p_source,p_url);
end $function$
;
CREATE OR REPLACE FUNCTION predict_private.get_score_source(p_tournament uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 return (predict_private.get_score_source_internal(p_tournament)||predict_private.mc_source_info(p_tournament)||
 jsonb_build_object('manual_results',(select coalesce(jsonb_agg(jsonb_build_object(
  'match_id',m.id,'home_name',m.home_name,'away_name',m.away_name,'home_score',r.home_score,'away_score',r.away_score,
  'source_home_score',r.source_home_score,'source_away_score',r.source_away_score,'source_checked_at',r.source_checked_at,'conflict',r.conflict)),'[]')
  from predict_private.mastercaller_manual_results r join public.matches m on m.id=r.match_id where m.tournament_id=p_tournament))
|| case when exists(select 1 from predict_private.wc27_api_layout where tournament_id=p_tournament) then jsonb_build_object('source','betsapi') else '{}'::jsonb end);end $function$
;
CREATE OR REPLACE FUNCTION public.admin_record_source_result(p_match uuid, p_home integer, p_away integer)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$begin perform predict_private.ko_admin();return predict_private.record_source_result(p_match,p_home,p_away);end $function$
;
do $$begin if exists(select from predict_private.wc27_api_pairs where original is not null) then raise exception 'Actieve toernooikoppeling';end if;end$$;
drop trigger wc27_copy_finished_result on public.matches;drop function predict_private.wc27_copy_finished_result();
drop trigger wc27_reverse_manual on public.matches;drop function predict_private.wc27_reverse_manual();
drop trigger wc27_pair_names on public.matches;drop function predict_private.wc27_roster_mirror();
drop trigger wc27_api_priority on public.matches;drop function predict_private.wc27_api_priority();
drop trigger wc27_save_manual on predict_private.mastercaller_manual_results;drop function predict_private.wc27_save_manual();
drop trigger wc27_detached_manual on predict_private.wc27_api_pairs;drop function predict_private.wc27_detached_manual();
drop function save_knockout_template(text,uuid,text,integer,jsonb,text);
drop function manage_knockout_template(uuid,text,uuid,text,integer,jsonb,text);
drop function delete_knockout_template(uuid);
drop function predict_private.ko_save_template(text,uuid,text,integer,jsonb,text);
drop function predict_private.manage_knockout_template(uuid,text,uuid,text,integer,jsonb,text);
drop function predict_private.delete_knockout_template(uuid);
drop table predict_private.knockout_templates;

CREATE OR REPLACE FUNCTION public.wc27_bets_claim()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$declare s predict_private.wc27_poll; active boolean; due boolean; e text; begin select * into s from predict_private.wc27_poll where id for update;
if s.last_call>now()-interval '59 seconds' or s.next_try>now() or not exists(select 1 from public.tournaments where id='1f018d5d-eb60-4fdd-a456-3d3e031b2030' and status in('published','active','draft') and ends_at+interval '1 day'>now()) or exists(select 1 from public.matches m join public.tournament_rounds r on r.id=m.round_id where m.tournament_id='1f018d5d-eb60-4fdd-a456-3d3e031b2030' and r.round_order=7 and m.status='finished') then return null;end if;
select exists(select 1 from public.matches where tournament_id='1f018d5d-eb60-4fdd-a456-3d3e031b2030' and status in('scheduled','live') and scheduled_start between now()-interval '6 hours' and now()+interval '20 minutes') into active;
due:=(now() at time zone 'Europe/Amsterdam')::time>=time '12:00' and (s.last_schedule at time zone 'Europe/Amsterdam')::date is distinct from (now() at time zone 'Europe/Amsterdam')::date;
if not due and not active and s.last_call>now()-interval '4 hours' then return null;end if;
e:=case when due then 'upcoming' else 'ended' end;
update predict_private.wc27_poll set lease=gen_random_uuid(),last_call=clock_timestamp(),calls=calls+1,last_schedule=case when e='upcoming' then now() else last_schedule end where id returning * into s;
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
update predict_private.wc27_poll set lease=null,last_ok=clock_timestamp(),last_error=null,next_try=null where id;return jsonb_build_object('matched',matched,'changed',applied,'unmatched',skipped);end $function$
;
alter table predict_private.wc27_api_pairs add constraint wc27_no_legacy_link check(original is null);
alter table predict_push.deliveries drop constraint deliveries_kind_check, add constraint deliveries_kind_check check(kind in ('reminder','announcement','custom','match_result'));
create function predict_push.match_finished() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.status <> 'finished' or new.home_score is null or new.away_score is null or not exists(select from predict_push.config where enabled) then return new; end if;
 if tg_op='UPDATE' and old.status='finished' and old.home_score is not null and old.away_score is not null then return new;end if;
 insert into predict_push.deliveries(subscription_id,dedupe_key,kind,tournament_id,title,body,expires_at)
 select s.id,'match-result:'||new.id,'match_result',new.tournament_id,
 format('%s (%s–%s) %s',new.home_name,new.home_score,new.away_score,new.away_name),
 case when pts=0 then 'Geen punten 😢' else '+'||pts||' punten '||case when p.home_score=new.home_score and p.away_score=new.away_score then '😁' else '🙂' end end,now()+interval '24 hours'
 from public.match_predictions p join predict_push.subscriptions s on s.user_id=p.user_id
 join public.round_scoring r on r.tournament_id=new.tournament_id and r.round_id=new.round_id
 join public.tournament_scoring t on t.tournament_id=new.tournament_id
 cross join lateral (select case when sign(p.home_score-p.away_score)<>sign(new.home_score-new.away_score) then 0 when (p.home_score,p.away_score)=(new.home_score,new.away_score) then r.exact_score_points+case when t.scoring_mode='additive' then r.winner_points else 0 end else r.winner_points end pts) calc
 where p.match_id=new.id on conflict(subscription_id,dedupe_key) do nothing;
 return new;
end $$;
revoke all on function predict_push.match_finished() from public,anon,authenticated;
create trigger predict_match_finished after insert or update of status,home_score,away_score on public.matches for each row when(new.status='finished') execute function predict_push.match_finished();