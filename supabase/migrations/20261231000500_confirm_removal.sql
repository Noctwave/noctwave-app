-- Deletion needs both the current session and a fresh Telegram login for the same person.
alter function public.community_action(text,jsonb,text) set schema community;
revoke all on function community.community_action(text,jsonb,text) from service_role;

create function public.community_action(op text,args jsonb,token_hash text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if op = 'delete_account' then
    perform 1 from community.login_tickets t
      join community.identities i on i.subject_mac=t.subject_mac and i.key_version=1
      join community.sessions s on s.account_id=i.account_id
      where s.token_hash=$3 and s.expires_at>now() and t.expires_at>clock_timestamp()
        and t.code_hash=args->>'code_hash' and t.challenge=args->>'challenge'
      for update of t;
    if not found then return '{"error":"confirmation"}'; end if;
  end if;
  return community.community_action(op,args,$3);
end $$;
revoke all on function public.community_action(text,jsonb,text) from public,anon,authenticated;
grant execute on function public.community_action(text,jsonb,text) to service_role;
