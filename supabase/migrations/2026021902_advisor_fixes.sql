-- ============================================================================
-- SUPABASE SECURITY & PERFORMANCE ADVISOR REMEDIATION
-- 1. Drop unused questions_public SECURITY DEFINER view (prevents scraping & clears CRITICAL lint)
-- 2. Pin search_path on update_updated_at_column()
-- 3. Revoke RPC execute privileges on trigger functions (generate_match_summary, update_updated_at_column)
-- 4. Wrap auth.uid() in (SELECT auth.uid()) inside RLS policies to eliminate per-row initplan overhead
-- ============================================================================

-- 1. Remove unused SECURITY DEFINER view (all question reads go through hardened RPCs)
DROP VIEW IF EXISTS public.questions_public;

-- 2. Fix mutable search_path on trigger function
CREATE OR REPLACE FUNCTION public.update_updated_at_column()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$;

-- 3. Trigger functions must not be directly callable over PostgREST RPC
REVOKE ALL ON FUNCTION public.generate_match_summary() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.update_updated_at_column() FROM PUBLIC, anon, authenticated;

-- 4. Eliminate auth_rls_initplan per-row re-evaluation in matches & match_scores RLS policies
DROP POLICY IF EXISTS "Participants or public session can read matches" ON public.matches;
CREATE POLICY "Participants or public session can read matches" ON public.matches
    FOR SELECT USING (
        (SELECT auth.uid()) IS NULL
        OR EXISTS (
            SELECT 1 FROM public.players p
            WHERE p.auth_id = (SELECT auth.uid())
              AND (p.id = matches.player1_id OR p.id = matches.player2_id)
        )
    );

DROP POLICY IF EXISTS "Participants or public session can read match scores" ON public.match_scores;
CREATE POLICY "Participants or public session can read match scores" ON public.match_scores
    FOR SELECT USING (
        (SELECT auth.uid()) IS NULL
        OR EXISTS (
            SELECT 1 FROM public.matches m
            JOIN public.players p ON (p.id = m.player1_id OR p.id = m.player2_id)
            WHERE m.id = match_scores.match_id
              AND p.auth_id = (SELECT auth.uid())
        )
    );
