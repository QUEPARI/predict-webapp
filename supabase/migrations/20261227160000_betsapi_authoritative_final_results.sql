CREATE OR REPLACE FUNCTION public.wc27_bets_finish(p_lease uuid, p_endpoint text, p_events jsonb, p_error text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare parts text[];x jsonb;m public.matches;c public.matches; pid uuid; matches_n int; homefirst boolean; h int;a int; dt timestamptz; applied int:=0; skipped int:=0; matched int:=0;was_open boolean;
begin perform 1 from predict_private.wc27_poll where id and lease=p_lease for update;if not found then raise exception 'Expired request';end if;
if p_error is not null then update predict_private.wc27_poll set lease=null,last_error=left(p_error,120),next_try=now()+interval '5 minutes' where id;return jsonb_build_object('error',p_error);end if;
if p_endpoint not in ('ended','upcoming','inplay') or jsonb_typeof(p_events) is distinct from 'array' or jsonb_array_length(p_events)>100 then raise exception 'Invalid batch';end if;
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
 if p_endpoint='inplay' then
 if x->>'time_status' is distinct from '1' or m.status not in ('scheduled','live') or m.needs_review then continue;end if;
 parts:=regexp_match(x->>'ss','^ *([0-9]{1,2})(?: *\(([0-9]{1,2})\))? *- *([0-9]{1,2})(?: *\(([0-9]{1,2})\))? *$');
 h:=parts[case when homefirst then 1 else 3 end]::int;a:=parts[case when homefirst then 3 else 1 end]::int;
 if m.status<>'live' or (h is not null and (h,a) is distinct from (m.api_live_home,m.api_live_away)) then applied:=applied+1;end if;
 update predict_private.wc27_api_pairs set event_id=x->>'id' where copy=pid and event_id is null;
 update public.matches set status='live',predictions_enabled=false,prediction_window_closed=true,api_live_legs=case when parts is null then api_live_legs when parts[2] is not null and parts[4] is not null then (case when homefirst then parts[2]||'–'||parts[4] else parts[4]||'–'||parts[2] end) else null end,api_live_home=coalesce(h,api_live_home),api_live_away=coalesce(a,api_live_away),api_seen=clock_timestamp() where id=pid;
 elsif p_endpoint='ended' then
 if x->>'time_status' is distinct from '3' or coalesce(x->>'ss','')!~'^[0-9]{1,2}-[0-9]{1,2}$' or dt>now() then continue;end if;
 h:=split_part(x->>'ss','-',case when homefirst then 1 else 2 end)::int;
 a:=split_part(x->>'ss','-',case when homefirst then 2 else 1 end)::int;
 if m.first_to is null or greatest(h,a)<>m.first_to or h=a or m.status in('cancelled','postponed') or m.needs_review then skipped:=skipped+1;continue;end if;
 update predict_private.wc27_api_pairs set event_id=x->>'id',api_home=h,api_away=a where copy=pid;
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