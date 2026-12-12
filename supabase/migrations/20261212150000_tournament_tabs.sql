alter table public.tournaments add column hidden_tabs text[] not null default '{}';
create function public.admin_tournament_tabs(p_id uuid, p_hidden text[] default null)
returns text[] language plpgsql security definer set search_path='' as $$
declare tabs text[];
begin
 perform predict_private.ko_admin();
 if p_hidden is not null then
   if array_position(p_hidden,null) is not null or not p_hidden <@ array['predictions','results','schema','champion','ranking','pools','rules'] then
     raise exception 'Onbekend tabblad.';
   end if;
   update public.tournaments set hidden_tabs=p_hidden where id=p_id returning hidden_tabs into strict tabs;
 else
   select hidden_tabs into strict tabs from public.tournaments where id=p_id;
 end if;
 return tabs;
end $$;
revoke all on function public.admin_tournament_tabs(uuid,text[]) from public,anon;
grant execute on function public.admin_tournament_tabs(uuid,text[]) to authenticated;
