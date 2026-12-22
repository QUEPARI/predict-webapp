alter table public.matches add api_live_home smallint,add api_live_away smallint,add api_seen timestamptz;
alter table predict_private.wc27_poll add last_ended timestamptz,add missing_live boolean not null default false;
CREATE OR REPLACE FUNCTION public.wc27_bets_claim()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$declare s predict_private.wc27_poll; active boolean; due boolean; e text; begin select * into s from predict_private.wc27_poll where id for update;
if (s.lease is not null and s.last_call>now()-interval '30 seconds') or s.last_call>now()-(case when exists(select from public.matches m join predict_private.wc27_api_pairs p on p.copy=m.id where m.status='live' and m.api_seen>now()-interval '2 minutes') then interval '13 seconds' else interval '57 seconds' end) or s.next_try>now() or not exists(select 1 from public.tournaments where id='1f018d5d-eb60-4fdd-a456-3d3e031b2030' and status in('published','active','draft') and ends_at+interval '1 day'>now()) or exists(select 1 from public.matches m join public.tournament_rounds r on r.id=m.round_id where m.tournament_id='1f018d5d-eb60-4fdd-a456-3d3e031b2030' and r.round_order=7 and m.status='finished') then return null;end if;
select exists(select 1 from public.matches where tournament_id='1f018d5d-eb60-4fdd-a456-3d3e031b2030' and status in('scheduled','live') and scheduled_start between now()-interval '6 hours' and now()+interval '20 minutes') into active;
due:=(now() at time zone 'Europe/Amsterdam')::time>=time '12:00' and (s.last_schedule at time zone 'Europe/Amsterdam')::date is distinct from (now() at time zone 'Europe/Amsterdam')::date;
if s.retry_endpoint is null and not due and not active and s.last_call>now()-interval '4 hours' then return null;end if;
e:=coalesce(s.retry_endpoint,case when due then 'upcoming' when active and not(s.missing_live and s.last_endpoint='inplay') and coalesce(s.last_ended, '-infinity')>now()-interval '4 minutes' then 'inplay' else 'ended' end);
update predict_private.wc27_poll set last_ended=case when e='ended' then now() else last_ended end,last_endpoint=e,retry_endpoint=null,lease=gen_random_uuid(),last_call=clock_timestamp(),calls=calls+1,last_schedule=case when e='upcoming' then now() else last_schedule end where id returning * into s;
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
 h:=null;a:=null;
 if x->>'ss' ~ '^[0-9]{1,2}-[0-9]{1,2}$' then
 h:=split_part(x->>'ss','-',case when homefirst then 1 else 2 end)::int;
 a:=split_part(x->>'ss','-',case when homefirst then 2 else 1 end)::int;end if;
 if m.status<>'live' or (h is not null and (h,a) is distinct from (m.api_live_home,m.api_live_away)) then applied:=applied+1;end if;
 update predict_private.wc27_api_pairs set event_id=x->>'id' where copy=pid and event_id is null;
 update public.matches set status='live',predictions_enabled=false,prediction_window_closed=true,api_live_home=coalesce(h,api_live_home),api_live_away=coalesce(a,api_live_away),api_seen=clock_timestamp() where id=pid;
 elsif p_endpoint='ended' then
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
CREATE OR REPLACE FUNCTION public.admin_predict_api_status(p_id uuid, p_retry boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s predict_private.wc27_poll; n timestamptz; noon timestamptz; live_due timestamptz; running boolean;
begin perform predict_private.ko_admin();if not exists(select from predict_private.wc27_api_layout where tournament_id=p_id) then raise exception 'Geen API-toernooi';end if;
select * into strict s from predict_private.wc27_poll where id for update;
select exists(select from public.tournaments where id=p_id and status in('published','active','draft') and ends_at+interval '1 day'>now()) and not exists(select from public.matches m join public.tournament_rounds r on r.id=m.round_id where m.tournament_id=p_id and r.round_order=7 and m.status='finished') and exists(select from cron.job where jobname='predict-wc27-betsapi' and active) into running;
if p_retry and s.last_error is not null and running and s.lease is null then update predict_private.wc27_poll set retry_endpoint=coalesce(last_endpoint,'ended'),next_try=null where id returning * into s;end if;
noon:=(((now() at time zone 'Europe/Amsterdam')::date + case when (s.last_schedule at time zone 'Europe/Amsterdam')::date=(now() at time zone 'Europe/Amsterdam')::date then 1 else 0 end)+time '12:00') at time zone 'Europe/Amsterdam';
select min(scheduled_start-interval '20 minutes') into live_due from public.matches where tournament_id=p_id and status in('scheduled','live') and scheduled_start>=now()-interval '6 hours';
n:=greatest(now(),s.next_try,s.last_call+case when exists(select from public.matches m join predict_private.wc27_api_pairs p on p.copy=m.id where m.status='live' and m.api_seen>now()-interval '2 minutes') then interval '15 seconds' else interval '60 seconds' end,case when s.retry_endpoint is null and s.last_call is not null then least(noon,live_due,s.last_call+interval '4 hours') end);
return jsonb_build_object('ok',s.last_ok,'changed',s.last_changed,'failed',s.last_error is not null,'retry',s.retry_endpoint is not null,'next',case when running then n end);end$function$
;
CREATE OR REPLACE FUNCTION public.admin_record_match_result(p_match_id uuid, p_home_score integer, p_away_score integer)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_admin_id UUID := auth.uid();
    v_match public.matches%ROWTYPE;
    v_recorded_at TIMESTAMPTZ;
begin
perform predict_private.ko_admin();if exists(select from public.matches m join predict_private.wc27_api_layout a on a.tournament_id=m.tournament_id where m.id=p_match_id) then raise exception 'BETS.API beheert deze uitslag';end if;

    IF v_admin_id IS NULL OR NOT EXISTS (
        SELECT 1
        FROM public.user_roles
        WHERE user_id = v_admin_id
          AND role IN ('admin', 'super_admin')
    ) THEN
        RAISE EXCEPTION 'Geen beheerdersrechten'
            USING ERRCODE = '42501';
    END IF;

    SELECT *
    INTO v_match
    FROM public.matches
    WHERE id = p_match_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Wedstrijd niet gevonden';
    END IF;

    v_recorded_at := clock_timestamp();

    IF p_home_score IS NULL
       OR p_away_score IS NULL
       OR p_home_score NOT BETWEEN 0 AND 99
       OR p_away_score NOT BETWEEN 0 AND 99
    THEN
        RAISE EXCEPTION 'Ongeldige uitslag';
    END IF;

    IF v_match.status NOT IN ('scheduled', 'live')
       OR v_match.home_score IS NOT NULL
       OR v_match.away_score IS NOT NULL
    THEN
        RAISE EXCEPTION
            'Wedstrijd is niet beschikbaar voor eerste uitslagregistratie';
    END IF;

    -- Een wedstrijd kan eerder dan gepland begonnen zijn.
    -- In dat geval is de geregistreerde werkelijke
    -- start voldoende om uitslagregistratie toe te staan.
    IF NOT (
        (
            v_match.status = 'live'
            AND v_match.actual_start IS NOT NULL
            AND v_match.actual_start <= v_recorded_at
        )
        OR (
            v_match.scheduled_start IS NOT NULL
            AND v_match.scheduled_start <= v_recorded_at
        )
    ) THEN
        RAISE EXCEPTION
            'De wedstrijdstart is nog niet vastgesteld of ligt in de toekomst';
    END IF;

    IF v_match.round_id IS NULL OR NOT EXISTS (
        SELECT 1
        FROM public.tournament_rounds r
        WHERE r.id = v_match.round_id
          AND r.tournament_id = v_match.tournament_id
    ) THEN
        RAISE EXCEPTION 'Geldige wedstrijdronde ontbreekt';
    END IF;

    IF v_match.score_unit IN ('legs', 'sets') THEN
        IF v_match.first_to IS NULL
           OR v_match.first_to NOT BETWEEN 1 AND 99
        THEN
            RAISE EXCEPTION 'Wedstrijdformaat ontbreekt';
        END IF;

        IF NOT (
            (
                p_home_score = v_match.first_to
                AND p_away_score < v_match.first_to
            )
            OR (
                p_away_score = v_match.first_to
                AND p_home_score < v_match.first_to
            )
        ) THEN
            RAISE EXCEPTION
                'Uitslag past niet bij het wedstrijdformaat';
        END IF;

    ELSIF v_match.score_unit = 'goals' THEN
        IF v_match.first_to IS NOT NULL THEN
            RAISE EXCEPTION 'Ongeldig voetbalformaat';
        END IF;
    ELSE
        RAISE EXCEPTION 'Onbekend wedstrijdformaat';
    END IF;

    UPDATE public.matches
    SET home_score = p_home_score,
        away_score = p_away_score,
        status = 'finished',
        predictions_enabled = false,
        updated_at = now()
    WHERE id = p_match_id;

    INSERT INTO public.match_audit_log (
        match_id,
        changed_by,
        action,
        old_values,
        new_values
    )
    VALUES (
        p_match_id,
        v_admin_id,
        'manual_result_entry',
        jsonb_build_object(
            'status', v_match.status,
            'home_score', v_match.home_score,
            'away_score', v_match.away_score,
            'actual_start', v_match.actual_start,
            'predictions_enabled',
                v_match.predictions_enabled
        ),
        jsonb_build_object(
            'status', 'finished',
            'home_score', p_home_score,
            'away_score', p_away_score,
            'result_source', 'manual_admin',
            'recorded_at', v_recorded_at,
            'predictions_enabled', false
        )
    );

    RETURN true;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.admin_record_source_result(p_match uuid, p_home integer, p_away integer)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$begin
perform predict_private.ko_admin();if exists(select from public.matches m join predict_private.wc27_api_layout a on a.tournament_id=m.tournament_id where m.id=p_match) then raise exception 'BETS.API beheert deze uitslag';end if;
 perform predict_private.ko_admin();return predict_private.record_source_result(p_match,p_home,p_away);end $function$
;
CREATE OR REPLACE FUNCTION predict_private.admin_match_rows(p_tournament uuid, p_pending boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform predict_private.ko_admin();
 return (select coalesce(jsonb_agg(jsonb_build_object('match_id',m.id,'tournament_id',t.id,'tournament_name',t.name,'round_id',r.id,'round_name',r.name,
  'home_name',m.home_name,'away_name',m.away_name,'scheduled_start',m.scheduled_start,'actual_start',m.actual_start,'match_status',m.status,
  'score_unit',m.score_unit,'first_to',m.first_to,'start_time_confirmed',m.start_time_confirmed,'predictions_enabled',m.predictions_enabled,
  'needs_review',m.needs_review,'review_reason',m.review_reason,'home_score',m.home_score,'away_score',m.away_score,
  'data_source',m.data_source,'source_locked',exists(select 1 from predict_private.mastercaller_sources s where s.tournament_id=t.id),'source_start',t.starts_at,'tournament_status',t.status,'round_order',r.round_order,'home_slot',n.home_slot,'away_slot',n.away_slot)
  order by coalesce(m.actual_start,m.scheduled_start),m.id),'[]') from public.matches m join public.tournaments t on t.id=m.tournament_id
  left join public.tournament_rounds r on r.id=m.round_id left join predict_private.knockout_nodes n on n.match_id=m.id where t.results_archived_at is null and (p_tournament is not null and t.id=p_tournament or p_tournament is null and p_pending)
  and (not p_pending or t.status in('published','active','completed') and m.status in('scheduled','live') and m.home_score is null and m.away_score is null and predict_private.pending_result(m)));
end $function$
;
do $$declare j cron.job;begin select * into strict j from cron.job where jobname='predict-wc27-betsapi';
perform cron.alter_job(j.jobid,schedule:='15 seconds',command:=j.command||' and exists(select from predict_private.wc27_poll s where s.last_call is null or s.last_call<=now()-case when exists(select from public.matches m join predict_private.wc27_api_pairs p on p.copy=m.id where m.status=''live'' and m.api_seen>now()-interval ''2 minutes'') then interval ''13 seconds'' else interval ''57 seconds'' end)');end$$;