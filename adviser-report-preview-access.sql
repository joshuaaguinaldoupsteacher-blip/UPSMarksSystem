CREATE OR REPLACE FUNCTION public.ups_student_report_card_v1(p_class_id uuid, p_student_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  report jsonb;
begin
  if auth.uid() is null or auth.role() <> 'authenticated'
     or not coalesce(ups_private.can_access_grading_v1(), false)
     or not (coalesce(ups_private.is_active_grade_admin_v1(), false) or exists (
       select 1 from ups_private.observed_values_advisers a
       join public.classes c on c.id=a.class_id and c.is_active
       where a.adviser_id=auth.uid() and a.class_id=p_class_id
     )) then
    raise exception 'Class access denied' using errcode = '42501';
  end if;

  with learner as (
    select se.id enrollment_id, st.id student_id, st.full_name, st.gender, st.arab_classification, c.grade_level,
           c.section_name, y.label school_year, y.id academic_year_id
    from public.student_enrollments se
    join public.students st on st.id = se.student_id
    join public.classes c on c.id = se.class_id
    join public.academic_years y on y.id = se.academic_year_id
    where se.class_id = p_class_id and se.student_id = p_student_id
      and se.status = 'active' and se.effective_to is null and st.status = 'active' and c.is_active
    order by y.start_date desc
    limit 1
  ), periods as (
    select gp.id, gp.code, gp.period_order
    from learner l join public.grading_periods gp on gp.academic_year_id = l.academic_year_id
    where gp.grade_band = case when l.grade_level >= 11 then 'SHS' else 'G1_10' end
      and gp.code in ('TERM_1', 'TERM_2', 'TERM_3')
  ), subjects as (
    select sse.id subject_enrollment_id, cs.id class_subject_id, sse.teaching_group_id,
      s.code subject_code,
      case when s.code in ('ARABIC', 'ISLAMIC') then concat(
        s.name, case
          when tg.group_name is not null then ' - ' || tg.group_name
          when l.arab_classification = 'Arab' then ' - Arabs'
          when l.arab_classification = 'Non-Arab' then ' - Non-Arabs'
        end)
      else s.name end subject_name
    from learner l
    join public.student_subject_enrollments sse on sse.student_enrollment_id = l.enrollment_id and sse.active
    join public.class_subjects cs on cs.id = sse.class_subject_id and cs.active and cs.class_id = p_class_id
    join public.subjects s on s.id = cs.subject_id and s.active
    left join public.teaching_groups tg on tg.id = sse.teaching_group_id and tg.class_subject_id = cs.id
  ), grades as (
    select s.subject_code, s.subject_name, p.code period, sg.transmuted_grade grade,
      case when s.subject_code = 'MAPE' then (
        select jsonb_object_agg(m.mape_component_code, m.transmuted_grade)
        from public.mape_component_term_grades m
        where m.student_subject_enrollment_id = s.subject_enrollment_id and m.grading_period_id = p.id
          and m.transmuted_grade is not null
      ) end components
    from subjects s
    cross join periods p
    join public.grade_submissions gs on gs.class_subject_id = s.class_subject_id and gs.grading_period_id = p.id
      and gs.teaching_group_id is not distinct from s.teaching_group_id and gs.status = 'approved'
    join public.student_grades sg on sg.student_subject_enrollment_id = s.subject_enrollment_id and sg.grading_period_id = p.id
      and sg.finalized_at is not null and sg.transmuted_grade is not null
  )
  select jsonb_build_object(
    'name', l.full_name, 'gender', l.gender, 'grade', l.grade_level,
    'section', l.section_name, 'year', l.school_year,
    'age', (select extract(year from age((now() at time zone 'Asia/Dubai')::date, bd.date_of_birth))::integer from ups_private.student_birth_dates bd where bd.student_id=l.student_id and bd.date_of_birth <= (now() at time zone 'Asia/Dubai')::date),
    'esis_number', (select en.esis_number from ups_private.student_esis_numbers en where en.student_id=l.student_id),
    'periods', (select coalesce(jsonb_agg(p.code order by p.period_order), '[]') from periods p),
    'grades', (select coalesce(jsonb_agg(to_jsonb(g)), '[]') from grades g),
    'subjects', (select coalesce(jsonb_agg(jsonb_build_object(
      'subject_code', s.subject_code, 'subject_name', s.subject_name
    )), '[]') from subjects s),
    'observedValues', (select coalesce(jsonb_object_agg(p.code, ov.ratings), '{}')
      from periods p join ups_private.learner_observed_values ov
        on ov.grading_period_id = p.id and ov.enrollment_id = l.enrollment_id),
    'expectedSubjects', (select count(*) from subjects)
  ) into report
  from learner l;

  if report is null then
    raise exception 'Student was not found in this class';
  end if;
  return report;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.ups_student_report_roster_v1(p_class_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id uuid, label text, grade_level smallint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with accessible as (
    select c.id, c.grade_level, c.section_name
    from public.classes c
    where c.is_active and c.grade_level between 1 and 12
      and auth.uid() is not null and auth.role() = 'authenticated'
      and coalesce(ups_private.can_access_grading_v1(), false)
      and (coalesce(ups_private.is_active_grade_admin_v1(), false) or exists (
        select 1 from ups_private.observed_values_advisers a
        where a.adviser_id=auth.uid() and a.class_id=c.id
      ))
  )
  select c.id, 'Grade ' || c.grade_level || ' ' || c.section_name, c.grade_level
  from accessible c where p_class_id is null
  union all
  select distinct st.id, st.full_name, c.grade_level
  from accessible c
  join public.student_enrollments se on se.class_id = c.id
  join public.students st on st.id = se.student_id
  where c.id = p_class_id and se.status = 'active' and se.effective_to is null and st.status = 'active'
  order by 3, 2;
$function$
;
revoke execute on function public.ups_student_report_card_v1(uuid,uuid),public.ups_student_report_roster_v1(uuid) from public,anon;
grant execute on function public.ups_student_report_card_v1(uuid,uuid),public.ups_student_report_roster_v1(uuid) to authenticated,service_role;