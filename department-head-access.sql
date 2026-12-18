begin;
create table if not exists ups_private.department_head_subjects (
 user_id uuid not null references public.profiles(id) on delete cascade,
 subject_id uuid not null references public.subjects(id) on delete cascade,
 primary key(user_id,subject_id)
);
alter table ups_private.department_head_subjects enable row level security;
revoke all on ups_private.department_head_subjects from public, anon, authenticated;
create or replace function public.ups_my_department_subjects_v1()
returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('code',s.code,'name',s.name) order by s.name),'[]'::jsonb)
 from ups_private.department_head_subjects d join public.subjects s on s.id=d.subject_id and s.active
 where d.user_id=auth.uid() and ups_private.can_access_grading_v1()
 and exists(select 1 from public.user_roles ur where ur.user_id=auth.uid() and ur.role='teacher')
$$;
create or replace function public.ups_super_admin_department_subjects_v1(p_teacher uuid,p_changes jsonb default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare change record; current_access boolean; result jsonb;
begin
 if auth.uid() is null or not coalesce(ups_private.can_access_grading_v1(),false)
 or not exists(select 1 from public.user_roles ur where ur.user_id=auth.uid() and ur.role='super_admin')
 or not exists(select 1 from public.ups_super_admin_teacher_accounts_v1() t where t.user_id=p_teacher and t.profile_active)
 then raise exception 'Active Super Admin and teacher account required' using errcode='42501'; end if;
 if p_changes is not null then
  if jsonb_typeof(p_changes)<>'array' or jsonb_array_length(p_changes) not between 1 and 100 then raise exception 'Invalid department changes'; end if;
  perform 1 from public.profiles where id=p_teacher and is_active for update;
  if not found then raise exception 'Teacher account no longer active'; end if;
  for change in select * from jsonb_to_recordset(p_changes) x(subject_id uuid,assigned boolean,was_assigned boolean) loop
   if change.subject_id is null or change.assigned is null or change.was_assigned is null or change.assigned=change.was_assigned
   or not exists(select 1 from public.subjects s where s.id=change.subject_id and s.active) then raise exception 'Invalid subject'; end if;
   select exists(select 1 from ups_private.department_head_subjects d where d.user_id=p_teacher and d.subject_id=change.subject_id) into current_access;
   if current_access is distinct from change.was_assigned then raise exception 'Department assignments changed. Reload and try again.'; end if;
   if change.assigned then insert into ups_private.department_head_subjects(user_id,subject_id) values(p_teacher,change.subject_id);
   else delete from ups_private.department_head_subjects where user_id=p_teacher and subject_id=change.subject_id; end if;
  end loop;
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('subject_id',s.id,'code',s.code,'name',s.name,'assigned',exists(select 1 from ups_private.department_head_subjects d where d.user_id=p_teacher and d.subject_id=s.id)) order by s.name),'[]'::jsonb) into result from public.subjects s where s.active;
 return result;
end $$;
CREATE OR REPLACE FUNCTION public.ups_department_attainment_analysis_v1(p_term text, p_exam text, p_subject text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 if auth.uid() is null or auth.role() is distinct from 'authenticated'
  or not coalesce(ups_private.can_access_grading_v1(),false)
  or not exists(select 1 from public.user_roles ur where ur.user_id=auth.uid() and ur.role='teacher')
  or not exists(select 1 from ups_private.department_head_subjects d join public.subjects s on s.id=d.subject_id and s.active where d.user_id=auth.uid() and (p_subject is null or s.code=p_subject))
 then raise exception 'Assigned department access required' using errcode='42501'; end if;
 if p_term is null or p_term not in ('TERM_1','TERM_2','TERM_3')
  or p_exam is null or p_exam not in ('ST1','ST2','TERM_EXAM')
 then raise exception 'Select a valid term and assessment'; end if;

 with offerings as (
  select cs.id,cs.class_id,cs.academic_year_id,c.grade_level,c.section_name,s.code,s.name
  from public.class_subjects cs
  join public.classes c on c.id=cs.class_id and c.is_active
  join public.academic_years y on y.id=cs.academic_year_id and y.is_active
  join public.subjects s on s.id=cs.subject_id and s.active
  where exists(select 1 from ups_private.department_head_subjects d where d.user_id=auth.uid() and d.subject_id=s.id) and cs.active and c.grade_level between 1 and 12 and c.section_name not ilike '%sandbox%'
 ), candidates as (
  select st.id,e.class_id,o.code,a.mape_component_code,
   100.0*ss.score/a.max_score as pct,
   row_number() over(partition by st.id,e.class_id,o.code order by
     case a.mape_component_code when 'MUSIC' then 0 when 'ARTS' then 1 else 2 end,
     a.id,ss.id) as shared_rank
  from offerings o
  join public.grading_periods gp on gp.academic_year_id=o.academic_year_id and gp.code=p_term
   and gp.grade_band=case when o.grade_level>=11 then 'SHS' else 'G1_10' end
  join public.assessments a on a.class_subject_id=o.id and a.grading_period_id=gp.id
   and a.active and a.assessment_code=p_exam and a.max_score>0
  join public.student_scores ss on ss.assessment_id=a.id and ss.score>=0 and ss.score<=a.max_score
  join public.student_subject_enrollments sse on sse.id=ss.student_subject_enrollment_id and sse.active
   and sse.class_subject_id=o.id and sse.teaching_group_id is not distinct from a.teaching_group_id
  join public.student_enrollments e on e.id=sse.student_enrollment_id and e.class_id=o.class_id
   and e.academic_year_id=o.academic_year_id and e.status='active' and e.effective_to is null
  join public.students st on st.id=e.student_id and st.status='active'
  where p_subject is null or o.code=p_subject
 ), subject_scores as (
  select id,class_id,code,avg(pct) pct
  from candidates where code<>'MAPE' or shared_rank=1 group by id,class_id,code
 ), scores as (
  select id,class_id,avg(pct) pct,count(*) subjects
  from subject_scores group by id,class_id
 ), student_rows as (
  select st.full_name name,c.grade_level grade,c.section_name section,
   st.gender,st.arab_classification arab,
   n.nationality,
   round(sc.pct,2) percent,sc.subjects,
   case when sc.pct>=75 then 'above' when sc.pct>=65 then 'minimum' else 'below' end band
  from scores sc join public.students st on st.id=sc.id join public.classes c on c.id=sc.class_id
  left join ups_private.student_nationalities n on n.student_id=st.id
 ), subject_options as (
  select code,min(name) name from offerings group by code
 )
 select jsonb_build_object(
   'subjects', coalesce((select jsonb_agg(to_jsonb(q) order by q.name) from subject_options q),'[]'),
   'rows', coalesce((select jsonb_agg(to_jsonb(r) order by r.grade,r.section,r.name) from student_rows r),'[]')
 ) into result;
 return result;
end
$function$
;
revoke all on function public.ups_my_department_subjects_v1() from public,anon;
revoke all on function public.ups_super_admin_department_subjects_v1(uuid,jsonb) from public,anon;
revoke all on function public.ups_department_attainment_analysis_v1(text,text,text) from public,anon;
grant execute on function public.ups_my_department_subjects_v1() to authenticated;
grant execute on function public.ups_super_admin_department_subjects_v1(uuid,jsonb) to authenticated;
grant execute on function public.ups_department_attainment_analysis_v1(text,text,text) to authenticated;
commit;