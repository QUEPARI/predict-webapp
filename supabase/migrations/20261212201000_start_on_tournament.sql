alter table public.profiles add column open_running_tournament boolean not null default false;
create function public.save_my_account_settings(p_display_name text,p_theme text,p_open_running boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
 result := predict_private.update_my_profile(p_display_name,p_theme);
 update public.profiles set open_running_tournament=p_open_running where id=auth.uid();
 return result || jsonb_build_object('open_running_tournament',p_open_running);
end $$;
revoke all on function public.save_my_account_settings(text,text,boolean) from public,anon;
grant execute on function public.save_my_account_settings(text,text,boolean) to authenticated;
