-- ==============================================================================
-- CLASSORA / LECTRA LEDGER: SUPABASE POSTGRESQL SCHEMA & ROW LEVEL SECURITY (RLS)
-- ==============================================================================

-- Enable UUID extension
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- 1. USER PROFILES
CREATE TABLE IF NOT EXISTS public.profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email TEXT UNIQUE NOT NULL,
  full_name TEXT NOT NULL,
  role TEXT NOT NULL CHECK (role IN ('professor', 'student')) DEFAULT 'student',
  created_at TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE public.profiles DROP CONSTRAINT IF EXISTS profiles_role_check;
ALTER TABLE public.profiles
  ADD CONSTRAINT profiles_role_check CHECK (role IN ('professor', 'student', 'pending'));

CREATE TABLE IF NOT EXISTS public.professor_signup_requests (
  user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email TEXT NOT NULL,
  full_name TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  reviewed_at TIMESTAMPTZ,
  reviewed_by UUID REFERENCES auth.users(id)
);

-- 2. COURSES (Owned by Professor's Google Account)
CREATE TABLE IF NOT EXISTS public.courses (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  professor_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  course_code TEXT NOT NULL,
  course_name TEXT NOT NULL,
  semester TEXT NOT NULL,
  section TEXT,
  join_code TEXT UNIQUE NOT NULL,
  min_attendance_pct NUMERIC(5,2) DEFAULT 75.00,
  medical_leave_rule TEXT CHECK (medical_leave_rule IN ('credit_present', 'exempt_denominator', 'record_only')) DEFAULT 'credit_present',
  is_archived BOOLEAN DEFAULT FALSE,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 3. COURSE ENROLLMENTS (Student Roster per Course)
CREATE TABLE IF NOT EXISTS public.enrollments (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  course_id UUID NOT NULL REFERENCES public.courses(id) ON DELETE CASCADE,
  student_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  roll_number TEXT NOT NULL,
  enrollment_number TEXT NOT NULL,
  student_name TEXT NOT NULL,
  student_email TEXT,
  effective_from_date DATE NOT NULL DEFAULT CURRENT_DATE,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE(course_id, roll_number),
  UNIQUE(course_id, enrollment_number)
);

-- 4. ATTENDANCE SESSIONS (Supports multiple slots & weights per day)
CREATE TABLE IF NOT EXISTS public.attendance_sessions (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  course_id UUID NOT NULL REFERENCES public.courses(id) ON DELETE CASCADE,
  session_date DATE NOT NULL,
  slot_label TEXT NOT NULL DEFAULT 'Lecture 1',
  session_type TEXT CHECK (session_type IN ('lecture', 'lab', 'double_period', 'extra')) DEFAULT 'lecture',
  weight NUMERIC(3,1) NOT NULL DEFAULT 1.0,
  topic_covered TEXT,
  created_by UUID REFERENCES public.profiles(id),
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 5. ATTENDANCE RECORDS (With Original Status & Idempotency Key)
CREATE TABLE IF NOT EXISTS public.attendance_records (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  session_id UUID NOT NULL REFERENCES public.attendance_sessions(id) ON DELETE CASCADE,
  enrollment_id UUID NOT NULL REFERENCES public.enrollments(id) ON DELETE CASCADE,
  status TEXT NOT NULL CHECK (status IN ('P', 'A', 'M', 'DL', 'NA')) DEFAULT 'P',
  original_status TEXT CHECK (original_status IN ('P', 'A', 'M', 'DL', 'NA')),
  remarks TEXT,
  client_mutation_id UUID,
  updated_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE(session_id, enrollment_id)
);

-- 6. BULK MEDICAL & DUTY LEAVES
CREATE TABLE IF NOT EXISTS public.leave_grants (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  course_id UUID NOT NULL REFERENCES public.courses(id) ON DELETE CASCADE,
  enrollment_id UUID NOT NULL REFERENCES public.enrollments(id) ON DELETE CASCADE,
  leave_type TEXT NOT NULL CHECK (leave_type IN ('M', 'DL')),
  start_date DATE NOT NULL,
  end_date DATE NOT NULL,
  reason TEXT,
  document_url TEXT,
  approved_by UUID REFERENCES public.profiles(id),
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 7. ASSESSMENT GROUPS (For "Best K of N" or Scaled Rules)
CREATE TABLE IF NOT EXISTS public.assessment_groups (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  course_id UUID NOT NULL REFERENCES public.courses(id) ON DELETE CASCADE,
  group_name TEXT NOT NULL,
  rule_type TEXT NOT NULL CHECK (rule_type IN ('sum', 'average', 'best_of_k')) DEFAULT 'sum',
  best_k_count INT DEFAULT 2,
  max_group_weight NUMERIC(5,2) NOT NULL DEFAULT 10.00
);

-- 8. ASSESSMENTS (Individual Quizzes, Tests, Assignments)
CREATE TABLE IF NOT EXISTS public.assessments (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  course_id UUID NOT NULL REFERENCES public.courses(id) ON DELETE CASCADE,
  group_id UUID REFERENCES public.assessment_groups(id) ON DELETE SET NULL,
  title TEXT NOT NULL,
  max_marks NUMERIC(5,2) NOT NULL,
  is_published BOOLEAN DEFAULT FALSE,
  assessment_date DATE DEFAULT CURRENT_DATE,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 9. ASSESSMENT SCORES (Distinguishes 'AB' Absent from 0)
CREATE TABLE IF NOT EXISTS public.assessment_scores (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  assessment_id UUID NOT NULL REFERENCES public.assessments(id) ON DELETE CASCADE,
  enrollment_id UUID NOT NULL REFERENCES public.enrollments(id) ON DELETE CASCADE,
  marks_obtained NUMERIC(5,2),
  is_absent BOOLEAN DEFAULT FALSE,
  remarks TEXT,
  client_mutation_id UUID,
  updated_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE(assessment_id, enrollment_id)
);

-- 10. CORRECTION REQUESTS (Student Dispute Tickets)
CREATE TABLE IF NOT EXISTS public.correction_requests (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  course_id UUID NOT NULL REFERENCES public.courses(id) ON DELETE CASCADE,
  enrollment_id UUID NOT NULL REFERENCES public.enrollments(id) ON DELETE CASCADE,
  target_type TEXT NOT NULL CHECK (target_type IN ('attendance', 'assessment')),
  target_id UUID NOT NULL,
  student_message TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('pending', 'approved', 'rejected')) DEFAULT 'pending',
  professor_note TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  resolved_at TIMESTAMPTZ
);

-- 11. AUDIT LOGS
CREATE TABLE IF NOT EXISTS public.audit_logs (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  course_id UUID NOT NULL REFERENCES public.courses(id) ON DELETE CASCADE,
  actor_id UUID REFERENCES public.profiles(id),
  entity_type TEXT NOT NULL,
  entity_id UUID NOT NULL,
  old_value JSONB,
  new_value JSONB,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- ==============================================================================
-- ROW LEVEL SECURITY (RLS) POLICIES
-- ==============================================================================

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.professor_signup_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.courses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.enrollments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.leave_grants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.assessment_groups ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.assessments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.assessment_scores ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.correction_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;

  CREATE INDEX IF NOT EXISTS courses_professor_id_idx ON public.courses (professor_id);
  CREATE UNIQUE INDEX IF NOT EXISTS courses_join_code_normalized_idx
    ON public.courses (upper(btrim(join_code)));
  CREATE INDEX IF NOT EXISTS enrollments_student_user_id_idx ON public.enrollments (student_user_id);
  CREATE UNIQUE INDEX IF NOT EXISTS enrollments_course_student_unique_idx
    ON public.enrollments (course_id, student_user_id)
    WHERE student_user_id IS NOT NULL;
  CREATE INDEX IF NOT EXISTS attendance_sessions_course_id_idx ON public.attendance_sessions (course_id);
  CREATE INDEX IF NOT EXISTS attendance_records_enrollment_id_idx ON public.attendance_records (enrollment_id);
  CREATE INDEX IF NOT EXISTS leave_grants_course_enrollment_idx ON public.leave_grants (course_id, enrollment_id);
  CREATE INDEX IF NOT EXISTS assessment_groups_course_id_idx ON public.assessment_groups (course_id);
  CREATE INDEX IF NOT EXISTS assessments_course_id_idx ON public.assessments (course_id);
  CREATE INDEX IF NOT EXISTS assessment_scores_enrollment_id_idx ON public.assessment_scores (enrollment_id);
  CREATE INDEX IF NOT EXISTS correction_requests_course_enrollment_idx ON public.correction_requests (course_id, enrollment_id);
  CREATE INDEX IF NOT EXISTS audit_logs_course_id_idx ON public.audit_logs (course_id);

  CREATE SCHEMA IF NOT EXISTS private;
  REVOKE ALL ON SCHEMA private FROM PUBLIC, anon, authenticated;
  GRANT USAGE ON SCHEMA private TO authenticated;

  CREATE OR REPLACE FUNCTION private.handle_new_auth_user()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = ''
  AS $$
  DECLARE
    requested_role TEXT := COALESCE(NEW.raw_user_meta_data ->> 'requested_role', 'student');
    account_name TEXT := COALESCE(
      NULLIF(BTRIM(NEW.raw_user_meta_data ->> 'full_name'), ''),
      NULLIF(SPLIT_PART(COALESCE(NEW.email, ''), '@', 1), ''),
      'ClassOra User'
    );
  BEGIN
    INSERT INTO public.profiles (id, email, full_name, role)
    VALUES (
      NEW.id,
      NEW.email,
      account_name,
      CASE WHEN requested_role = 'professor' THEN 'pending' ELSE 'student' END
    )
    ON CONFLICT (id) DO NOTHING;

    IF requested_role = 'professor' THEN
      INSERT INTO public.professor_signup_requests (user_id, email, full_name)
      VALUES (NEW.id, NEW.email, account_name)
      ON CONFLICT (user_id) DO NOTHING;
    END IF;

    RETURN NEW;
  END;
  $$;

  REVOKE ALL ON FUNCTION private.handle_new_auth_user() FROM PUBLIC, anon, authenticated;
  DROP TRIGGER IF EXISTS classora_on_auth_user_created ON auth.users;
  CREATE TRIGGER classora_on_auth_user_created
    AFTER INSERT ON auth.users
    FOR EACH ROW EXECUTE FUNCTION private.handle_new_auth_user();

  CREATE OR REPLACE FUNCTION private.has_role(required_role TEXT)
  RETURNS BOOLEAN
  LANGUAGE SQL
  STABLE
  SECURITY DEFINER
  SET search_path = ''
  AS $$
    SELECT EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = (SELECT auth.uid())
        AND p.role = required_role
    );
  $$;

  CREATE OR REPLACE FUNCTION private.owns_course(target_course_id UUID)
  RETURNS BOOLEAN
  LANGUAGE SQL
  STABLE
  SECURITY DEFINER
  SET search_path = ''
  AS $$
    SELECT EXISTS (
      SELECT 1 FROM public.courses c
      WHERE c.id = target_course_id
        AND c.professor_id = (SELECT auth.uid())
    );
  $$;

  CREATE OR REPLACE FUNCTION private.is_enrolled(target_course_id UUID)
  RETURNS BOOLEAN
  LANGUAGE SQL
  STABLE
  SECURITY DEFINER
  SET search_path = ''
  AS $$
    SELECT EXISTS (
      SELECT 1 FROM public.enrollments e
      WHERE e.course_id = target_course_id
        AND e.student_user_id = (SELECT auth.uid())
    );
  $$;

  CREATE OR REPLACE FUNCTION private.owns_enrollment(target_enrollment_id UUID)
  RETURNS BOOLEAN
  LANGUAGE SQL
  STABLE
  SECURITY DEFINER
  SET search_path = ''
  AS $$
    SELECT EXISTS (
      SELECT 1 FROM public.enrollments e
      WHERE e.id = target_enrollment_id
        AND e.student_user_id = (SELECT auth.uid())
    );
  $$;

  CREATE OR REPLACE FUNCTION private.owns_session(target_session_id UUID)
  RETURNS BOOLEAN
  LANGUAGE SQL
  STABLE
  SECURITY DEFINER
  SET search_path = ''
  AS $$
    SELECT EXISTS (
      SELECT 1 FROM public.attendance_sessions s
      JOIN public.courses c ON c.id = s.course_id
      WHERE s.id = target_session_id
        AND c.professor_id = (SELECT auth.uid())
    );
  $$;

  CREATE OR REPLACE FUNCTION private.owns_assessment(target_assessment_id UUID)
  RETURNS BOOLEAN
  LANGUAGE SQL
  STABLE
  SECURITY DEFINER
  SET search_path = ''
  AS $$
    SELECT EXISTS (
      SELECT 1 FROM public.assessments a
      JOIN public.courses c ON c.id = a.course_id
      WHERE a.id = target_assessment_id
        AND c.professor_id = (SELECT auth.uid())
    );
  $$;

  CREATE OR REPLACE FUNCTION private.enrollment_matches_course(target_enrollment_id UUID, target_course_id UUID)
  RETURNS BOOLEAN
  LANGUAGE SQL
  STABLE
  SECURITY DEFINER
  SET search_path = ''
  AS $$
    SELECT EXISTS (
      SELECT 1 FROM public.enrollments e
      WHERE e.id = target_enrollment_id
        AND e.course_id = target_course_id
        AND e.student_user_id = (SELECT auth.uid())
    );
  $$;

  CREATE OR REPLACE FUNCTION private.enroll_student_by_code(
    requested_code TEXT,
    requested_roll_number TEXT,
    requested_enrollment_number TEXT,
    requested_enrollment_id UUID
  )
  RETURNS UUID
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = ''
  AS $$
  DECLARE
    current_user_id UUID := (SELECT auth.uid());
    target_course_id UUID;
    student_full_name TEXT;
    student_email TEXT;
  BEGIN
    SELECT p.full_name, p.email
    INTO student_full_name, student_email
    FROM public.profiles p
    WHERE p.id = current_user_id
      AND p.role = 'student';

    IF NOT FOUND THEN
      RAISE EXCEPTION 'A student profile is required to enroll.';
    END IF;

    SELECT c.id
    INTO target_course_id
    FROM public.courses c
    WHERE upper(btrim(c.join_code)) = upper(btrim(requested_code))
      AND c.is_archived = FALSE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'No active class matches that enrollment code.';
    END IF;

    INSERT INTO public.enrollments (
      id, course_id, student_user_id, roll_number, enrollment_number,
      student_name, student_email, effective_from_date
    )
    VALUES (
      requested_enrollment_id, target_course_id, current_user_id,
      btrim(requested_roll_number), btrim(requested_enrollment_number),
      student_full_name, student_email, CURRENT_DATE
    );

    RETURN target_course_id;
  EXCEPTION
    WHEN unique_violation THEN
      RAISE EXCEPTION 'Already enrolled, or this roll/enrollment number is already assigned in that class.';
  END;
  $$;

  REVOKE ALL ON FUNCTION private.has_role(TEXT) FROM PUBLIC, anon;
  REVOKE ALL ON FUNCTION private.owns_course(UUID) FROM PUBLIC, anon;
  REVOKE ALL ON FUNCTION private.is_enrolled(UUID) FROM PUBLIC, anon;
  REVOKE ALL ON FUNCTION private.owns_enrollment(UUID) FROM PUBLIC, anon;
  REVOKE ALL ON FUNCTION private.owns_session(UUID) FROM PUBLIC, anon;
  REVOKE ALL ON FUNCTION private.owns_assessment(UUID) FROM PUBLIC, anon;
  REVOKE ALL ON FUNCTION private.enrollment_matches_course(UUID, UUID) FROM PUBLIC, anon;
  REVOKE ALL ON FUNCTION private.enroll_student_by_code(TEXT, TEXT, TEXT, UUID) FROM PUBLIC, anon;
  GRANT EXECUTE ON FUNCTION private.has_role(TEXT) TO authenticated;
  GRANT EXECUTE ON FUNCTION private.owns_course(UUID) TO authenticated;
  GRANT EXECUTE ON FUNCTION private.is_enrolled(UUID) TO authenticated;
  GRANT EXECUTE ON FUNCTION private.owns_enrollment(UUID) TO authenticated;
  GRANT EXECUTE ON FUNCTION private.owns_session(UUID) TO authenticated;
  GRANT EXECUTE ON FUNCTION private.owns_assessment(UUID) TO authenticated;
  GRANT EXECUTE ON FUNCTION private.enrollment_matches_course(UUID, UUID) TO authenticated;
  GRANT EXECUTE ON FUNCTION private.enroll_student_by_code(TEXT, TEXT, TEXT, UUID) TO authenticated;

  CREATE OR REPLACE FUNCTION public.enroll_student_by_code(
    p_join_code TEXT,
    p_roll_number TEXT,
    p_enrollment_number TEXT,
    p_enrollment_id UUID
  )
  RETURNS UUID
  LANGUAGE SQL
  SECURITY INVOKER
  SET search_path = ''
  AS $$
    SELECT private.enroll_student_by_code(
      p_join_code, p_roll_number, p_enrollment_number, p_enrollment_id
    );
  $$;
  REVOKE ALL ON FUNCTION public.enroll_student_by_code(TEXT, TEXT, TEXT, UUID) FROM PUBLIC, anon;
  GRANT EXECUTE ON FUNCTION public.enroll_student_by_code(TEXT, TEXT, TEXT, UUID) TO authenticated;

  REVOKE ALL ON TABLE
    public.profiles, public.professor_signup_requests, public.courses, public.enrollments,
    public.attendance_sessions, public.attendance_records,
    public.leave_grants, public.assessment_groups, public.assessments,
    public.assessment_scores, public.correction_requests, public.audit_logs
  FROM anon, authenticated;
  GRANT SELECT ON public.profiles TO authenticated;
  GRANT SELECT, INSERT, UPDATE, DELETE ON
    public.courses, public.enrollments, public.attendance_sessions,
    public.attendance_records, public.leave_grants, public.assessment_groups,
    public.assessments, public.assessment_scores, public.correction_requests,
    public.audit_logs
  TO authenticated;

  DROP POLICY IF EXISTS "Users can view their own profile" ON public.profiles;
  DROP POLICY IF EXISTS "Professors can manage their own courses" ON public.courses;
  DROP POLICY IF EXISTS "Students can view enrolled courses" ON public.courses;
  DROP POLICY IF EXISTS "Professors can manage their course enrollments" ON public.enrollments;
  DROP POLICY IF EXISTS "Students can view their own enrollments" ON public.enrollments;
  DROP POLICY IF EXISTS "Students can create their own enrollments" ON public.enrollments;
  DROP POLICY IF EXISTS "Professors can manage attendance sessions" ON public.attendance_sessions;
  DROP POLICY IF EXISTS "Professors can manage attendance records" ON public.attendance_records;
  DROP POLICY IF EXISTS "Students can view their own attendance records" ON public.attendance_records;
  DROP POLICY IF EXISTS "Professors can manage assessments" ON public.assessments;
  DROP POLICY IF EXISTS "Students can view published assessments" ON public.assessments;
  DROP POLICY IF EXISTS "Students can view their own published scores" ON public.assessment_scores;
  DROP POLICY IF EXISTS "Students can create correction requests" ON public.correction_requests;
  DROP POLICY IF EXISTS "Students can view their own correction requests" ON public.correction_requests;
  DROP POLICY IF EXISTS "Professors can manage course correction requests" ON public.correction_requests;
  DROP POLICY IF EXISTS "Users can read their own profile" ON public.profiles;
  DROP POLICY IF EXISTS "Professors can read their courses" ON public.courses;
  DROP POLICY IF EXISTS "Students can read enrolled courses" ON public.courses;
  DROP POLICY IF EXISTS "Professors can create their courses" ON public.courses;
  DROP POLICY IF EXISTS "Professors can update their courses" ON public.courses;
  DROP POLICY IF EXISTS "Professors can delete their courses" ON public.courses;
  DROP POLICY IF EXISTS "Professors can read their course rosters" ON public.enrollments;
  DROP POLICY IF EXISTS "Students can read their own enrollments" ON public.enrollments;
  DROP POLICY IF EXISTS "Professors can add roster enrollments" ON public.enrollments;
  DROP POLICY IF EXISTS "Professors can update roster enrollments" ON public.enrollments;
  DROP POLICY IF EXISTS "Professors can remove roster enrollments" ON public.enrollments;
  DROP POLICY IF EXISTS "Professors can read attendance sessions" ON public.attendance_sessions;
  DROP POLICY IF EXISTS "Students can read enrolled attendance sessions" ON public.attendance_sessions;
  DROP POLICY IF EXISTS "Professors can create attendance sessions" ON public.attendance_sessions;
  DROP POLICY IF EXISTS "Professors can update attendance sessions" ON public.attendance_sessions;
  DROP POLICY IF EXISTS "Professors can delete attendance sessions" ON public.attendance_sessions;
  DROP POLICY IF EXISTS "Professors can read attendance records" ON public.attendance_records;
  DROP POLICY IF EXISTS "Students can read their attendance records" ON public.attendance_records;
  DROP POLICY IF EXISTS "Professors can create attendance records" ON public.attendance_records;
  DROP POLICY IF EXISTS "Professors can update attendance records" ON public.attendance_records;
  DROP POLICY IF EXISTS "Professors can delete attendance records" ON public.attendance_records;
  DROP POLICY IF EXISTS "Professors can manage course leave grants" ON public.leave_grants;
  DROP POLICY IF EXISTS "Students can read their leave grants" ON public.leave_grants;
  DROP POLICY IF EXISTS "Professors can read assessment groups" ON public.assessment_groups;
  DROP POLICY IF EXISTS "Students can read enrolled assessment groups" ON public.assessment_groups;
  DROP POLICY IF EXISTS "Professors can create assessment groups" ON public.assessment_groups;
  DROP POLICY IF EXISTS "Professors can update assessment groups" ON public.assessment_groups;
  DROP POLICY IF EXISTS "Professors can delete assessment groups" ON public.assessment_groups;
  DROP POLICY IF EXISTS "Professors can read course assessments" ON public.assessments;
  DROP POLICY IF EXISTS "Students can read published enrolled assessments" ON public.assessments;
  DROP POLICY IF EXISTS "Professors can create course assessments" ON public.assessments;
  DROP POLICY IF EXISTS "Professors can update course assessments" ON public.assessments;
  DROP POLICY IF EXISTS "Professors can delete course assessments" ON public.assessments;
  DROP POLICY IF EXISTS "Professors can read course assessment scores" ON public.assessment_scores;
  DROP POLICY IF EXISTS "Students can read their published assessment scores" ON public.assessment_scores;
  DROP POLICY IF EXISTS "Professors can create course assessment scores" ON public.assessment_scores;
  DROP POLICY IF EXISTS "Professors can update course assessment scores" ON public.assessment_scores;
  DROP POLICY IF EXISTS "Professors can delete course assessment scores" ON public.assessment_scores;
  DROP POLICY IF EXISTS "Students can create their correction requests" ON public.correction_requests;
  DROP POLICY IF EXISTS "Students can read their correction requests" ON public.correction_requests;
  DROP POLICY IF EXISTS "Professors can read course correction requests" ON public.correction_requests;
  DROP POLICY IF EXISTS "Professors can update course correction requests" ON public.correction_requests;
  DROP POLICY IF EXISTS "Professors can read course audit logs" ON public.audit_logs;
  DROP POLICY IF EXISTS "Professors can create course audit logs" ON public.audit_logs;

  CREATE POLICY "Users can read their own profile"
    ON public.profiles FOR SELECT TO authenticated
    USING (id = (SELECT auth.uid()));

  CREATE POLICY "Professors can read their courses"
    ON public.courses FOR SELECT TO authenticated
    USING (private.has_role('professor') AND professor_id = (SELECT auth.uid()));
  CREATE POLICY "Students can read enrolled courses"
    ON public.courses FOR SELECT TO authenticated
    USING (private.has_role('student') AND private.is_enrolled(id));
  CREATE POLICY "Professors can create their courses"
    ON public.courses FOR INSERT TO authenticated
    WITH CHECK (private.has_role('professor') AND professor_id = (SELECT auth.uid()));
  CREATE POLICY "Professors can update their courses"
    ON public.courses FOR UPDATE TO authenticated
    USING (private.has_role('professor') AND professor_id = (SELECT auth.uid()))
    WITH CHECK (private.has_role('professor') AND professor_id = (SELECT auth.uid()));
  CREATE POLICY "Professors can delete their courses"
    ON public.courses FOR DELETE TO authenticated
    USING (private.has_role('professor') AND professor_id = (SELECT auth.uid()));

  CREATE POLICY "Professors can read their course rosters"
    ON public.enrollments FOR SELECT TO authenticated
    USING (private.has_role('professor') AND private.owns_course(course_id));
  CREATE POLICY "Students can read their own enrollments"
    ON public.enrollments FOR SELECT TO authenticated
    USING (private.has_role('student') AND student_user_id = (SELECT auth.uid()));
  CREATE POLICY "Professors can add roster enrollments"
    ON public.enrollments FOR INSERT TO authenticated
    WITH CHECK (private.has_role('professor') AND private.owns_course(course_id));
  CREATE POLICY "Professors can update roster enrollments"
    ON public.enrollments FOR UPDATE TO authenticated
    USING (private.has_role('professor') AND private.owns_course(course_id))
    WITH CHECK (private.has_role('professor') AND private.owns_course(course_id));
  CREATE POLICY "Professors can remove roster enrollments"
    ON public.enrollments FOR DELETE TO authenticated
    USING (private.has_role('professor') AND private.owns_course(course_id));

  CREATE POLICY "Professors can read attendance sessions"
    ON public.attendance_sessions FOR SELECT TO authenticated
    USING (private.has_role('professor') AND private.owns_course(course_id));
  CREATE POLICY "Students can read enrolled attendance sessions"
    ON public.attendance_sessions FOR SELECT TO authenticated
    USING (private.has_role('student') AND private.is_enrolled(course_id));
  CREATE POLICY "Professors can create attendance sessions"
    ON public.attendance_sessions FOR INSERT TO authenticated
    WITH CHECK (private.has_role('professor') AND private.owns_course(course_id));
  CREATE POLICY "Professors can update attendance sessions"
    ON public.attendance_sessions FOR UPDATE TO authenticated
    USING (private.has_role('professor') AND private.owns_course(course_id))
    WITH CHECK (private.has_role('professor') AND private.owns_course(course_id));
  CREATE POLICY "Professors can delete attendance sessions"
    ON public.attendance_sessions FOR DELETE TO authenticated
    USING (private.has_role('professor') AND private.owns_course(course_id));

  CREATE POLICY "Professors can read attendance records"
    ON public.attendance_records FOR SELECT TO authenticated
    USING (private.has_role('professor') AND private.owns_session(session_id));
  CREATE POLICY "Students can read their attendance records"
    ON public.attendance_records FOR SELECT TO authenticated
    USING (private.has_role('student') AND private.owns_enrollment(enrollment_id));
  CREATE POLICY "Professors can create attendance records"
    ON public.attendance_records FOR INSERT TO authenticated
    WITH CHECK (private.has_role('professor') AND private.owns_session(session_id));
  CREATE POLICY "Professors can update attendance records"
    ON public.attendance_records FOR UPDATE TO authenticated
    USING (private.has_role('professor') AND private.owns_session(session_id))
    WITH CHECK (private.has_role('professor') AND private.owns_session(session_id));
  CREATE POLICY "Professors can delete attendance records"
    ON public.attendance_records FOR DELETE TO authenticated
    USING (private.has_role('professor') AND private.owns_session(session_id));

  CREATE POLICY "Professors can manage course leave grants"
    ON public.leave_grants FOR ALL TO authenticated
    USING (private.has_role('professor') AND private.owns_course(course_id))
    WITH CHECK (private.has_role('professor') AND private.owns_course(course_id));
  CREATE POLICY "Students can read their leave grants"
    ON public.leave_grants FOR SELECT TO authenticated
    USING (private.has_role('student') AND private.owns_enrollment(enrollment_id));

  CREATE POLICY "Professors can read assessment groups"
    ON public.assessment_groups FOR SELECT TO authenticated
    USING (private.has_role('professor') AND private.owns_course(course_id));
  CREATE POLICY "Students can read enrolled assessment groups"
    ON public.assessment_groups FOR SELECT TO authenticated
    USING (private.has_role('student') AND private.is_enrolled(course_id));
  CREATE POLICY "Professors can create assessment groups"
    ON public.assessment_groups FOR INSERT TO authenticated
    WITH CHECK (private.has_role('professor') AND private.owns_course(course_id));
  CREATE POLICY "Professors can update assessment groups"
    ON public.assessment_groups FOR UPDATE TO authenticated
    USING (private.has_role('professor') AND private.owns_course(course_id))
    WITH CHECK (private.has_role('professor') AND private.owns_course(course_id));
  CREATE POLICY "Professors can delete assessment groups"
    ON public.assessment_groups FOR DELETE TO authenticated
    USING (private.has_role('professor') AND private.owns_course(course_id));

  CREATE POLICY "Professors can read course assessments"
    ON public.assessments FOR SELECT TO authenticated
    USING (private.has_role('professor') AND private.owns_course(course_id));
  CREATE POLICY "Students can read published enrolled assessments"
    ON public.assessments FOR SELECT TO authenticated
    USING (
      private.has_role('student')
      AND is_published = TRUE
      AND private.is_enrolled(course_id)
    );
  CREATE POLICY "Professors can create course assessments"
    ON public.assessments FOR INSERT TO authenticated
    WITH CHECK (private.has_role('professor') AND private.owns_course(course_id));
  CREATE POLICY "Professors can update course assessments"
    ON public.assessments FOR UPDATE TO authenticated
    USING (private.has_role('professor') AND private.owns_course(course_id))
    WITH CHECK (private.has_role('professor') AND private.owns_course(course_id));
  CREATE POLICY "Professors can delete course assessments"
    ON public.assessments FOR DELETE TO authenticated
    USING (private.has_role('professor') AND private.owns_course(course_id));

  CREATE POLICY "Professors can read course assessment scores"
    ON public.assessment_scores FOR SELECT TO authenticated
    USING (private.has_role('professor') AND private.owns_assessment(assessment_id));
  CREATE POLICY "Students can read their published assessment scores"
    ON public.assessment_scores FOR SELECT TO authenticated
    USING (
      private.has_role('student')
      AND private.owns_enrollment(enrollment_id)
      AND EXISTS (
        SELECT 1 FROM public.assessments a
        WHERE a.id = assessment_scores.assessment_id
          AND a.is_published = TRUE
      )
    );
  CREATE POLICY "Professors can create course assessment scores"
    ON public.assessment_scores FOR INSERT TO authenticated
    WITH CHECK (private.has_role('professor') AND private.owns_assessment(assessment_id));
  CREATE POLICY "Professors can update course assessment scores"
    ON public.assessment_scores FOR UPDATE TO authenticated
    USING (private.has_role('professor') AND private.owns_assessment(assessment_id))
    WITH CHECK (private.has_role('professor') AND private.owns_assessment(assessment_id));
  CREATE POLICY "Professors can delete course assessment scores"
    ON public.assessment_scores FOR DELETE TO authenticated
    USING (private.has_role('professor') AND private.owns_assessment(assessment_id));

  CREATE POLICY "Students can create their correction requests"
    ON public.correction_requests FOR INSERT TO authenticated
    WITH CHECK (
      private.has_role('student')
      AND private.owns_enrollment(enrollment_id)
      AND private.enrollment_matches_course(enrollment_id, course_id)
    );
  CREATE POLICY "Students can read their correction requests"
    ON public.correction_requests FOR SELECT TO authenticated
    USING (private.has_role('student') AND private.owns_enrollment(enrollment_id));
  CREATE POLICY "Professors can read course correction requests"
    ON public.correction_requests FOR SELECT TO authenticated
    USING (private.has_role('professor') AND private.owns_course(course_id));
  CREATE POLICY "Professors can update course correction requests"
    ON public.correction_requests FOR UPDATE TO authenticated
    USING (private.has_role('professor') AND private.owns_course(course_id))
    WITH CHECK (private.has_role('professor') AND private.owns_course(course_id));

  CREATE POLICY "Professors can read course audit logs"
    ON public.audit_logs FOR SELECT TO authenticated
    USING (private.has_role('professor') AND private.owns_course(course_id));
  CREATE POLICY "Professors can create course audit logs"
    ON public.audit_logs FOR INSERT TO authenticated
    WITH CHECK (
      private.has_role('professor')
      AND private.owns_course(course_id)
      AND actor_id = (SELECT auth.uid())
    );
