begin;
do $$
declare
 professional uuid := gen_random_uuid(); other_professional uuid := gen_random_uuid();
 patient uuid := gen_random_uuid(); other_patient uuid := gen_random_uuid();
 a public.appointments; b public.appointments; relationship public.psychologist_patients;
 slot timestamptz := ((current_date+7)::timestamp at time zone 'America/Sao_Paulo')+interval '10 hours';
 failed boolean;
begin
 insert into auth.users(id,email,raw_user_meta_data) values
 (professional,professional||'@example.invalid','{"name":"Profissional Teste"}'),
 (other_professional,other_professional||'@example.invalid','{"name":"Outra Profissional"}'),
 (patient,patient||'@example.invalid','{"name":"Paciente Teste"}'),
 (other_patient,other_patient||'@example.invalid','{"name":"Outro Paciente"}');
 update public.profiles set role='PSYCHOLOGIST' where user_id in (professional,other_professional);
 delete from public.patient_profiles where user_id in (professional,other_professional);
 insert into public.psychologist_profiles(user_id,professional_name,crp,public_slug,verification_status)
 select id,'Profissional Teste',id::text,'test-'||id,'VERIFIED' from unnest(array[professional,other_professional]) id;
 insert into public.availability_rules(psychologist_id,weekday,starts_at,ends_at,session_duration_minutes)
 select professional,i,'08:00','20:00',60 from generate_series(0,6) i;
 relationship := public.complete_patient_invitation(professional,patient,'Paciente Teste','+5543999991234','1995-05-12');
 assert exists(select 1 from public.audit_logs where resource_id=relationship.id and actor_id=professional and action='PATIENT_CREATED'),'invitation records actor';
 a := public.create_appointment_hold_for_patient(patient,professional,slot,15,professional);
 assert a.origin='PSYCHOLOGIST_PANEL','professional origin';
 assert exists(select 1 from public.appointment_events where appointment_id=a.id and actor_id=professional),'professional creates as self';
 b := public.create_appointment_hold_for_patient(other_patient,professional,slot+interval '1 hour',15,other_patient);
 assert b.origin='PUBLIC_AGENDA','patient origin';
 assert exists(select 1 from public.appointment_events where appointment_id=b.id and actor_id=other_patient),'patient creates as self';
 failed := false;
 begin perform public.create_appointment_hold_for_patient(patient,professional,slot+interval '2 hours',15,other_professional);
 exception when others then failed := sqlerrm='NOT_FOUND'; end;
 assert failed,'unrelated actor rejected';
 failed := false;
 begin perform public.update_patient_administration(other_professional,patient,'{"name":"Nome Indevido"}');
 exception when others then failed := sqlerrm='NOT_FOUND'; end;
 assert failed,'other professional cannot edit patient';
 failed := false;
 begin perform public.set_patient_relationship_status(other_professional,patient,'INATIVO');
 exception when others then failed := sqlerrm='NOT_FOUND'; end;
 assert failed,'other professional cannot inactivate patient';
 failed := false;
 begin perform public.update_patient_administration(professional,patient,'{"name":"Nome Incompleto","birthDate":"2026-02-30"}');
 exception when others then failed := true; end;
 assert failed and (select name='Paciente Teste' from public.profiles where user_id=patient),'invalid date rolls back name change';
 perform public.update_patient_administration(professional,patient,'{"name":"Nome Atualizado","birthDate":null}');
 assert (select name='Nome Atualizado' from public.profiles where user_id=patient),'name persisted';
 assert (select birth_date is null from public.patient_profiles where user_id=patient),'birth date cleared';
 relationship := public.set_patient_relationship_status(professional,patient,'INATIVO');
 assert relationship.status='INATIVO' and exists(select 1 from public.audit_logs where resource_id=relationship.id and action='PATIENT_DEACTIVATED' and actor_id=professional),'inactivation audited';
 relationship := public.set_patient_relationship_status(professional,patient,'ATIVO');
 assert relationship.status='ATIVO' and exists(select 1 from public.audit_logs where resource_id=relationship.id and action='PATIENT_REACTIVATED' and actor_id=professional),'reactivation audited';
 a := public.manage_manual_appointment(professional,a.id,'PAYMENT',null,75);
 assert a.status='AGUARDANDO_SINAL','payment is not confirmation';
 a := public.manage_manual_appointment(professional,a.id,'CONFIRM');
 b := public.manage_manual_appointment(professional,b.id,'PAYMENT',null,75);
 b := public.manage_manual_appointment(professional,b.id,'CONFIRM');
 update public.appointments set starts_at=now()-interval '4 hours',ends_at=now()-interval '3 hours' where id=a.id;
 update public.appointments set starts_at=now()-interval '2 hours',ends_at=now()-interval '1 hour' where id=b.id;
 a := public.manage_manual_appointment(professional,a.id,'COMPLETE');
 b := public.manage_manual_appointment(professional,b.id,'NO_SHOW');
 assert a.status='REALIZADO' and b.status='NO_SHOW','positive completion and no-show';
 assert not has_column_privilege('authenticated','public.psychologist_patients','status','UPDATE'),'no unaudited direct relationship changes';
 assert not has_function_privilege('authenticated','public.update_patient_administration(uuid,uuid,jsonb)','EXECUTE'),'no direct edit RPC';
 assert not has_function_privilege('anon','public.create_appointment_hold_for_patient(uuid,uuid,timestamptz,integer,uuid)','EXECUTE'),'no anonymous create RPC';
