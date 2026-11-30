-- Keep the existing positional calls compatible while recording the real actor.
drop function public.create_appointment_hold_for_patient(uuid,uuid,timestamptz,integer);
create function public.create_appointment_hold_for_patient(
 requested_patient_id uuid, requested_psychologist_id uuid, requested_starts_at timestamptz,
 hold_minutes integer default 15, requested_actor_id uuid default null
) returns public.appointments
language plpgsql security invoker set search_path='' as $$
declare
 pp public.psychologist_profiles; result public.appointments;
 actor uuid := coalesce(requested_actor_id,requested_patient_id);
 relationship_status public.patient_status;
begin
 select * into pp from public.psychologist_profiles where user_id=requested_psychologist_id for update;
 if actor not in (requested_patient_id,requested_psychologist_id) then raise exception 'NOT_FOUND'; end if;
 if not exists(select 1 from public.profiles p join public.patient_profiles pt on pt.user_id=p.user_id
  where p.user_id=requested_patient_id and p.role='PATIENT' and p.status='ACTIVE' and pt.status='ATIVO')
 then raise exception 'ACTIVE_PATIENT_REQUIRED'; end if;
 select status into relationship_status from public.psychologist_patients
 where psychologist_id=requested_psychologist_id and patient_id=requested_patient_id for update;
 if relationship_status='INATIVO' then raise exception 'INACTIVE_RELATIONSHIP'; end if;
 if actor=requested_psychologist_id and relationship_status is null then raise exception 'NOT_FOUND'; end if;
 perform private.assert_bookable(requested_psychologist_id,requested_starts_at,pp.session_duration_minutes);
 insert into public.psychologist_patients(psychologist_id,patient_id)
 values(requested_psychologist_id,requested_patient_id) on conflict do nothing;
 insert into public.appointments(psychologist_id,patient_id,starts_at,ends_at,status,origin,expires_at,session_price,deposit_amount)
 values(requested_psychologist_id,requested_patient_id,requested_starts_at,requested_starts_at+make_interval(mins=>pp.session_duration_minutes),
  'AGUARDANDO_SINAL',case when actor=requested_psychologist_id then 'PSYCHOLOGIST_PANEL'::public.appointment_origin else 'PUBLIC_AGENDA'::public.appointment_origin end,
  null,pp.session_price,pp.deposit_amount) returning * into result;
 insert into public.appointment_events(appointment_id,actor_id,new_status,reason)
 values(result.id,actor,result.status,'Solicitação de novo atendimento');
 insert into public.audit_logs(actor_id,action,resource_type,resource_id)
 values(actor,'APPOINTMENT_CREATED','appointment',result.id);
 return result;
exception when exclusion_violation then raise exception 'SLOT_CONFLICT' using errcode='23P01';
end; $$;
revoke all on function public.create_appointment_hold_for_patient(uuid,uuid,timestamptz,integer,uuid) from public,anon,authenticated;
grant execute on function public.create_appointment_hold_for_patient(uuid,uuid,timestamptz,integer,uuid) to service_role;

