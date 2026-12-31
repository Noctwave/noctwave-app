create table community.login_tickets (
  code_hash text primary key check(code_hash ~ '^[0-9a-f]{64}$'),
  challenge text not null check(challenge ~ '^[0-9a-f]{64}$'),
  subject_mac bytea not null check(octet_length(subject_mac)=32),
  expires_at timestamptz not null default now()+interval '3 minutes'
);
create table community.sessions (
  token_hash text primary key check(token_hash ~ '^[0-9a-f]{64}$'),
  account_id uuid not null references community.accounts on delete cascade,
  expires_at timestamptz not null default now()+interval '7 days'
);
create index on community.sessions(expires_at);
create index on community.login_tickets(expires_at);
alter table community.login_tickets enable row level security;
alter table community.sessions enable row level security;
revoke all on community.login_tickets, community.sessions from public,anon,authenticated;
alter table community.rhythms add column created_at timestamptz not null default now();
create index on community.rhythms(author_id, created_at desc);

-- Only the Edge function can submit hashes and trusted login results.
create function public.community_action(op text, args jsonb, token_hash text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  person uuid;
  mac bytea;
  rid uuid;
  request_id uuid;
  title text;
  nick text;
  vote int;
  result jsonb;
begin
  if op = 'ticket' then
    delete from community.login_tickets where expires_at <= now();
    delete from community.sessions where expires_at <= now();
    mac := decode(args->>'mac','hex');
    perform pg_advisory_xact_lock(hashtextextended(encode(mac,'hex'),2));
    if (select count(*) from community.login_tickets where subject_mac=mac) >= 8 then
      return '{"error":"limit"}';
    end if;
    insert into community.login_tickets(code_hash,challenge,subject_mac)
      values(args->>'code_hash',args->>'challenge',mac);
    return '{"ok":true}';
  end if;
  if op = 'finish' then
    select t.subject_mac into mac from community.login_tickets t
     where t.code_hash=args->>'code_hash' and t.challenge=args->>'challenge'
       and t.expires_at > clock_timestamp() for update;
    if mac is null then return '{"error":"expired"}'; end if;
    begin
      person := community.resolve_identity_v1(mac,args->>'nick');
    exception
      when unique_violation then return '{"error":"taken"}';
      when invalid_parameter_value then return '{"error":"nickname"}';
      when insufficient_privilege then return '{"error":"blocked"}';
    end;
    if person is null then return '{"signup":true}'; end if;
    delete from community.login_tickets where code_hash=args->>'code_hash';
    insert into community.sessions(token_hash,account_id) values($3,person);
    select jsonb_build_object('nick',p.nick,'author',p.public_id)
      into result from community.profiles p where p.account_id=person;
    return result;
  end if;
  select a.id into person from community.sessions s
    join community.accounts a on a.id=s.account_id
    where s.token_hash=$3 and s.expires_at>now() and not a.blocked
    for update of a,s;
  if person is null then return '{"error":"expired"}'; end if;
  if op='logout' then
    delete from community.sessions s where s.token_hash=$3;
    return '{"ok":true}';
  elsif op='delete_account' then
    delete from community.login_tickets t using community.identities i
     where i.account_id=person and t.subject_mac=i.subject_mac;
    delete from community.accounts where id=person;
    return '{"ok":true}';
  elsif op='rename' then
    nick := args->>'nick';
    if nick is null or nick !~ '^[A-Za-z0-9_]{3,24}$' or
       lower(nick) in ('noctwave','noctwavebot','admin','administrator','moderator','support','system') then
      return '{"error":"nickname"}';
    end if;
    begin
      update community.profiles p set nick=args->>'nick', revision=revision+1 where p.account_id=person;
    exception when unique_violation then return '{"error":"taken"}';
    end;
    return jsonb_build_object('nick',nick);
  elsif op='mine' then
    select coalesce(jsonb_agg(to_jsonb(items)), '[]') into result from (
      select r.id,r.title,r.status from community.rhythms r
       where r.author_id=person order by r.created_at desc limit 50
    ) items;
    return jsonb_build_object('items',result);
  elsif op='votes' then
    select coalesce(jsonb_object_agg(v.rhythm_id,v.value),'{}') into result
      from community.votes v join community.visible r on r.id=v.rhythm_id
      where v.voter_id=person and v.rhythm_id in
        (select value::uuid from jsonb_array_elements_text(args->'ids') limit 20);
    return jsonb_build_object('votes',result);
  elsif op='publish' then
    title := btrim(args->>'title');
    request_id := (args->>'request_id')::uuid;
    if title is null or char_length(title) not between 1 and 60 or
      title ~ '[[:cntrl:]]' or title ~ U&'[\202A-\202E\2066-\2069]' or
      length(args->>'body') > 64000 then return '{"error":"invalid"}'; end if;
    select r.id into rid from community.rhythms r where r.author_id=person
      and r.request_id=(args->>'request_id')::uuid;
    if rid is null then
      if (select count(*) from community.rhythms r where r.author_id=person
        and r.created_at>now()-interval '1 day') >= 10 then return '{"error":"limit"}'; end if;
      insert into community.rhythms(author_id,request_id,title,duration_ms,tracks)
        values(person,request_id,title,(args->>'duration_ms')::int,(args->>'tracks')::smallint)
        returning id into rid;
      insert into community.payloads(rhythm_id,version,body)
        values(rid,(args->>'version')::smallint,decode(args->>'body','base64'));
    end if;
    return jsonb_build_object('id',rid);
  end if;
  rid := (args->>'id')::uuid;
  if op='withdraw' then
    update community.rhythms set status='hidden' where id=rid and author_id=person;
    if not found then return '{"error":"missing"}'; end if;
    return '{"ok":true}';
  end if;
  perform 1 from community.rhythms r join community.visible v on v.id=r.id
    where r.id=rid and r.author_id<>person for update of r;
  if not found then return '{"error":"missing"}'; end if;
  if op='vote' then
    vote := (args->>'value')::int;
    if vote=0 then
      delete from community.votes where voter_id=person and rhythm_id=rid;
    else
      insert into community.votes(rhythm_id,voter_id,value) values(rid,person,vote)
        on conflict (rhythm_id,voter_id) do update set value=excluded.value;
    end if;
    return (select jsonb_build_object('likes',count(*) filter(where value=1),
      'dislikes',count(*) filter(where value=-1),'vote',vote) from community.votes where rhythm_id=rid);
  elsif op='report' then
    if (select count(*) from community.reports where reporter_id=person
      and created_at>now()-interval '1 day')>=20 then return '{"error":"limit"}'; end if;
    insert into community.reports(rhythm_id,reporter_id,reason)
      values(rid,person,args->>'reason') on conflict do nothing;
    return '{"ok":true}';
  end if;
  return '{"error":"invalid"}';
exception when check_violation or not_null_violation or data_exception then
  return '{"error":"invalid"}';
end $$;
revoke all on function public.community_action(text,jsonb,text) from public,anon,authenticated;
grant execute on function public.community_action(text,jsonb,text) to service_role;
