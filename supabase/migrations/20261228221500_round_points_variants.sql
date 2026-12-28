create table predict_private.round_points_variants (
 tournament_id uuid not null references public.tournaments(id) on delete cascade,
 slot integer not null check(slot between 1 and 5), name text not null check(length(name) between 1 and 48),
 rules jsonb not null, revision uuid not null default gen_random_uuid(), primary key(tournament_id,slot)
);
revoke all on predict_private.round_points_variants from public,anon,authenticated;
create function public.admin_round_points_variants(p_tournament uuid,p_action text default 'list',p_slot integer default null,p_name text default null,p_rules jsonb default null,p_revision uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare rev uuid; n int;
begin
 perform predict_private.ko_admin();
 if p_action in ('save','delete') then
 perform 1 from public.tournaments where id=p_tournament for update;
 if not found or p_slot is null or p_slot not between 1 and 5 then raise exception 'Ongeldige variant of toernooi';end if;
 select revision into rev from predict_private.round_points_variants where tournament_id=p_tournament and slot=p_slot;
 if rev is distinct from p_revision then raise exception 'Variant is intussen gewijzigd. Heropen het toernooi.';end if;
 if p_action='delete' then delete from predict_private.round_points_variants where tournament_id=p_tournament and slot=p_slot;
 else
 if length(trim(coalesce(p_name,''))) not between 1 and 48 then raise exception 'Geef de variant een naam van maximaal 48 tekens.';end if;
 select count(*) into n from public.tournament_rounds where tournament_id=p_tournament;
 if jsonb_typeof(p_rules) is distinct from 'array' or n=0 then raise exception 'Ongeldige rondepunten';end if;
 if jsonb_array_length(p_rules)<>n or (select count(distinct x->>'id') from jsonb_array_elements(p_rules)x)<>n or exists(select from jsonb_array_elements(p_rules)x where not exists(select from public.tournament_rounds r where r.tournament_id=p_tournament and r.id::text=x->>'id') or coalesce(x->>'winner_points','')!~'^(1000|[0-9]{1,3})$' or coalesce(x->>'exact_points','')!~'^(1000|[0-9]{1,3})$') then raise exception 'Vul voor elke ronde hele punten van 0 tot 1000 in.';end if;
 insert into predict_private.round_points_variants(tournament_id,slot,name,rules) values(p_tournament,p_slot,trim(p_name),p_rules) on conflict(tournament_id,slot) do update set name=excluded.name,rules=excluded.rules,revision=gen_random_uuid();
 end if;
 elsif p_action is distinct from 'list' then raise exception 'Onbekende actie';end if;
 return (select coalesce(jsonb_agg(jsonb_build_object('slot',slot,'name',name,'rules',rules,'revision',revision) order by slot),'[]') from predict_private.round_points_variants where tournament_id=p_tournament);
end $fn$;
revoke all on function public.admin_round_points_variants(uuid,text,int,text,jsonb,uuid) from public,anon;
grant execute on function public.admin_round_points_variants(uuid,text,int,text,jsonb,uuid) to authenticated;