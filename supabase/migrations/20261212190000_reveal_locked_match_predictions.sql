CREATE OR REPLACE FUNCTION predict_private.pool_prediction_comparison(p_pool uuid, p_member uuid, p_round uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare tid uuid;result jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.pool_members where pool_id=p_pool and user_id=auth.uid()) or not exists(select 1 from public.pool_members where pool_id=p_pool and user_id=p_member) then raise exception 'Alleen leden van dezelfde poule kunnen vergelijken' using errcode='42501';end if;
 select tournament_id into tid from public.pools where id=p_pool;
 if p_round is not null and not exists(select 1 from public.tournament_rounds where id=p_round and tournament_id=tid) then raise exception 'Ronde hoort niet bij deze poule';end if;
 with scores as(
 select m.id,m.round_id,r.round_order,r.name as round_name,m.home_name,m.away_name,m.scheduled_start,m.home_score,m.away_score,m.status,
 mine.home_score as my_home,mine.away_score as my_away,theirs.home_score as their_home,theirs.away_score as their_away,
 case when m.status='finished' then case when mine.id is null then 0 when ts.scoring_mode='additive' then (case when sign(mine.home_score-mine.away_score)=sign(m.home_score-m.away_score) then rs.winner_points else 0 end)+(case when mine.home_score=m.home_score and mine.away_score=m.away_score then rs.exact_score_points else 0 end) when mine.home_score=m.home_score and mine.away_score=m.away_score then rs.exact_score_points when sign(mine.home_score-mine.away_score)=sign(m.home_score-m.away_score) then rs.winner_points else 0 end end as my_points,
 case when m.status='finished' then case when theirs.id is null then 0 when ts.scoring_mode='additive' then (case when sign(theirs.home_score-theirs.away_score)=sign(m.home_score-m.away_score) then rs.winner_points else 0 end)+(case when theirs.home_score=m.home_score and theirs.away_score=m.away_score then rs.exact_score_points else 0 end) when theirs.home_score=m.home_score and theirs.away_score=m.away_score then rs.exact_score_points when sign(theirs.home_score-theirs.away_score)=sign(m.home_score-m.away_score) then rs.winner_points else 0 end end as their_points
 from public.matches m join public.tournament_rounds r on r.id=m.round_id and r.tournament_id=tid
 left join public.match_predictions mine on mine.match_id=m.id and mine.user_id=auth.uid()
 left join public.match_predictions theirs on theirs.match_id=m.id and theirs.user_id=p_member
 left join public.round_scoring rs on rs.tournament_id=tid and rs.round_id=r.id left join public.tournament_scoring ts on ts.tournament_id=tid
 where m.tournament_id=tid and (p_round is null or m.round_id=p_round) and m.status in ('scheduled','live','finished')
 and (m.predictions_enabled is false or m.scheduled_start<=clock_timestamp() or m.actual_start<=clock_timestamp())
 and not exists(select 1 from predict_private.knockout_nodes n where n.match_id=m.id and n.is_bye)
 ) select coalesce(jsonb_agg(to_jsonb(s) order by s.round_order,s.scheduled_start,s.id),'[]') into result from scores s;
 return result;
end $function$;

CREATE OR REPLACE FUNCTION predict_private.tournament_prediction_comparison(p_tournament uuid, p_member uuid, p_round uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare tid uuid:=p_tournament;result jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.tournaments where id=tid and status in('published','active','completed','archived')) or
   (not exists(select 1 from public.tournament_entries where tournament_id=tid and user_id=auth.uid()) and not exists(select 1 from public.user_roles where user_id=auth.uid() and role in('admin','super_admin'))) or
   not exists(select 1 from public.tournament_entries where tournament_id=tid and user_id=p_member)
 then raise exception 'Alleen deelnemers van hetzelfde toernooi kunnen vergelijken' using errcode='42501';end if;
 if p_round is not null and not exists(select 1 from public.tournament_rounds where id=p_round and tournament_id=tid) then raise exception 'Ronde hoort niet bij dit toernooi';end if;
 with scores as(
 select m.id,m.round_id,r.round_order,r.name as round_name,m.home_name,m.away_name,m.scheduled_start,m.home_score,m.away_score,m.status,
 mine.home_score as my_home,mine.away_score as my_away,theirs.home_score as their_home,theirs.away_score as their_away,
 case when m.status='finished' then case when mine.id is null then 0 when ts.scoring_mode='additive' then (case when sign(mine.home_score-mine.away_score)=sign(m.home_score-m.away_score) then rs.winner_points else 0 end)+(case when mine.home_score=m.home_score and mine.away_score=m.away_score then rs.exact_score_points else 0 end) when mine.home_score=m.home_score and mine.away_score=m.away_score then rs.exact_score_points when sign(mine.home_score-mine.away_score)=sign(m.home_score-m.away_score) then rs.winner_points else 0 end end as my_points,
 case when m.status='finished' then case when theirs.id is null then 0 when ts.scoring_mode='additive' then (case when sign(theirs.home_score-theirs.away_score)=sign(m.home_score-m.away_score) then rs.winner_points else 0 end)+(case when theirs.home_score=m.home_score and theirs.away_score=m.away_score then rs.exact_score_points else 0 end) when theirs.home_score=m.home_score and theirs.away_score=m.away_score then rs.exact_score_points when sign(theirs.home_score-theirs.away_score)=sign(m.home_score-m.away_score) then rs.winner_points else 0 end end as their_points
 from public.matches m join public.tournament_rounds r on r.id=m.round_id and r.tournament_id=tid
 left join public.match_predictions mine on mine.match_id=m.id and mine.user_id=auth.uid()
 left join public.match_predictions theirs on theirs.match_id=m.id and theirs.user_id=p_member
 left join public.round_scoring rs on rs.tournament_id=tid and rs.round_id=r.id left join public.tournament_scoring ts on ts.tournament_id=tid
 where m.tournament_id=tid and (p_round is null or m.round_id=p_round) and m.status in ('scheduled','live','finished')
 and (m.predictions_enabled is false or m.scheduled_start<=clock_timestamp() or m.actual_start<=clock_timestamp())
 and not exists(select 1 from predict_private.knockout_nodes n where n.match_id=m.id and n.is_bye)
 ) select coalesce(jsonb_agg(to_jsonb(s) order by s.round_order,s.scheduled_start,s.id),'[]') into result from scores s;
 return result;
