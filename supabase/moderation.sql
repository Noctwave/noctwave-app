-- Supabase SQL Editor, owner only. Running the whole file is read-only.
select r.id, p.nick, r.title, r.status, r.preview, c.reason, count(*) as reports,
       min(c.created_at) as first_report
from community.reports c
join community.rhythms r on r.id=c.rhythm_id
join community.profiles p on p.account_id=r.author_id
where c.closed_at is null
group by r.id,p.nick,c.reason order by first_report;

-- Review the public fields first. Replace the placeholder for ONE action
-- in a separate query. Close the reviewed reason only.
-- update community.rhythms set status='hidden'
-- where id='<uuid>' and status in ('pending','published') returning id,title,status;
-- update community.reports set closed_at=now()
-- where rhythm_id='<uuid>' and reason='<reason>' and closed_at is null returning reason;
