-- Nicolenails — cambios de enero de 2027
--
-- 1) A partir del 1 de enero de 2027 la primera cita del día es a las 10:30
--    (antes 10:00). El horario semanal (business_hours) no tiene fechas, así
--    que si se cambiara ya en el panel afectaría también a diciembre. Por eso
--    get_available_slots aplica una hora mínima de inicio solo a fechas
--    >= 2027-01-01. Como create_appointment valida contra esta función, nadie
--    puede reservar antes de las 10:30 en enero aunque reserve hoy.
--
-- 2) Vacaciones del 18 al 24 de enero de 2027: días completos bloqueados.

create or replace function public.get_available_slots(
  p_service_id uuid,
  p_date date
)
returns table (slot_start time, slot_end time)
language plpgsql
security definer
stable
set search_path = public
as $$
declare
  v_duration integer;
  v_dow smallint;
  v_shift record;
  v_step interval := interval '15 minutes';
  v_cursor time;
  v_slot_end time;
  v_today date;
  v_now_time time;
  -- Primera hora a la que se puede empezar una cita (null = sin mínimo).
  v_min_start time := case when p_date >= date '2027-01-01' then time '10:30' end;
begin
  v_today := (now() at time zone 'Europe/Madrid')::date;
  if p_date < v_today then
    return;
  end if;

  if p_date = v_today then
    v_now_time := (now() at time zone 'Europe/Madrid')::time;
  else
    v_now_time := null;
  end if;

  select duration_minutes into v_duration
  from services
  where id = p_service_id and active = true;

  if v_duration is null then
    return;
  end if;

  if exists (
    select 1 from blocked_slots
    where date = p_date and start_time is null and end_time is null
  ) then
    return;
  end if;

  v_dow := extract(dow from p_date);

  for v_shift in
    select opening_time, closing_time
    from business_hours
    where day_of_week = v_dow
    order by opening_time
  loop
    v_cursor := greatest(v_shift.opening_time, coalesce(v_min_start, v_shift.opening_time));
    while v_cursor + (v_duration || ' minutes')::interval <= v_shift.closing_time loop
      v_slot_end := v_cursor + (v_duration || ' minutes')::interval;

      if (v_now_time is null or v_cursor > v_now_time)
        and not exists (
          select 1 from appointments a
          where a.date = p_date
            and a.status in ('pending', 'accepted')
            and a.start_time < v_slot_end
            and a.end_time > v_cursor
        )
        and not exists (
          select 1 from blocked_slots b
          where b.date = p_date
            and b.start_time is not null
            and b.start_time < v_slot_end
            and b.end_time > v_cursor
        )
      then
        slot_start := v_cursor;
        slot_end := v_slot_end;
        return next;
      end if;

      v_cursor := v_cursor + v_step;
    end loop;
  end loop;

  return;
end;
$$;

grant execute on function public.get_available_slots(uuid, date) to anon, authenticated;

-- Vacaciones: 18 al 24 de enero de 2027 (día completo), sin duplicar.
insert into public.blocked_slots (date, start_time, end_time, reason)
select d::date, null, null, 'Vacaciones'
from generate_series(date '2027-01-18', date '2027-01-24', interval '1 day') as d
where not exists (
  select 1 from public.blocked_slots b
  where b.date = d::date and b.start_time is null and b.end_time is null
);

-- Citas ya reservadas que chocan con el nuevo horario o las vacaciones
-- (para que Nicole avise a esas clientas). Solo informativo.
select a.date, a.start_time, a.end_time, a.status, c.name, c.phone
from public.appointments a
left join public.customers c on c.id = a.customer_id
where a.status in ('pending', 'accepted')
  and (
    a.date between date '2027-01-18' and date '2027-01-24'
    or (a.date >= date '2027-01-01' and a.start_time < time '10:30')
  )
order by a.date, a.start_time;