create function public.update_patient_administration(p_professional uuid,p_patient uuid,p_changes jsonb) returns void
language plpgsql security invoker set search_path='' as $$
declare relationship_id uuid;
begin
 perform 1 from public.psychologist_profiles pp join public.profiles p on p.user_id=pp.user_id
 where pp.user_id=p_professional and p.role='PSYCHOLOGIST' and p.status='ACTIVE' and pp.verification_status='VERIFIED' for update of pp;
 if not found then raise exception 'NOT_FOUND'; end if;
 select id into relationship_id from public.psychologist_patients
 where psychologist_id=p_professional and patient_id=p_patient for update;
 if not found then raise exception 'NOT_FOUND'; end if;
 if jsonb_typeof(p_changes)<>'object' or p_changes='{}'::jsonb
  or p_changes - array['name','phone','birthDate'] <> '{}'::jsonb then raise exception 'INVALID_PATIENT_DATA'; end if;
 if p_changes ? 'name' and (jsonb_typeof(p_changes->'name')<>'string' or char_length(trim(p_changes->>'name')) not between 3 and 120)
 then raise exception 'INVALID_PATIENT_DATA'; end if;
 if p_changes ? 'phone' and (jsonb_typeof(p_changes->'phone')<>'string' or p_changes->>'phone' !~ '^\+[1-9][0-9]{9,14}$')
 then raise exception 'INVALID_PATIENT_DATA'; end if;
 if p_changes ? 'birthDate' and p_changes->'birthDate'<>'null'::jsonb
  and (jsonb_typeof(p_changes->'birthDate')<>'string' or p_changes->>'birthDate' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$')
 then raise exception 'INVALID_PATIENT_DATA'; end if;
 update public.profiles set
 name=case when p_changes ? 'name' then trim(p_changes->>'name') else name end,
 phone=case when p_changes ? 'phone' then p_changes->>'phone' else phone end where user_id=p_patient;
 if not found then raise exception 'NOT_FOUND'; end if;
 if p_changes ? 'birthDate' then
  update public.patient_profiles set birth_date=(p_changes->>'birthDate')::date where user_id=p_patient;
  if not found then raise exception 'NOT_FOUND'; end if;
 end if;
 insert into public.audit_logs(actor_id,action,resource_type,resource_id)
 values(p_professional,'PATIENT_UPDATED','psychologist_patient',relationship_id);
end; $$;
revoke all on function public.update_patient_administration(uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.update_patient_administration(uuid,uuid,jsonb) to service_role;

create function public.set_patient_relationship_status(p_professional uuid,p_patient uuid,p_status public.patient_status) returns public.psychologist_patients
language plpgsql security invoker set search_path='' as $$
declare relationship public.psychologist_patients;
begin
 perform 1 from public.psychologist_profiles pp join public.profiles p on p.user_id=pp.user_id
 where pp.user_id=p_professional and p.role='PSYCHOLOGIST' and p.status='ACTIVE' and pp.verification_status='VERIFIED' for update of pp;
 if not found then raise exception 'NOT_FOUND'; end if;
 select * into relationship from public.psychologist_patients
 where psychologist_id=p_professional and patient_id=p_patient for update;
 if not found then raise exception 'NOT_FOUND'; end if;
 if p_status is null then raise exception 'INVALID_STATUS'; end if;
 if relationship.status=p_status then raise exception 'UNCHANGED_STATUS'; end if;
 update public.psychologist_patients set status=p_status where id=relationship.id returning * into relationship;
 insert into public.audit_logs(actor_id,action,resource_type,resource_id)
 values(p_professional,case p_status when 'INATIVO' then 'PATIENT_DEACTIVATED' else 'PATIENT_REACTIVATED' end,'psychologist_patient',relationship.id);
 return relationship;
end; $$;
revoke all on function public.set_patient_relationship_status(uuid,uuid,public.patient_status) from public,anon,authenticated;
grant execute on function public.set_patient_relationship_status(uuid,uuid,public.patient_status) to service_role;
revoke update(status) on public.psychologist_patients from authenticated;

create function public.complete_patient_invitation(p_professional uuid,p_patient uuid,p_name text,p_phone text,p_birth_date date default null) returns public.psychologist_patients
language plpgsql security invoker set search_path='' as $$
declare relationship public.psychologist_patients;
begin
 perform 1 from public.psychologist_profiles pp join public.profiles p on p.user_id=pp.user_id
 where pp.user_id=p_professional and p.role='PSYCHOLOGIST' and p.status='ACTIVE' and pp.verification_status='VERIFIED' for update of pp;
 if not found then raise exception 'NOT_FOUND'; end if;
 perform 1 from public.profiles p join public.patient_profiles pt on pt.user_id=p.user_id
 where p.user_id=p_patient and p.role='PATIENT' and p.status='ACTIVE' and pt.status='ATIVO' for update of p;
 if not found then raise exception 'ACTIVE_PATIENT_REQUIRED'; end if;
 if p_name is null or char_length(trim(p_name)) not between 3 and 120 or p_phone is null or p_phone !~ '^\+[1-9][0-9]{9,14}$'
 then raise exception 'INVALID_PATIENT_DATA'; end if;
 insert into public.psychologist_patients(psychologist_id,patient_id) values(p_professional,p_patient) returning * into relationship;
 update public.profiles set name=trim(p_name),phone=p_phone where user_id=p_patient;
 update public.patient_profiles set birth_date=p_birth_date where user_id=p_patient;
 insert into public.audit_logs(actor_id,action,resource_type,resource_id)
 values(p_professional,'PATIENT_CREATED','psychologist_patient',relationship.id);
 return relationship;
end; $$;
revoke all on function public.complete_patient_invitation(uuid,uuid,text,text,date) from public,anon,authenticated;
grant execute on function public.complete_patient_invitation(uuid,uuid,text,text,date) to service_role;

create or replace function public.manage_manual_appointment(p_actor uuid,p_appointment uuid,p_action text,p_start timestamptz default null,p_amount numeric default null) returns public.appointments
language plpgsql security invoker set search_path='' as $$
declare a public.appointments; result public.appointments; professional boolean; old_start timestamptz; eligible boolean;
begin
 -- Lock the professional first, consistently with reservation and blocking operations.
 perform 1 from public.psychologist_profiles where user_id=(select psychologist_id from public.appointments where id=p_appointment) for update;
 select * into a from public.appointments where id=p_appointment for update;
 if not found then raise exception 'NOT_FOUND'; end if;
 professional := a.psychologist_id=p_actor and exists(select 1 from public.profiles p join public.psychologist_profiles pp on p.user_id=pp.user_id where p.user_id=p_actor and p.role='PSYCHOLOGIST' and p.status='ACTIVE' and pp.verification_status='VERIFIED');
 if not professional and not (a.patient_id=p_actor and exists(select 1 from public.profiles p join public.patient_profiles pt on pt.user_id=p.user_id where p.user_id=p_actor and p.role='PATIENT' and p.status='ACTIVE' and pt.status='ATIVO')) then raise exception 'NOT_FOUND'; end if;
 eligible := a.starts_at >= now()+interval '24 hours';
 if p_action='PAYMENT' then
  if not professional or a.status not in ('AGUARDANDO_SINAL','RESERVADO_TEMPORARIAMENTE','CONFIRMADO','REALIZADO','NO_SHOW','CANCELADO') then raise exception 'INVALID_TRANSITION'; end if;
  if p_amount is null or p_amount <= a.paid_amount or p_amount > a.session_price or p_amount<>round(p_amount,2) or a.refund_status='COMPLETED' then raise exception 'INVALID_AMOUNT'; end if;
  insert into public.payments(appointment_id,amount,provider,status,confirmed_at) values(a.id,p_amount-a.paid_amount,'MANUAL','APPROVED',now());
  update public.appointments set paid_amount=p_amount, refund_amount=case when refund_status='PENDING' then p_amount else refund_amount end where id=a.id;
 elsif p_action='REFUND' then
  if not professional or a.refund_status<>'PENDING' or a.refund_amount<=0 then raise exception 'INVALID_TRANSITION'; end if;
  update public.appointments set refund_status='COMPLETED' where id=a.id;
  update public.payments set status='REFUNDED' where appointment_id=a.id and status='APPROVED';
 elsif p_action='CANCEL' then
  if a.status not in ('AGUARDANDO_SINAL','RESERVADO_TEMPORARIAMENTE','CONFIRMADO') or (not professional and a.starts_at<=now()) then raise exception 'INVALID_TRANSITION'; end if;
  update public.appointments set status='CANCELADO',cancelled_at=now(),expires_at=null,refund_amount=case when eligible or professional then paid_amount else 0 end,refund_status=case when eligible or professional then 'PENDING' else 'NOT_ELIGIBLE' end where id=a.id;
 elsif p_action='RESCHEDULE' then
  perform 1 from public.psychologist_patients where psychologist_id=a.psychologist_id and patient_id=a.patient_id and status='ATIVO' for update;
  if not found then raise exception 'INACTIVE_RELATIONSHIP'; end if;
  if not exists(select 1 from public.profiles p join public.patient_profiles pt on pt.user_id=p.user_id where p.user_id=a.patient_id and p.role='PATIENT' and p.status='ACTIVE' and pt.status='ATIVO') then raise exception 'ACTIVE_PATIENT_REQUIRED'; end if;
  if a.status not in ('AGUARDANDO_SINAL','RESERVADO_TEMPORARIAMENTE','CONFIRMADO') then raise exception 'INVALID_TRANSITION'; end if;
  if not professional and not eligible then raise exception 'TOO_LATE'; end if;
  if p_start is null or p_start=a.starts_at then raise exception 'UNAVAILABLE_SLOT'; end if;
  perform private.assert_bookable(a.psychologist_id,p_start,(extract(epoch from a.ends_at-a.starts_at)/60)::integer);
  update public.appointments set starts_at=p_start,ends_at=p_start+(a.ends_at-a.starts_at),status='AGUARDANDO_SINAL',expires_at=null where id=a.id;
 elsif p_action='CONFIRM' then
  if not professional or a.status not in ('AGUARDANDO_SINAL','RESERVADO_TEMPORARIAMENTE') or a.starts_at<=now() then raise exception 'INVALID_TRANSITION'; end if;
  if a.paid_amount<a.deposit_amount then raise exception 'DEPOSIT_REQUIRED'; end if;
  update public.appointments set status='CONFIRMADO' where id=a.id;
 elsif p_action in ('COMPLETE','NO_SHOW') then
  if not professional or a.status<>'CONFIRMADO' or a.ends_at>now() then raise exception 'INVALID_TRANSITION'; end if;
  update public.appointments set status=case when p_action='COMPLETE' then 'REALIZADO'::public.appointment_status else 'NO_SHOW'::public.appointment_status end where id=a.id;
 else raise exception 'INVALID_ACTION'; end if;
 update public.appointments set version=version+1 where id=a.id returning * into result;
 insert into public.appointment_events(appointment_id,actor_id,previous_status,new_status,reason) values(a.id,p_actor,a.status,result.status,case when p_action='RESCHEDULE' then 'Remarcação de '||a.starts_at::text||' para '||result.starts_at::text else p_action end);
 insert into public.audit_logs(actor_id,action,resource_type,resource_id,metadata) values(p_actor,p_action,'appointment',a.id,jsonb_build_object('previous_start',a.starts_at,'new_start',result.starts_at,'paid_amount',result.paid_amount));
 return result;
exception when exclusion_violation then raise exception 'SLOT_CONFLICT' using errcode='23P01';
end; $$;
