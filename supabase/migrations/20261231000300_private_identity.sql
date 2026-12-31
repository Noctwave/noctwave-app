-- Internal operation for the server-side login completion transaction.
-- A lookup never registers a user. A nickname is supplied only on sign-up.
create function community.resolve_identity_v1(mac bytea, signup_nick text default null)
returns uuid language plpgsql security invoker set search_path = '' as $$
declare
  account uuid;
  suspended boolean;
begin
  if mac is null or octet_length(mac) <> 32 then
    raise invalid_parameter_value using message = 'Invalid identity';
  end if;
  -- Serialize simultaneous first logins before allocating an account.
  perform pg_advisory_xact_lock(hashtextextended(encode(mac,'hex'), 1));
  select a.id, a.blocked into account, suspended
    from community.identities i join community.accounts a on a.id = i.account_id
    where i.key_version = 1 and i.subject_mac = mac
    for update of a;
  if suspended then
    raise insufficient_privilege using message = 'Access denied';
  end if;
  if account is not null or signup_nick is null then
    return account;
  end if;
  if signup_nick !~ '^[A-Za-z0-9_]{3,24}$' or
     lower(signup_nick) in ('noctwave','noctwavebot','admin','administrator','moderator','support','system') then
    raise invalid_parameter_value using message = 'Invalid nickname';
  end if;
  insert into community.accounts default values returning id into account;
  insert into community.identities(account_id,key_version,subject_mac) values(account,1,mac);
  insert into community.profiles(account_id,nick) values(account,signup_nick);
  return account;
end $$;
revoke all on function community.resolve_identity_v1(bytea,text) from public, anon, authenticated;
