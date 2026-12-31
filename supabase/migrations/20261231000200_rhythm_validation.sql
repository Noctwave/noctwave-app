-- Validate once on write. The feed never decodes a payload and never uses
-- a client-supplied waveform. A bar is the peak of both tracks in its window.
create function community.preview_v1(body bytea, duration_ms int, tracks int)
returns smallint[] language plpgsql immutable strict set search_path = '' as $$
declare
  t int := 0;
  ch int;
  v int;
  last_ms int[] := array[-100,-100];
  levels int[] := array[0,0];
  bars smallint[] := array_fill(0::smallint, array[48]);
  previous_ms int := 0;
  level int;
begin
  if duration_ms not between 1000 and 600000 or tracks not in (1,2)
    or octet_length(body) not between 4 and 48000 or octet_length(body) % 4 <> 0 then
    raise check_violation using message = 'Invalid rhythm envelope';
  end if;
  for i in 0..octet_length(body)-1 by 4 loop
    t := t + get_byte(body,i) + 256 * get_byte(body,i+1);
    ch := 1 + get_byte(body,i+2);
    v := get_byte(body,i+3);
    if t > duration_ms or ch > tracks or v > 100 or t - last_ms[ch] < 100 then
      raise check_violation using message = 'Invalid rhythm event';
    end if;
    -- Sample [previous_ms, t). Simultaneous changes occupy no time.
    if t > previous_ms then
      level := greatest(levels[1],levels[2]);
      for bar in (1 + previous_ms * 48 / duration_ms)..(1 + (t * 48 - 1) / duration_ms) loop
        bars[bar] := greatest(bars[bar],level);
      end loop;
    end if;
    previous_ms := t;
    last_ms[ch] := t;
    levels[ch] := v;
  end loop;
  if t <> duration_ms or last_ms[1] < 0 or (tracks = 2 and last_ms[2] < 0)
    or levels <> array[0,0] then
    raise check_violation using message = 'Incomplete rhythm';
  end if;
  return bars;
end $$;
revoke all on function community.preview_v1(bytea,int,int) from public,anon,authenticated;

-- Once a body exists the same publication ID must always refer to the
-- same rhythm. Moderation and title changes remain independent.
create function community.check_recording()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'UPDATE' then
    if tg_table_name = 'payloads' then
      raise check_violation using message = 'Rhythm content is immutable';
    elsif exists(select from community.payloads where rhythm_id = old.id) then
      raise check_violation using message = 'Rhythm content is immutable';
    end if;
  else
    update community.rhythms
       set preview = community.preview_v1(new.body, duration_ms, tracks)
     where id = new.rhythm_id;
    if not found then
      raise foreign_key_violation using message = 'Missing rhythm metadata';
    end if;
  end if;
  return new;
end $$;
revoke all on function community.check_recording() from public,anon,authenticated;

alter table community.rhythms alter column preview set default array[0]::smallint[];
update community.rhythms r
   set preview = community.preview_v1(p.body,r.duration_ms,r.tracks)
  from community.payloads p where p.rhythm_id = r.id;
create trigger validate_recording before insert or update on community.payloads
  for each row execute function community.check_recording();
create trigger protect_recording before update of preview, tracks, duration_ms on community.rhythms
  for each row execute function community.check_recording();