end $function$;

CREATE OR REPLACE FUNCTION predict_private.match_pool_comparison(p_match uuid, p_pool uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m public.matches%rowtype;members jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.pool_members where pool_id=p_pool and user_id=auth.uid()) then raise exception 'Alleen leden van deze poule kunnen vergelijken' using errcode='42501';end if;
 select mat.* into m from public.matches mat join public.pools p on p.tournament_id=mat.tournament_id join public.tournaments t on t.id=mat.tournament_id where mat.id=p_match and p.id=p_pool and t.status in('published','active','completed','archived');
 if not found or exists(select 1 from predict_private.knockout_nodes where match_id=p_match and is_bye) then raise exception 'Wedstrijd hoort niet bij deze poule' using errcode='42501';end if;
 if m.status not in('scheduled','live','finished') or not coalesce(m.predictions_enabled is false or m.scheduled_start<=clock_timestamp() or m.actual_start<=clock_timestamp(),false) then return jsonb_build_object('visible',false,'members','[]'::jsonb);end if;
 with scores as(
 select pm.user_id,coalesce(nullif(pr.display_name,''),pr.username,'Speler') as display_name,mp.home_score as predicted_home,mp.away_score as predicted_away,
 case when m.status='finished' and m.home_score is not null and m.away_score is not null then
 case when mp.id is null then 0 when ts.scoring_mode='additive' then
 (case when sign(mp.home_score-mp.away_score)=sign(m.home_score-m.away_score) then rs.winner_points else 0 end)+
 (case when mp.home_score=m.home_score and mp.away_score=m.away_score then rs.exact_score_points else 0 end)
 when mp.home_score=m.home_score and mp.away_score=m.away_score then rs.exact_score_points
 when sign(mp.home_score-mp.away_score)=sign(m.home_score-m.away_score) then rs.winner_points else 0 end end as points
 from public.pool_members pm left join public.profiles pr on pr.id=pm.user_id
 left join public.match_predictions mp on mp.user_id=pm.user_id and mp.match_id=m.id
 left join public.tournament_scoring ts on ts.tournament_id=m.tournament_id
 left join public.round_scoring rs on rs.tournament_id=m.tournament_id and rs.round_id=m.round_id
 where pm.pool_id=p_pool
 ) select coalesce(jsonb_agg(to_jsonb(s) order by s.points desc nulls last,s.display_name,s.user_id),'[]') into members from scores s;
 return jsonb_build_object('visible',true,'members',members);
end $function$;

CREATE OR REPLACE FUNCTION predict_private.match_admin_comparison(p_match uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m public.matches%rowtype;members jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.user_roles where user_id=auth.uid() and role in ('admin','super_admin')) then raise exception 'Alleen voor beheerders' using errcode='42501';end if;
 select mat.* into m from public.matches mat join public.tournaments t on t.id=mat.tournament_id where mat.id=p_match and t.status in('published','active','completed','archived');
 if not found or exists(select 1 from predict_private.knockout_nodes where match_id=p_match and is_bye) then raise exception 'Wedstrijd niet beschikbaar' using errcode='42501';end if;
 if m.status not in('scheduled','live','finished') or (m.status not in ('live','finished') and not coalesce(m.predictions_enabled is false or m.scheduled_start<=clock_timestamp() or m.actual_start<=clock_timestamp(),false)) then return jsonb_build_object('visible',false,'members','[]'::jsonb);end if;
 with scores as(
 select pm.user_id,coalesce(nullif(pr.display_name,''),pr.username,'Speler') as display_name,mp.home_score as predicted_home,mp.away_score as predicted_away,
 case when m.status='finished' and m.home_score is not null and m.away_score is not null then
 case when mp.id is null then 0 when ts.scoring_mode='additive' then
 (case when sign(mp.home_score-mp.away_score)=sign(m.home_score-m.away_score) then rs.winner_points else 0 end)+
 (case when mp.home_score=m.home_score and mp.away_score=m.away_score then rs.exact_score_points else 0 end)
 when mp.home_score=m.home_score and mp.away_score=m.away_score then rs.exact_score_points
 when sign(mp.home_score-mp.away_score)=sign(m.home_score-m.away_score) then rs.winner_points else 0 end end as points
 from public.tournament_entries pm left join public.profiles pr on pr.id=pm.user_id
 left join public.match_predictions mp on mp.user_id=pm.user_id and mp.match_id=m.id
 left join public.tournament_scoring ts on ts.tournament_id=m.tournament_id
 left join public.round_scoring rs on rs.tournament_id=m.tournament_id and rs.round_id=m.round_id
 where pm.tournament_id=m.tournament_id
 ) select coalesce(jsonb_agg(to_jsonb(s) order by s.points desc nulls last,s.display_name,s.user_id),'[]') into members from scores s;
 return jsonb_build_object('visible',true,'members',members);
end $function$;
