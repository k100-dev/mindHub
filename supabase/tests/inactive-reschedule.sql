begin;
do $$
declare
 professional uuid := gen_random_uuid(); patient uuid := gen_random_uuid();
 a public.appointments; slot timestamptz := (current_date+7)::timestamp at time zone 'America/Sao_Paulo'; rejected boolean := false;
begin
 insert into auth.users(id,email,raw_user_meta_data) values
 (professional,professional||'@example.invalid','{"name":"Teste Profissional"}'),
 (patient,patient||'@example.invalid','{"name":"Teste Paciente"}');
 update public.profiles set role='PSYCHOLOGIST' where user_id=professional;
 delete from public.patient_profiles where user_id=professional;
 insert into public.psychologist_profiles(user_id,professional_name,crp,public_slug,verification_status)
 values(professional,'Teste Profissional',professional::text,'test-'||professional,'VERIFIED');
 insert into public.availability_rules(psychologist_id,weekday,starts_at,ends_at,session_duration_minutes)
 select professional,i,'08:00','20:00',60 from generate_series(0,6) i;
 slot := slot + interval '10 hours';
 a := public.create_appointment_hold_for_patient(patient,professional,slot);
 update public.psychologist_patients set status='INATIVO' where psychologist_id=professional and patient_id=patient;
 begin
  perform public.manage_manual_appointment(professional,a.id,'RESCHEDULE',slot+interval '1 hour');
 exception when others then rejected := sqlerrm='INACTIVE_RELATIONSHIP'; end;
 assert rejected,'inactive relationship must reject rescheduling';
 assert (select starts_at=slot from public.appointments where id=a.id),'rejected reschedule must preserve original';
 a := public.manage_manual_appointment(professional,a.id,'CANCEL');
 assert a.status='CANCELADO','inactive relationship can still cancel existing appointment';
 assert exists(select 1 from auth.users where id=patient),'inactivation must preserve account';
end $$;
rollback;
select 'PASS: inactive relationship cannot reschedule; cancellation and account preserved' as result;
