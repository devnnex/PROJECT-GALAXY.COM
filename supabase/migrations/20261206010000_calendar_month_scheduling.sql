-- Legacy deployments made series_id NOT NULL, blocking every non-repeating event.
alter table public.calendar_events alter column series_id drop not null;
alter table public.calendar_events alter column series_id drop default;

-- One signature only: old named calls remain compatible through trailing defaults.
drop function if exists public.create_calendar_event(text,text,text,timestamptz,timestamptz,text,date);
drop function if exists public.create_calendar_event(text,text,timestamptz,timestamptz,text,text,date);
drop function if exists public.create_calendar_event(text,text,timestamptz,timestamptz,text,text,date,date,text);
create or replace function public.create_calendar_event(
  p_title text,p_description text,p_starts_at timestamptz,p_ends_at timestamptz,p_kind text,
  p_recurrence text default 'NONE',p_repeat_until date default null,
  p_month date default null,p_timezone text default 'UTC'
) returns jsonb language plpgsql security definer set search_path=public,auth,extensions as $$
declare
  v_admin uuid:=public.require_admin(); v_start timestamptz; v_end timestamptz;
  v_group uuid:=case when p_recurrence<>'NONE' then gen_random_uuid() else null end;
  v_meeting_id uuid; v_code text; v_count integer:=0; v_date date; v_first date; v_last date;
  v_local timestamp; v_duration interval; v_monthly boolean;
begin
  if char_length(trim(coalesce(p_title,''))) not between 1 and 140 then raise exception 'Ingresa un titulo valido.' using errcode='P0001'; end if;
  if char_length(coalesce(p_description,''))>800 then raise exception 'La descripcion es demasiado larga.' using errcode='P0001'; end if;
  if p_kind is null or p_kind not in ('MEETING','EVENT') or p_recurrence is null or p_recurrence not in ('NONE','WEEKLY','MONTH_WEEKDAYS','MONTH_SATURDAYS') then
    raise exception 'La programacion no es valida.' using errcode='P0001';
  end if;
  if p_timezone is null or not exists(select 1 from pg_timezone_names where name=p_timezone) then raise exception 'Selecciona una zona horaria valida.' using errcode='P0001'; end if;
  if p_starts_at is null or p_ends_at is null or not isfinite(p_starts_at) or not isfinite(p_ends_at) or p_ends_at<=p_starts_at then raise exception 'La hora final debe ser posterior a la hora de inicio.' using errcode='P0001'; end if;
  v_monthly:=p_recurrence in ('MONTH_WEEKDAYS','MONTH_SATURDAYS');
  v_local:=p_starts_at at time zone p_timezone;
  v_duration:=p_ends_at-p_starts_at;
  v_first:=v_local::date; v_last:=v_first;
  if not v_monthly and p_starts_at<now()-interval '5 minutes' then raise exception 'La fecha de inicio ya paso. Selecciona una fecha proxima.' using errcode='P0001'; end if;
  if p_recurrence='WEEKLY' then
    if p_repeat_until is null or p_repeat_until<v_first or p_repeat_until>v_first+364 then
      raise exception 'La repeticion semanal debe terminar dentro de los proximos 12 meses.' using errcode='P0001';
    end if;
    v_last:=p_repeat_until;
  elsif v_monthly then
    if p_month is null or not isfinite(p_month) or p_month<date_trunc('month',now() at time zone p_timezone)::date or p_month>(now() at time zone p_timezone)::date+730 then
      raise exception 'Selecciona un mes actual o futuro dentro de los proximos 24 meses.' using errcode='P0001';
    end if;
    v_first:=date_trunc('month',p_month)::date;
    v_last:=(v_first+interval '1 month'-interval '1 day')::date;
  end if;
  v_date:=v_first;
  while v_date<=v_last loop
    v_start:=case when not v_monthly and v_date=v_first then p_starts_at else (v_date+v_local::time) at time zone p_timezone end;
    v_end:=v_start+v_duration;
    if not v_monthly or (v_start>=now() and (
      (p_recurrence='MONTH_WEEKDAYS' and extract(isodow from v_date) between 1 and 5)
      or (p_recurrence='MONTH_SATURDAYS' and extract(isodow from v_date)=6))) then
      v_meeting_id:=null;
      if p_kind='MEETING' then
        loop
          v_code:=upper(substr(encode(gen_random_bytes(4),'hex'),1,4)||'-'||substr(encode(gen_random_bytes(4),'hex'),1,4));
          exit when not exists(select 1 from public.meetings where room_code=v_code);
        end loop;
        insert into public.meetings(host_id,room_code,title,waiting_room,status,starts_at,scheduled_ends_at)
        values(v_admin,v_code,trim(p_title),false,'ACTIVE',v_start,v_end) returning id into v_meeting_id;
        insert into public.meeting_participants(meeting_id,user_id,role,status,joined_at)
        values(v_meeting_id,v_admin,'HOST','ADMITTED',null);
      end if;
      insert into public.calendar_events(meeting_id,created_by,title,description,kind,starts_at,ends_at,series_id)
      values(v_meeting_id,v_admin,trim(p_title),trim(coalesce(p_description,'')),p_kind,v_start,v_end,v_group);
      v_count:=v_count+1;
    end if;
    v_date:=v_date+case when p_recurrence='WEEKLY' then 7 else 1 end;
  end loop;
  if v_count=0 then raise exception 'No quedan sesiones futuras para ese mes y horario.' using errcode='P0001'; end if;
  return jsonb_build_object('created',v_count);
end; $$;

revoke all on function public.create_calendar_event(text,text,timestamptz,timestamptz,text,text,date,date,text) from public,anon;
grant execute on function public.create_calendar_event(text,text,timestamptz,timestamptz,text,text,date,date,text) to authenticated;
notify pgrst,'reload schema';
