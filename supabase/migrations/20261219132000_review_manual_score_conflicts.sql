alter table predict_private.mastercaller_manual_results add column conflict_acknowledged boolean not null default false;
create function predict_private.reset_conflict_ack() returns trigger language plpgsql set search_path='' as $$
begin
 if row(old.home_score,old.away_score,old.source_home_score,old.source_away_score,old.recorded_at) is distinct from row(new.home_score,new.away_score,new.source_home_score,new.source_away_score,new.recorded_at) then new.conflict_acknowledged:=false; end if;
 if new.conflict_acknowledged then new.conflict:=false; end if;
 return new;
end $$;
create trigger review_conflict before update on predict_private.mastercaller_manual_results for each row execute function predict_private.reset_conflict_ack();
create function public.admin_score_conflicts() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 perform predict_private.ko_admin();
 return (select coalesce(jsonb_agg(jsonb_build_object('id',r.match_id,'tournament',t.name,'home',m.home_name,'away',m.away_name,'manual',array[r.home_score,r.away_score],'source',array[r.source_home_score,r.source_away_score],'actor',coalesce(nullif(p.display_name,''),p.username),'at',r.recorded_at,'checked',r.source_checked_at) order by r.recorded_at),'[]') from predict_private.mastercaller_manual_results r join public.matches m on m.id=r.match_id join public.tournaments t on t.id=m.tournament_id left join public.profiles p on p.id=r.recorded_by where r.conflict and t.status in ('published','active','completed'));
end $$;
create function public.admin_resolve_score_conflict(p_match uuid,p_manual integer[],p_source integer[],p_at timestamptz,p_keep boolean) returns boolean language plpgsql security definer set search_path='' as $$
declare actor uuid:=predict_private.ko_admin(); r predict_private.mastercaller_manual_results%rowtype;
begin
 perform 1 from public.tournaments t join public.matches m on m.tournament_id=t.id where m.id=p_match for update of t;
 select * into r from predict_private.mastercaller_manual_results where match_id=p_match for update;
 if not found or not r.conflict or p_keep is null or array[r.home_score,r.away_score] is distinct from p_manual or array[r.source_home_score,r.source_away_score] is distinct from p_source or r.recorded_at is distinct from p_at then raise exception 'Deze melding is gewijzigd of al afgehandeld. Open het overzicht opnieuw.'; end if;
 if p_keep then update predict_private.mastercaller_manual_results set conflict_acknowledged=true where match_id=p_match;
 else perform predict_private.record_source_result(p_match,r.source_home_score,r.source_away_score); end if;
 insert into public.match_audit_log(match_id,changed_by,action,old_values,new_values) values(p_match,actor,case when p_keep then 'keep_manual_score' else 'accept_source_score' end,jsonb_build_object('manual',p_manual,'source',p_source),jsonb_build_object('score',case when p_keep then p_manual else p_source end));
 return true;
end $$;
revoke all on function public.admin_score_conflicts(),public.admin_resolve_score_conflict(uuid,integer[],integer[],timestamptz,boolean) from public,anon;
grant execute on function public.admin_score_conflicts(),public.admin_resolve_score_conflict(uuid,integer[],integer[],timestamptz,boolean) to authenticated;