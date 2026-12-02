CREATE OR REPLACE FUNCTION public.has_role(_user_id uuid, _role app_role)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT (
    _user_id = auth.uid() OR auth.role() = 'service_role'
    OR EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = auth.uid() AND role = 'admin')
  ) AND EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = _role)
$$;

CREATE OR REPLACE FUNCTION public.is_app_admin(_user_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT (
    _user_id = auth.uid() OR auth.role() = 'service_role'
    OR EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = auth.uid() AND role = 'admin')
  ) AND EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = 'admin')
$$;

CREATE OR REPLACE FUNCTION public.app_blocked(_user_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT (_user_id = auth.uid() OR auth.role() = 'service_role')
    AND NOT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = 'admin')
    AND (
      COALESCE((SELECT maintenance_mode FROM public.app_settings WHERE id = 1), false)
      OR EXISTS (SELECT 1 FROM public.account_suspensions s WHERE s.user_id = _user_id AND s.suspended_until > now())
    )
$$;

CREATE OR REPLACE FUNCTION public.is_enrolled(_classroom_id uuid, _user_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT (_user_id = auth.uid() OR auth.role() = 'service_role') AND (
    EXISTS (SELECT 1 FROM public.enrollments WHERE classroom_id = _classroom_id AND user_id = _user_id)
    OR EXISTS (SELECT 1 FROM public.classrooms WHERE id = _classroom_id AND owner_id = _user_id))
$$;

CREATE OR REPLACE FUNCTION public.teaches_student(_student_id uuid, _teacher_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT (_teacher_id = auth.uid() OR _student_id = auth.uid() OR auth.role() = 'service_role') AND EXISTS (
    SELECT 1 FROM public.enrollments e JOIN public.classrooms c ON c.id = e.classroom_id
    WHERE e.user_id = _student_id AND c.owner_id = _teacher_id)
$$;

CREATE OR REPLACE FUNCTION public.assignment_classroom(_assignment_id uuid)
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT a.classroom_id FROM public.class_assignments a
  WHERE a.id = _assignment_id AND (
    auth.role() = 'service_role'
    OR EXISTS (SELECT 1 FROM public.enrollments e WHERE e.classroom_id = a.classroom_id AND e.user_id = auth.uid())
    OR EXISTS (SELECT 1 FROM public.classrooms c WHERE c.id = a.classroom_id AND c.owner_id = auth.uid()))
$$;

CREATE OR REPLACE FUNCTION public.doc_role_for(_doc_id uuid, _user_id uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT ds.role FROM public.doc_shares ds
  WHERE (_user_id = auth.uid() OR auth.role() = 'service_role')
    AND ds.doc_id = _doc_id
    AND lower(ds.shared_with_email) = lower(coalesce((
      SELECT email FROM auth.users WHERE id = _user_id AND email_confirmed_at IS NOT NULL), ''))
  LIMIT 1
$$;

REVOKE EXECUTE ON FUNCTION public.doc_role_for(uuid, uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.doc_role_for(uuid, uuid) TO authenticated, service_role;

-- Grades can't be forged on insert
CREATE OR REPLACE FUNCTION public.protect_submission_grade_fields()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  IF NEW.student_id = auth.uid() AND NOT COALESCE(public.owns_classroom(public.assignment_classroom(NEW.assignment_id), auth.uid()), false) THEN
    IF TG_OP = 'INSERT' THEN
      NEW.score := NULL;
      NEW.criteria_scores := '{}'::jsonb;
      NEW.teacher_feedback := NULL;
      NEW.ai_feedback_draft := NULL;
      NEW.returned_at := NULL;
      IF NEW.grade_status NOT IN ('unsubmitted', 'submitted') THEN
        NEW.grade_status := CASE WHEN NEW.submitted_at IS NULL THEN 'unsubmitted' ELSE 'submitted' END;
      END IF;
    ELSIF NEW.score IS DISTINCT FROM OLD.score
       OR NEW.criteria_scores IS DISTINCT FROM OLD.criteria_scores
       OR NEW.teacher_feedback IS DISTINCT FROM OLD.teacher_feedback
       OR NEW.ai_feedback_draft IS DISTINCT FROM OLD.ai_feedback_draft THEN
      RAISE EXCEPTION 'Cannot modify grading fields';
    END IF;
  END IF;
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS submissions_protect_grades_insert ON public.submissions;
CREATE TRIGGER submissions_protect_grades_insert BEFORE INSERT ON public.submissions
  FOR EACH ROW EXECUTE FUNCTION public.protect_submission_grade_fields();

-- App settings: no open table read
CREATE OR REPLACE FUNCTION public.app_settings_public()
RETURNS SETOF public.app_settings LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT * FROM public.app_settings WHERE id = 1
$$;
REVOKE EXECUTE ON FUNCTION public.app_settings_public() FROM public, anon;
GRANT EXECUTE ON FUNCTION public.app_settings_public() TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.get_app_settings()
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT jsonb_build_object(
    'maintenance_mode', maintenance_mode, 'maintenance_message', maintenance_message,
    'banner_message', banner_message, 'banner_tone', banner_tone,
    'ai_enabled', ai_enabled, 'packs_enabled', packs_enabled, 'trading_enabled', trading_enabled,
    'social_posting_enabled', social_posting_enabled, 'doc_sharing_enabled', doc_sharing_enabled,
    'free_daily_ai_limit', free_daily_ai_limit)
  FROM public.app_settings WHERE id = 1
$$;
REVOKE EXECUTE ON FUNCTION public.get_app_settings() FROM public;
GRANT EXECUTE ON FUNCTION public.get_app_settings() TO anon, authenticated, service_role;

DO $$
DECLARE p record; q text; c text;
BEGIN
  FOR p IN SELECT * FROM pg_policies WHERE schemaname = 'public'
    AND (coalesce(qual,'') LIKE '%FROM app_settings%' OR coalesce(with_check,'') LIKE '%FROM app_settings%')
    AND tablename <> 'app_settings'
  LOOP
    IF p.with_check IS NOT NULL THEN
      c := replace(p.with_check, 'FROM app_settings', 'FROM public.app_settings_public() app_settings');
      EXECUTE format('ALTER POLICY %I ON public.%I WITH CHECK (%s)', p.policyname, p.tablename, c);
    END IF;
    IF p.qual IS NOT NULL THEN
      q := replace(p.qual, 'FROM app_settings', 'FROM public.app_settings_public() app_settings');
      EXECUTE format('ALTER POLICY %I ON public.%I USING (%s)', p.policyname, p.tablename, q);
    END IF;
  END LOOP;
END $$;

DROP POLICY IF EXISTS "Everyone reads app settings" ON public.app_settings;
CREATE POLICY "Admins read app settings" ON public.app_settings FOR SELECT TO authenticated
  USING ((select public.is_app_admin((select auth.uid()))));