end $$;

-- Force an audit failure and verify that no domain change commits without it.
create function pg_temp.reject_audit() returns trigger language plpgsql as $$
begin raise exception 'FORCED_AUDIT_FAILURE'; end $$;
create trigger seal_test_reject_audit before insert on public.audit_logs for each row execute function pg_temp.reject_audit();
do $$
declare
 professional uuid := gen_random_uuid(); patient uuid := gen_random_uuid(); relationship public.psychologist_patients;
 failed boolean;
begin
 insert into auth.users(id,email,raw_user_meta_data) values
 (professional,professional||'@example.invalid','{"name":"Profissional Teste"}'),
 (patient,patient||'@example.invalid','{"name":"Paciente Original"}');
 update public.profiles set role='PSYCHOLOGIST' where user_id=professional;
 delete from public.patient_profiles where user_id=professional;
 insert into public.psychologist_profiles(user_id,professional_name,crp,public_slug,verification_status)
 values(professional,'Profissional Teste',professional::text,'test-'||professional,'VERIFIED');
 failed := false;
 begin perform public.complete_patient_invitation(professional,patient,'Nome Incompleto','+5543999991234','1995-05-12');
 exception when others then failed := sqlerrm='FORCED_AUDIT_FAILURE'; end;
 assert failed and not exists(select 1 from public.psychologist_patients where patient_id=patient),'invitation link rolls back with audit';
 assert (select name='Paciente Original' from public.profiles where user_id=patient),'invitation data rolls back with audit';
 insert into public.psychologist_patients(psychologist_id,patient_id) values(professional,patient) returning * into relationship;
 failed := false;
 begin perform public.update_patient_administration(professional,patient,'{"name":"Nome Incompleto"}');
 exception when others then failed := sqlerrm='FORCED_AUDIT_FAILURE'; end;
 assert failed and (select name='Paciente Original' from public.profiles where user_id=patient),'edit rolls back with audit';
 failed := false;
 begin perform public.set_patient_relationship_status(professional,patient,'INATIVO');
 exception when others then failed := sqlerrm='FORCED_AUDIT_FAILURE'; end;
 assert failed and (select status='ATIVO' from public.psychologist_patients where id=relationship.id),'inactivation rolls back with audit';
end $$;
rollback;
select 'PASS: actor, origin, patient transactions, isolation, completion, no-show and audit rollback' as result;
