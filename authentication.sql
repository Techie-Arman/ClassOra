-- ==============================================================================
-- CHECK FOR PENDING PROFESSOR AUTHENTICATION
-- ==============================================================================
SELECT r.user_id, r.email, r.full_name, u.email_confirmed_at
FROM public.professor_signup_requests r
JOIN auth.users u ON u.id = r.user_id
WHERE r.status = 'pending'
ORDER BY r.created_at;


-- ==============================================================================
-- APPROVE USERS BY ENTERING THEIR USER ID IN THE QUERY BELOW
-- ==============================================================================
BEGIN;

UPDATE public.profiles
SET role = 'professor'
WHERE id = 'USER_UUID'
  AND role = 'pending';

UPDATE public.professor_signup_requests
SET status = 'approved',
    reviewed_at = NOW()
WHERE user_id = 'USER_UUID'
  AND status = 'pending';

COMMIT;