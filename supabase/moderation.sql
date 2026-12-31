-- Supabase SQL Editor, owner only. Running the whole file is read-only.
select r.id, p.nick, r.title, r.duration_ms, r.tracks, r.preview, r.created_at
from community.rhythms r
join community.profiles p on p.account_id=r.author_id
join community.accounts a on a.id=r.author_id
join community.payloads b on b.rhythm_id=r.id
where r.status='pending' and not a.blocked
order by r.created_at limit 50;

select r.id, p.nick, r.title, r.status, c.reason, count(*) as reports
from community.reports c
join community.rhythms r on r.id=c.rhythm_id
join community.profiles p on p.account_id=r.author_id
where c.closed_at is null
group by r.id,p.nick,c.reason order by count(*) desc;

-- Review the public fields first. Replace the placeholder for ONE action
-- in a separate query. Never approve a previously withdrawn submission.
-- update community.rhythms set status='published', published_at=now()
-- where id='<uuid>' and status='pending' returning id,title,status;
-- update community.rhythms set status='hidden'
-- where id='<uuid>' and status in ('pending','published') returning id,title,status;
-- update community.reports set closed_at=now()
-- where rhythm_id='<uuid>' and closed_at is null returning reason;
