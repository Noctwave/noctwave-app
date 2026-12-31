-- Run against an isolated migrated test database only.
begin;
do $$
begin
  if exists (select from community.accounts) then
    raise exception 'Requires an empty, isolated test database';
  end if;
end $$;
insert into community.accounts(id) values ('00000000-0000-4000-8000-000000000001');
insert into community.profiles(account_id,nick)
values ('00000000-0000-4000-8000-000000000001','Test_Moon');
insert into community.rhythms(id,author_id,request_id,title,status,published_at,duration_ms,tracks,preview)
select gen_random_uuid(),'00000000-0000-4000-8000-000000000001',gen_random_uuid(),
       'Example ' || n, case when n=22 then 'hidden' when n=23 then 'pending' else 'published' end,
       now(),1000,1,array[20,40,0]::smallint[]
from generate_series(1,23) n;
insert into community.payloads(rhythm_id,version,body)
select id,1,decode('000000149001002858020000','hex') from community.rhythms
where author_id = '00000000-0000-4000-8000-000000000001';
select set_config('test.hidden',(select id::text from community.rhythms where status='hidden'),true);
do $$
declare
  bad text;
  bars smallint[];
begin
  -- The second track continues after the first stops at 500 ms.
  bars := community.preview_v1(decode('0000006400000128f4010000f4010100','hex'),1000,2);
  if bars <> array_fill(100::smallint,array[24]) || array_fill(40::smallint,array[24]) then
    raise exception 'two-track preview boundary';
  end if;
  foreach bad in array array[
    '00000065e8030000', '00000128e8030000', '000000146300002885030000',
    '00000014e8030028', '00000014e7030000', '000000', ''
  ] loop
    begin
      perform community.preview_v1(decode(bad,'hex'),1000,1);
      raise exception 'bad payload accepted';
    exception when check_violation then null;
    end;
  end loop;
  begin
    perform community.preview_v1(decode('00000014e8030000','hex'),1000,2);
    raise exception 'missing second track';
  exception when check_violation then null;
  end;
  begin
    update community.rhythms set tracks=2;
    raise exception 'changed envelope';
  exception when check_violation then null;
  end;
  begin
    update community.payloads set body=decode('00000014e8030000','hex');
    raise exception 'changed body';
  exception when check_violation then null;
  end;
  update community.rhythms set title = 'Edited' where status = 'pending';
end $$;
set local role anon;
do $$
declare last_row record;
begin
  begin
    perform 1 from community.identities;
    raise exception 'anonymous identity lookup succeeded';
  exception when insufficient_privilege then null;
  end;
  if (select count(*) from public.community_feed()) <> 20 then raise exception 'page length'; end if;
  select * into last_row from public.community_feed() offset 19;
  if cardinality(last_row.preview) <> 48 or last_row.preview[1] <> 20 or last_row.preview[48] <> 40
    then raise exception 'client-supplied preview'; end if;
  if (select count(*) from public.community_feed(last_row.published_at,last_row.id)) <> 1
    then raise exception 'pagination or moderation failed'; end if;
  if exists (select from public.community_rhythm(current_setting('test.hidden')::uuid))
    then raise exception 'hidden download'; end if;
  if (select octet_length(decode(body_base64,'base64')) from public.community_rhythm(last_row.id))
     is distinct from 12 then raise exception 'payload mismatch'; end if;
end $$;
reset role;
update community.accounts set blocked=true where id = '00000000-0000-4000-8000-000000000001';
set local role authenticated;
do $$
begin
  if exists(select from public.community_feed()) then raise exception 'blocked author'; end if;
  begin
    delete from community.rhythms where false;
    raise exception 'direct write succeeded';
  exception when insufficient_privilege then null;
  end;
end $$;
rollback;
