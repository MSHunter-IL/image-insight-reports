-- Fix 1: remove the "allow everything to everyone" policies.
-- These policies had no role restriction, so any logged-in (or even anonymous) user
-- could read/modify other users' usage and subscription rows.
-- Edge functions use the service role key, which bypasses RLS, so they do not need them.
DROP POLICY IF EXISTS "Service can manage all usage data" ON public.user_report_usage;
DROP POLICY IF EXISTS "Service can manage all subscription data" ON public.user_subscriptions;

-- Users may create their own initial usage row (the app does this on first load),
-- but only with a counter of 0. Updates happen only through increment_reports().
CREATE POLICY "Users can create their own initial usage"
  ON public.user_report_usage
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id AND reports_created = 0);

-- Fix 2: increment_reports used to just return "reports_created + amount" without
-- saving anything (and referenced a column that does not exist in that scope).
-- Now it increments the counter of the calling user and returns the new value.
CREATE OR REPLACE FUNCTION public.increment_reports(amount INTEGER)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  new_count INTEGER;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  IF amount IS NULL OR amount < 1 THEN
    RAISE EXCEPTION 'amount must be a positive integer';
  END IF;

  INSERT INTO public.user_report_usage (user_id, reports_created)
  VALUES (auth.uid(), amount)
  ON CONFLICT (user_id) DO UPDATE
    SET reports_created = public.user_report_usage.reports_created + EXCLUDED.reports_created,
        updated_at = now()
  RETURNING reports_created INTO new_count;

  RETURN new_count;
END;
$$;

REVOKE ALL ON FUNCTION public.increment_reports(INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.increment_reports(INTEGER) TO authenticated;
