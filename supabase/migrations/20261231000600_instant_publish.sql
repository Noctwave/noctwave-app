-- The feed requires a validated payload. Metadata and payload commit together.
alter table community.rhythms
  alter column status set default 'published',
  alter column published_at set default now();
