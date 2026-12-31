-- No Telegram claims, local device identifiers or BLE commands in this schema.
create schema community;
revoke all on schema community from public, anon, authenticated;

create table community.accounts (
  id uuid primary key default gen_random_uuid(),
  blocked boolean not null default false
);
create table community.identities (
  account_id uuid primary key references community.accounts on delete cascade,
  key_version smallint not null check (key_version > 0),
  subject_mac bytea not null check (octet_length(subject_mac) = 32),
  unique (key_version, subject_mac)
);
create table community.profiles (
  account_id uuid primary key references community.accounts on delete cascade,
  public_id uuid not null unique default gen_random_uuid(),
  nick text not null check (nick ~ '^[A-Za-z0-9_]{3,24}$'),
  revision bigint not null default 1
);
create unique index profiles_nick on community.profiles (lower(nick));

create table community.rhythms (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references community.profiles on delete cascade,
  request_id uuid not null,
  unique (author_id, request_id),
  title text not null check (length(btrim(title)) > 0 and length(title) <= 60),
  status text not null default 'pending' check (status in ('pending','published','hidden')),
  published_at timestamptz,
  check (status <> 'published' or published_at is not null),
  duration_ms integer not null check (duration_ms between 1000 and 600000),
  tracks smallint not null check (tracks in (1,2)),
  preview smallint[] not null check (
    cardinality(preview) between 1 and 48 and array_ndims(preview) = 1
    and array_position(preview, null) is null and 0 <= all(preview) and 100 >= all(preview)
  )
);
create index rhythms_new on community.rhythms (published_at desc, id desc)
  where status = 'published';
-- Size guards only. A trusted publisher must validate events before publishing.
create table community.payloads (
  rhythm_id uuid primary key references community.rhythms on delete cascade,
  version smallint not null check (version = 1),
  body bytea not null check (octet_length(body) between 4 and 48000 and octet_length(body) % 4 = 0)
);
create table community.votes (
  rhythm_id uuid references community.rhythms on delete cascade,
  voter_id uuid references community.accounts on delete cascade,
  value smallint not null check (value in (-1, 1)),
  primary key (rhythm_id, voter_id)
);
create table community.reports (
  id uuid primary key default gen_random_uuid(),
  rhythm_id uuid not null references community.rhythms on delete cascade,
  reporter_id uuid not null references community.accounts on delete cascade,
  reason text not null check (reason in ('spam','unsafe','privacy','abuse','other')),
  created_at timestamptz not null default now(),
  closed_at timestamptz
);
create unique index reports_open on community.reports (rhythm_id,reporter_id)
  where closed_at is null;

alter table community.accounts enable row level security;
alter table community.identities enable row level security;
alter table community.profiles enable row level security;
alter table community.rhythms enable row level security;
alter table community.payloads enable row level security;
alter table community.votes enable row level security;
alter table community.reports enable row level security;
revoke all on all tables in schema community from public, anon, authenticated;

-- One visibility predicate for listings and downloads. No client table access.
create view community.visible as
  select r.id, r.title, r.published_at, r.duration_ms, r.tracks, r.preview,
         p.public_id as author, p.nick
  from community.rhythms r
  join community.profiles p on p.account_id = r.author_id
  join community.accounts a on a.id = r.author_id
  where not a.blocked and r.status = 'published' and r.published_at <= now()
    and exists (select 1 from community.payloads b where b.rhythm_id = r.id);
revoke all on community.visible from public, anon, authenticated;

create function public.community_feed(before_time timestamptz default null, before_id uuid default null)
returns table (id uuid, title text, published_at timestamptz, duration_ms integer,
  tracks smallint, preview smallint[], author uuid, nick text, likes bigint, dislikes bigint)
language sql stable security definer set search_path = '' as $$
  select r.id, r.title, r.published_at, r.duration_ms, r.tracks, r.preview, r.author, r.nick,
    (select count(*) from community.votes v where v.rhythm_id = r.id and v.value = 1),
    (select count(*) from community.votes v where v.rhythm_id = r.id and v.value = -1)
  from community.visible r
  where (before_time is null and before_id is null)
     or (r.published_at,r.id) < (before_time,before_id)
  order by r.published_at desc, r.id desc limit 20
$$;
create function public.community_rhythm(requested uuid)
returns table (id uuid, version smallint, duration_ms integer, tracks smallint, body_base64 text, sha256_hex text)
language sql stable security definer set search_path = '' as $$
  select r.id, b.version, r.duration_ms, r.tracks,
         replace(encode(b.body,'base64'), E'\n', ''), encode(sha256(b.body),'hex')
  from community.visible r join community.payloads b on b.rhythm_id = r.id
  where r.id = requested
$$;
revoke execute on function public.community_feed(timestamptz,uuid), public.community_rhythm(uuid) from public;
grant execute on function public.community_feed(timestamptz,uuid), public.community_rhythm(uuid) to anon, authenticated;
