begin;
CREATE OR REPLACE FUNCTION public.ups_admin_attainment_analysis_v1(p_term text, p_exam text, p_subject text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 if auth.uid() is null or auth.role() is distinct from 'authenticated'
  or not coalesce(ups_private.can_access_grading_v1(),false)
  or not coalesce(ups_private.is_active_grade_admin_v1(),false)
 then raise exception 'Administrator access required' using errcode='42501'; end if;
 if p_term is null or p_term not in ('TERM_1','TERM_2','TERM_3')
  or p_exam is null or p_exam not in ('ST1','ST2','TERM_EXAM')
 then raise exception 'Select a valid term and assessment'; end if;

 with offerings as (
  select cs.id,cs.class_id,cs.academic_year_id,c.grade_level,c.section_name,s.code,s.name
  from public.class_subjects cs
  join public.classes c on c.id=cs.class_id and c.is_active
  join public.academic_years y on y.id=cs.academic_year_id and y.is_active
  join public.subjects s on s.id=cs.subject_id and s.active
  where cs.active and c.grade_level between 1 and 12 and c.section_name not ilike '%sandbox%'
 ), candidates as (
  select st.id,e.class_id,o.code,a.assessment_code exam,a.mape_component_code,
   100.0*ss.score/a.max_score as pct,
   row_number() over(partition by st.id,e.class_id,o.code,a.assessment_code order by
     case a.mape_component_code when 'MUSIC' then 0 when 'ARTS' then 1 else 2 end,
     a.id,ss.id) as shared_rank
  from offerings o
  join public.grading_periods gp on gp.academic_year_id=o.academic_year_id and gp.code=p_term
   and gp.grade_band=case when o.grade_level>=11 then 'SHS' else 'G1_10' end
  join public.assessments a on a.class_subject_id=o.id and a.grading_period_id=gp.id
   and a.active and a.assessment_code in ('ST1','ST2','TERM_EXAM') and a.max_score>0
  join public.student_scores ss on ss.assessment_id=a.id and ss.score>=0 and ss.score<=a.max_score
  join public.student_subject_enrollments sse on sse.id=ss.student_subject_enrollment_id and sse.active
   and sse.class_subject_id=o.id and sse.teaching_group_id is not distinct from a.teaching_group_id
  join public.student_enrollments e on e.id=sse.student_enrollment_id and e.class_id=o.class_id
   and e.academic_year_id=o.academic_year_id and e.status='active' and e.effective_to is null
  join public.students st on st.id=e.student_id and st.status='active'
  where p_subject is null or o.code=p_subject
 ), subject_scores as (
  select id,class_id,code,exam,avg(pct) pct
  from candidates where code<>'MAPE' or shared_rank=1 group by id,class_id,code,exam
 ), scores as (
  select id,class_id,exam,avg(pct) pct,count(*) subjects
  from subject_scores group by id,class_id,exam
 ), student_rows as (
  select st.full_name name,c.grade_level grade,c.section_name section,
   st.gender,st.arab_classification arab,
   n.nationality,
   round(sc.pct,2) percent,sc.subjects,
   case when sc.pct>=75 then 'above' when sc.pct>=65 then 'minimum' else 'below' end band
  from scores sc join public.students st on st.id=sc.id join public.classes c on c.id=sc.class_id
  left join ups_private.student_nationalities n on n.student_id=st.id
  where sc.exam=p_exam
 ), class_trend as (
  select sc.class_id,sc.exam,g.mode,g.grp as group_name,round(avg(sc.pct),2) average,count(*) students
  from scores sc join public.students st on st.id=sc.id
  cross join lateral (values ('','All'),('gender',case when btrim(st.gender) in ('Male','Female') then btrim(st.gender) else 'Not recorded' end),('arab',case when btrim(st.arab_classification) in ('Arab','Non-Arab') then btrim(st.arab_classification) else 'Not recorded' end)) g(mode,grp)
  group by sc.class_id,sc.exam,g.mode,g.grp
 ), trend_classes as (
  select distinct o.class_id,o.grade_level grade,o.section_name section from offerings o where p_subject is null or o.code=p_subject
 ), subject_options as (
  select code,min(name) name from offerings group by code
 )
 select jsonb_build_object(
   'subjects', coalesce((select jsonb_agg(to_jsonb(q) order by q.name) from subject_options q),'[]'),
   'grades', coalesce((select jsonb_agg(g.grade_level order by g.grade_level) from (select distinct o.grade_level from offerings o where p_subject is null or o.code=p_subject) g),'[]'),
   'rows', coalesce((select jsonb_agg(to_jsonb(r) order by r.grade,r.section,r.name) from student_rows r),'[]'),
   'trend_classes', coalesce((select jsonb_agg(to_jsonb(c) order by c.grade,c.section,c.class_id) from trend_classes c),'[]'),
   'class_trend', coalesce((select jsonb_agg(to_jsonb(t) order by t.class_id,t.exam,t.mode,t.group_name) from class_trend t),'[]')
 ) into result;
 return result;
end
$function$
;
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
  select st.id,e.class_id,o.code,a.assessment_code exam,a.mape_component_code,
   100.0*ss.score/a.max_score as pct,
   row_number() over(partition by st.id,e.class_id,o.code,a.assessment_code order by
     case a.mape_component_code when 'MUSIC' then 0 when 'ARTS' then 1 else 2 end,
     a.id,ss.id) as shared_rank
  from offerings o
  join public.grading_periods gp on gp.academic_year_id=o.academic_year_id and gp.code=p_term
   and gp.grade_band=case when o.grade_level>=11 then 'SHS' else 'G1_10' end
  join public.assessments a on a.class_subject_id=o.id and a.grading_period_id=gp.id
   and a.active and a.assessment_code in ('ST1','ST2','TERM_EXAM') and a.max_score>0
  join public.student_scores ss on ss.assessment_id=a.id and ss.score>=0 and ss.score<=a.max_score
  join public.student_subject_enrollments sse on sse.id=ss.student_subject_enrollment_id and sse.active
   and sse.class_subject_id=o.id and sse.teaching_group_id is not distinct from a.teaching_group_id
  join public.student_enrollments e on e.id=sse.student_enrollment_id and e.class_id=o.class_id
   and e.academic_year_id=o.academic_year_id and e.status='active' and e.effective_to is null
  join public.students st on st.id=e.student_id and st.status='active'
  where p_subject is null or o.code=p_subject
 ), subject_scores as (
  select id,class_id,code,exam,avg(pct) pct
  from candidates where code<>'MAPE' or shared_rank=1 group by id,class_id,code,exam
 ), scores as (
  select id,class_id,exam,avg(pct) pct,count(*) subjects
  from subject_scores group by id,class_id,exam
 ), student_rows as (
  select st.full_name name,c.grade_level grade,c.section_name section,
   st.gender,st.arab_classification arab,
   n.nationality,
   round(sc.pct,2) percent,sc.subjects,
   case when sc.pct>=75 then 'above' when sc.pct>=65 then 'minimum' else 'below' end band
  from scores sc join public.students st on st.id=sc.id join public.classes c on c.id=sc.class_id
  left join ups_private.student_nationalities n on n.student_id=st.id
  where sc.exam=p_exam
 ), class_trend as (
  select sc.class_id,sc.exam,g.mode,g.grp as group_name,round(avg(sc.pct),2) average,count(*) students
  from scores sc join public.students st on st.id=sc.id
  cross join lateral (values ('','All'),('gender',case when btrim(st.gender) in ('Male','Female') then btrim(st.gender) else 'Not recorded' end),('arab',case when btrim(st.arab_classification) in ('Arab','Non-Arab') then btrim(st.arab_classification) else 'Not recorded' end)) g(mode,grp)
  group by sc.class_id,sc.exam,g.mode,g.grp
 ), trend_classes as (
  select distinct o.class_id,o.grade_level grade,o.section_name section from offerings o where p_subject is null or o.code=p_subject
 ), subject_options as (
  select code,min(name) name from offerings group by code
 )
 select jsonb_build_object(
   'subjects', coalesce((select jsonb_agg(to_jsonb(q) order by q.name) from subject_options q),'[]'),
   'grades', coalesce((select jsonb_agg(g.grade_level order by g.grade_level) from (select distinct o.grade_level from offerings o where p_subject is null or o.code=p_subject) g),'[]'),
   'rows', coalesce((select jsonb_agg(to_jsonb(r) order by r.grade,r.section,r.name) from student_rows r),'[]'),
   'trend_classes', coalesce((select jsonb_agg(to_jsonb(c) order by c.grade,c.section,c.class_id) from trend_classes c),'[]'),
   'class_trend', coalesce((select jsonb_agg(to_jsonb(t) order by t.class_id,t.exam,t.mode,t.group_name) from class_trend t),'[]')
 ) into result;
 return result;
end
$function$
;
commit;