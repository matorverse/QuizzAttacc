-- ============================================================================
-- SINGLE-ELIMINATION TOURNAMENTS (STRICT 4 / 8 PLAYERS, ASYNC FAST ADVANCE,
-- NON-REPEATING QUESTIONS PER TOURNAMENT, ZERO POLLING BLOAT)
-- ============================================================================

-- 1. Core Tournament Tables
CREATE TABLE IF NOT EXISTS public.tournaments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    code TEXT UNIQUE CHECK (code IS NULL OR char_length(code) = 6),
    host_id UUID NOT NULL REFERENCES public.players(id) ON DELETE CASCADE,
    title TEXT NOT NULL CHECK (char_length(title) >= 2 AND char_length(title) <= 50),
    topic TEXT NOT NULL,
    difficulty public.difficulty_level NOT NULL,
    question_count INTEGER NOT NULL CHECK (question_count IN (5, 10, 15)),
    time_per_question INTEGER NOT NULL CHECK (time_per_question IN (10, 15, 20, 30)),
    table_theme TEXT NOT NULL DEFAULT 'mahogany' CHECK (
        table_theme IN ('mahogany', 'forest_felt', 'midnight_slate', 'royal_burgundy')
    ),
    max_players INTEGER NOT NULL CHECK (max_players IN (4, 8)),
    total_rounds INTEGER NOT NULL CHECK (total_rounds IN (2, 3)),
    current_round INTEGER NOT NULL DEFAULT 0,
    seeding_mode TEXT NOT NULL DEFAULT 'random' CHECK (seeding_mode IN ('random', 'join_order')),
    status TEXT NOT NULL DEFAULT 'lobby' CHECK (status IN ('lobby', 'active', 'finished', 'cancelled')),
    champion_id UUID REFERENCES public.players(id) ON DELETE SET NULL,
    started_at TIMESTAMPTZ,
    finished_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.tournament_participants (
    tournament_id UUID NOT NULL REFERENCES public.tournaments(id) ON DELETE CASCADE,
    player_id UUID NOT NULL REFERENCES public.players(id) ON DELETE CASCADE,
    seed INTEGER CHECK (seed IS NULL OR (seed >= 1 AND seed <= 8)),
    eliminated_in_round INTEGER,
    joined_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (tournament_id, player_id)
);

CREATE TABLE IF NOT EXISTS public.tournament_slots (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    tournament_id UUID NOT NULL REFERENCES public.tournaments(id) ON DELETE CASCADE,
    round_number INTEGER NOT NULL CHECK (round_number >= 1 AND round_number <= 3),
    slot_index INTEGER NOT NULL CHECK (slot_index >= 1 AND slot_index <= 4),
    match_id UUID UNIQUE REFERENCES public.matches(id) ON DELETE SET NULL,
    player1_id UUID REFERENCES public.players(id) ON DELETE SET NULL,
    player2_id UUID REFERENCES public.players(id) ON DELETE SET NULL,
    player1_score INTEGER NOT NULL DEFAULT 0,
    player2_score INTEGER NOT NULL DEFAULT 0,
    winner_id UUID REFERENCES public.players(id) ON DELETE SET NULL,
    loser_id UUID REFERENCES public.players(id) ON DELETE SET NULL,
    tiebreak_applied BOOLEAN NOT NULL DEFAULT FALSE,
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'ready', 'active', 'finished')),
    next_slot_id UUID REFERENCES public.tournament_slots(id) ON DELETE SET NULL,
    next_slot_position INTEGER CHECK (next_slot_position IN (1, 2)),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (tournament_id, round_number, slot_index)
);

-- 2. Covering Foreign-Key & Operational Indexes (prevent unindexed FKs & keep lookups O(1))
CREATE INDEX IF NOT EXISTS idx_tournaments_host_created
    ON public.tournaments (host_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_tournaments_champion_id
    ON public.tournaments (champion_id)
    WHERE champion_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_tournaments_active_lobby
    ON public.tournaments (status, created_at DESC)
    WHERE status IN ('lobby', 'active');

CREATE INDEX IF NOT EXISTS idx_tournament_participants_player_id
    ON public.tournament_participants (player_id);

CREATE INDEX IF NOT EXISTS idx_tournament_slots_p1
    ON public.tournament_slots (player1_id)
    WHERE player1_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_tournament_slots_p2
    ON public.tournament_slots (player2_id)
    WHERE player2_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_tournament_slots_winner
    ON public.tournament_slots (winner_id)
    WHERE winner_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_tournament_slots_loser
    ON public.tournament_slots (loser_id)
    WHERE loser_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_tournament_slots_next
    ON public.tournament_slots (next_slot_id)
    WHERE next_slot_id IS NOT NULL;

-- 3. Row-Level Security & Realtime Publication
ALTER TABLE public.tournaments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tournament_participants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tournament_slots ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public._rls_can_read_tournament(p_tournament_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
    SELECT (SELECT auth.uid()) IS NULL
        OR EXISTS (
            SELECT 1
            FROM public.tournaments t
            JOIN public.players p ON p.id = t.host_id
            WHERE t.id = p_tournament_id
              AND p.auth_id = (SELECT auth.uid())
        )
        OR EXISTS (
            SELECT 1
            FROM public.tournament_participants tp
            JOIN public.players p ON p.id = tp.player_id
            WHERE tp.tournament_id = p_tournament_id
              AND p.auth_id = (SELECT auth.uid())
        );
$function$;

REVOKE ALL ON FUNCTION public._rls_can_read_tournament(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public._rls_can_read_tournament(UUID) TO anon, authenticated, service_role;

DROP POLICY IF EXISTS "Participants or public session can read tournaments" ON public.tournaments;
CREATE POLICY "Participants or public session can read tournaments" ON public.tournaments
    FOR SELECT USING (
        (SELECT auth.uid()) IS NULL
        OR public._rls_can_read_tournament(id)
    );

DROP POLICY IF EXISTS "Participants or public session can read tournament participants" ON public.tournament_participants;
CREATE POLICY "Participants or public session can read tournament participants" ON public.tournament_participants
    FOR SELECT USING (
        (SELECT auth.uid()) IS NULL
        OR public._rls_can_read_tournament(tournament_id)
    );

DROP POLICY IF EXISTS "Participants or public session can read tournament slots" ON public.tournament_slots;
CREATE POLICY "Participants or public session can read tournament slots" ON public.tournament_slots
    FOR SELECT USING (
        (SELECT auth.uid()) IS NULL
        OR public._rls_can_read_tournament(tournament_id)
    );

REVOKE INSERT, UPDATE, DELETE ON public.tournaments FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.tournament_participants FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.tournament_slots FROM anon, authenticated;

GRANT SELECT ON public.tournaments TO anon, authenticated;
GRANT SELECT ON public.tournament_participants TO anon, authenticated;
GRANT SELECT ON public.tournament_slots TO anon, authenticated;

DO $$
BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.tournaments;
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

DO $$
BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.tournament_participants;
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

DO $$
BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.tournament_slots;
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

-- 4. Internal Helpers: Non-Repeating Tournament Match Allocation & Auto-Advancement
CREATE OR REPLACE FUNCTION public._allocate_tournament_match(
    p_tournament public.tournaments,
    p_slot_id UUID
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_slot RECORD;
    v_used_tournament_ids UUID[] := ARRAY[]::UUID[];
    v_seen_by_duelists_ids UUID[] := ARRAY[]::UUID[];
    v_selected_ids UUID[] := ARRAY[]::UUID[];
    v_extra_ids UUID[] := ARRAY[]::UUID[];
    v_needed INTEGER;
    v_room_id UUID;
    v_match_id UUID;
    v_now TIMESTAMPTZ := NOW();
BEGIN
    SELECT * INTO v_slot
    FROM public.tournament_slots
    WHERE id = p_slot_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Tournament slot not found';
    END IF;

    IF v_slot.match_id IS NOT NULL THEN
        RETURN v_slot.match_id;
    END IF;

    IF v_slot.player1_id IS NULL OR v_slot.player2_id IS NULL THEN
        RAISE EXCEPTION 'Both duelists must be seeded before spawning match';
    END IF;

    -- Track questions already used anywhere in this tournament (Choice 4A)
    SELECT COALESCE(ARRAY_AGG(DISTINCT mq.question_id), ARRAY[]::UUID[])
    INTO v_used_tournament_ids
    FROM public.tournament_slots ts
    JOIN public.match_questions mq ON mq.match_id = ts.match_id
    WHERE ts.tournament_id = p_tournament.id
      AND ts.match_id IS NOT NULL;

    -- Track questions already seen by either of these two duelists in this tournament
    SELECT COALESCE(ARRAY_AGG(DISTINCT mq.question_id), ARRAY[]::UUID[])
    INTO v_seen_by_duelists_ids
    FROM public.tournament_slots ts
    JOIN public.matches m ON m.id = ts.match_id
    JOIN public.match_questions mq ON mq.match_id = m.id
    WHERE ts.tournament_id = p_tournament.id
      AND ts.match_id IS NOT NULL
      AND (
          m.player1_id IN (v_slot.player1_id, v_slot.player2_id)
          OR m.player2_id IN (v_slot.player1_id, v_slot.player2_id)
      );

    -- Tier 1: Exact topic + difficulty, unused anywhere in tournament
    SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::UUID[])
    INTO v_selected_ids
    FROM (
        SELECT q.id
        FROM public.questions q
        WHERE q.topic = p_tournament.topic
          AND q.difficulty = p_tournament.difficulty
          AND NOT (q.id = ANY(v_used_tournament_ids))
        ORDER BY RANDOM()
        LIMIT p_tournament.question_count
    ) t1;

    -- Tier 2: Same topic, any difficulty, unused anywhere in tournament
    v_needed := p_tournament.question_count - COALESCE(CARDINALITY(v_selected_ids), 0);
    IF v_needed > 0 THEN
        SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::UUID[])
        INTO v_extra_ids
        FROM (
            SELECT q.id
            FROM public.questions q
            WHERE q.topic = p_tournament.topic
              AND NOT (q.id = ANY(v_used_tournament_ids))
              AND NOT (q.id = ANY(v_selected_ids))
            ORDER BY RANDOM()
            LIMIT v_needed
        ) t2;
        v_selected_ids := v_selected_ids || v_extra_ids;
    END IF;

    -- Tier 3: Same topic + difficulty, unseen by either duelist in this tournament
    v_needed := p_tournament.question_count - COALESCE(CARDINALITY(v_selected_ids), 0);
    IF v_needed > 0 THEN
        SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::UUID[])
        INTO v_extra_ids
        FROM (
            SELECT q.id
            FROM public.questions q
            WHERE q.topic = p_tournament.topic
              AND q.difficulty = p_tournament.difficulty
              AND NOT (q.id = ANY(v_seen_by_duelists_ids))
              AND NOT (q.id = ANY(v_selected_ids))
            ORDER BY RANDOM()
            LIMIT v_needed
        ) t3;
        v_selected_ids := v_selected_ids || v_extra_ids;
    END IF;

    -- Tier 4: Same topic any difficulty, unseen by either duelist
    v_needed := p_tournament.question_count - COALESCE(CARDINALITY(v_selected_ids), 0);
    IF v_needed > 0 THEN
        SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::UUID[])
        INTO v_extra_ids
        FROM (
            SELECT q.id
            FROM public.questions q
            WHERE q.topic = p_tournament.topic
              AND NOT (q.id = ANY(v_seen_by_duelists_ids))
              AND NOT (q.id = ANY(v_selected_ids))
            ORDER BY RANDOM()
            LIMIT v_needed
        ) t4;
        v_selected_ids := v_selected_ids || v_extra_ids;
    END IF;

    -- Tier 5: Same topic any not yet selected in this match
    v_needed := p_tournament.question_count - COALESCE(CARDINALITY(v_selected_ids), 0);
    IF v_needed > 0 THEN
        SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::UUID[])
        INTO v_extra_ids
        FROM (
            SELECT q.id
            FROM public.questions q
            WHERE q.topic = p_tournament.topic
              AND NOT (q.id = ANY(v_selected_ids))
            ORDER BY RANDOM()
            LIMIT v_needed
        ) t5;
        v_selected_ids := v_selected_ids || v_extra_ids;
    END IF;

    -- Tier 6: Cross-topic safety net if topic bank < question_count
    v_needed := p_tournament.question_count - COALESCE(CARDINALITY(v_selected_ids), 0);
    IF v_needed > 0 THEN
        SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::UUID[])
        INTO v_extra_ids
        FROM (
            SELECT q.id
            FROM public.questions q
            WHERE NOT (q.id = ANY(v_selected_ids))
            ORDER BY RANDOM()
            LIMIT v_needed
        ) t6;
        v_selected_ids := v_selected_ids || v_extra_ids;
    END IF;

    IF COALESCE(CARDINALITY(v_selected_ids), 0) < p_tournament.question_count THEN
        RAISE EXCEPTION 'Insufficient questions available for tournament match';
    END IF;

    INSERT INTO public.rooms (
        code, host_id, topic, difficulty, question_count, time_per_question, table_theme, expires_at
    ) VALUES (
        NULL, v_slot.player1_id, p_tournament.topic, p_tournament.difficulty,
        p_tournament.question_count, p_tournament.time_per_question,
        COALESCE(p_tournament.table_theme, 'mahogany'), v_now + INTERVAL '24 hours'
    )
    RETURNING id INTO v_room_id;

    INSERT INTO public.matches (room_id, player1_id, player2_id, status, started_at)
    VALUES (v_room_id, v_slot.player1_id, v_slot.player2_id, 'active', v_now)
    RETURNING id INTO v_match_id;

    INSERT INTO public.match_questions (match_id, question_id, question_order, started_at)
    SELECT
        v_match_id,
        u.q_id,
        u.ord::INTEGER,
        CASE WHEN u.ord = 1 THEN v_now ELSE NULL END
    FROM UNNEST(v_selected_ids) WITH ORDINALITY AS u(q_id, ord);

    UPDATE public.tournament_slots
    SET match_id = v_match_id,
        status = 'ready',
        updated_at = v_now
    WHERE id = p_slot_id;

    RETURN v_match_id;
END;
$function$;

REVOKE ALL ON FUNCTION public._allocate_tournament_match(public.tournaments, UUID) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public._advance_tournament_on_match_finish(
    p_match_id UUID,
    p_summary_winner UUID,
    p_p1_score INTEGER,
    p_p2_score INTEGER,
    p_p1_correct INTEGER,
    p_p2_correct INTEGER
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_slot RECORD;
    v_tournament public.tournaments%ROWTYPE;
    v_next_slot RECORD;
    v_winner_id UUID;
    v_loser_id UUID;
    v_tiebreak BOOLEAN := FALSE;
    v_seed1 INTEGER := 999;
    v_seed2 INTEGER := 999;
    v_now TIMESTAMPTZ := NOW();
BEGIN
    -- O(1) unique index probe; zero overhead on non-tournament 1v1 matches
    SELECT * INTO v_slot
    FROM public.tournament_slots
    WHERE match_id = p_match_id;

    IF NOT FOUND THEN
        RETURN;
    END IF;

    -- Lock tournament first to serialize concurrent sibling slot finishes cleanly
    SELECT * INTO v_tournament
    FROM public.tournaments
    WHERE id = v_slot.tournament_id
    FOR UPDATE;

    SELECT * INTO v_slot
    FROM public.tournament_slots
    WHERE id = v_slot.id
    FOR UPDATE;

    IF v_slot.status = 'finished' OR v_tournament.status = 'cancelled' THEN
        RETURN;
    END IF;

    IF p_summary_winner IS NOT NULL THEN
        v_winner_id := p_summary_winner;
    ELSE
        -- Deterministic knockout tiebreak when score & avg speed are identical
        v_tiebreak := TRUE;
        IF COALESCE(p_p1_correct, 0) > COALESCE(p_p2_correct, 0) THEN
            v_winner_id := v_slot.player1_id;
        ELSIF COALESCE(p_p2_correct, 0) > COALESCE(p_p1_correct, 0) THEN
            v_winner_id := v_slot.player2_id;
        ELSE
            SELECT COALESCE(seed, 999) INTO v_seed1
            FROM public.tournament_participants
            WHERE tournament_id = v_slot.tournament_id AND player_id = v_slot.player1_id;

            SELECT COALESCE(seed, 999) INTO v_seed2
            FROM public.tournament_participants
            WHERE tournament_id = v_slot.tournament_id AND player_id = v_slot.player2_id;

            IF v_seed2 < v_seed1 THEN
                v_winner_id := v_slot.player2_id;
            ELSE
                v_winner_id := v_slot.player1_id;
            END IF;
        END IF;
    END IF;

    v_loser_id := CASE
        WHEN v_winner_id = v_slot.player1_id THEN v_slot.player2_id
        ELSE v_slot.player1_id
    END;

    UPDATE public.tournament_slots
    SET player1_score = COALESCE(p_p1_score, 0),
        player2_score = COALESCE(p_p2_score, 0),
        winner_id = v_winner_id,
        loser_id = v_loser_id,
        tiebreak_applied = v_tiebreak,
        status = 'finished',
        updated_at = v_now
    WHERE id = v_slot.id;

    UPDATE public.tournament_participants
    SET eliminated_in_round = v_slot.round_number
    WHERE tournament_id = v_slot.tournament_id
      AND player_id = v_loser_id
      AND eliminated_in_round IS NULL;

    IF v_slot.next_slot_id IS NOT NULL THEN
        IF v_slot.next_slot_position = 1 THEN
            UPDATE public.tournament_slots
            SET player1_id = v_winner_id, updated_at = v_now
            WHERE id = v_slot.next_slot_id;
        ELSE
            UPDATE public.tournament_slots
            SET player2_id = v_winner_id, updated_at = v_now
            WHERE id = v_slot.next_slot_id;
        END IF;

        SELECT * INTO v_next_slot
        FROM public.tournament_slots
        WHERE id = v_slot.next_slot_id
        FOR UPDATE;

        -- Choice 2A: Asynchronous Fast Advance — spawn next duel as soon as both feeder winners arrive
        IF v_next_slot.player1_id IS NOT NULL
           AND v_next_slot.player2_id IS NOT NULL
           AND v_next_slot.match_id IS NULL THEN
            PERFORM public._allocate_tournament_match(v_tournament, v_next_slot.id);

            UPDATE public.tournaments
            SET current_round = GREATEST(current_round, v_next_slot.round_number),
                updated_at = v_now
            WHERE id = v_tournament.id;
        END IF;
    ELSE
        -- Grand Final finished: crown champion!
        UPDATE public.tournaments
        SET status = 'finished',
            champion_id = v_winner_id,
            finished_at = v_now,
            updated_at = v_now
        WHERE id = v_tournament.id;
    END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public._advance_tournament_on_match_finish(UUID, UUID, INTEGER, INTEGER, INTEGER, INTEGER) FROM PUBLIC, anon, authenticated;

-- 5. Hook generate_match_summary() & begin_arena_question() & get_match_results()
CREATE OR REPLACE FUNCTION public.generate_match_summary()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    p1_score INTEGER;
    p2_score INTEGER;
    p1_correct INTEGER;
    p2_correct INTEGER;
    p1_total INTEGER;
    p2_total INTEGER;
    p1_avg_time INTEGER;
    p2_avg_time INTEGER;
    p1_best_streak INTEGER;
    p2_best_streak INTEGER;
    total_duration INTEGER;
    winner UUID;
    v_topic TEXT;
    v_summary_id UUID;
BEGIN
    IF NEW.status = 'finished'
       AND OLD.status IS DISTINCT FROM 'finished'
       AND NEW.player2_id IS NOT NULL THEN

        SELECT
            COALESCE(SUM(ms.total_points), 0),
            COALESCE(SUM(CASE WHEN pa.is_correct THEN 1 ELSE 0 END), 0),
            COALESCE(COUNT(pa.id), 0),
            COALESCE(AVG(pa.time_taken_ms)::INTEGER, 0),
            COALESCE(MAX(ms.current_streak), 0)
        INTO p1_score, p1_correct, p1_total, p1_avg_time, p1_best_streak
        FROM public.player_answers pa
        LEFT JOIN public.match_scores ms
            ON ms.match_id = pa.match_id
           AND ms.player_id = pa.player_id
           AND ms.question_id = pa.question_id
        WHERE pa.match_id = NEW.id AND pa.player_id = NEW.player1_id;

        SELECT
            COALESCE(SUM(ms.total_points), 0),
            COALESCE(SUM(CASE WHEN pa.is_correct THEN 1 ELSE 0 END), 0),
            COALESCE(COUNT(pa.id), 0),
            COALESCE(AVG(pa.time_taken_ms)::INTEGER, 0),
            COALESCE(MAX(ms.current_streak), 0)
        INTO p2_score, p2_correct, p2_total, p2_avg_time, p2_best_streak
        FROM public.player_answers pa
        LEFT JOIN public.match_scores ms
            ON ms.match_id = pa.match_id
           AND ms.player_id = pa.player_id
           AND ms.question_id = pa.question_id
        WHERE pa.match_id = NEW.id AND pa.player_id = NEW.player2_id;

        IF NEW.forfeited_by IS NOT NULL THEN
            IF NEW.forfeited_by = NEW.player1_id THEN
                winner := NEW.player2_id;
            ELSE
                winner := NEW.player1_id;
            END IF;
        ELSIF p1_score > p2_score THEN
            winner := NEW.player1_id;
        ELSIF p2_score > p1_score THEN
            winner := NEW.player2_id;
        ELSIF p1_total > 0 AND p2_total > 0 AND p1_avg_time < p2_avg_time THEN
            winner := NEW.player1_id;
        ELSIF p1_total > 0 AND p2_total > 0 AND p2_avg_time < p1_avg_time THEN
            winner := NEW.player2_id;
        ELSE
            winner := NULL;
        END IF;

        total_duration := COALESCE(
            GREATEST(
                1,
                EXTRACT(EPOCH FROM (COALESCE(NEW.finished_at, NOW()) - COALESCE(NEW.started_at, NEW.created_at)))::INTEGER
            ),
            1
        );

        INSERT INTO public.match_summaries (
            match_id, winner_id, player1_id, player2_id,
            player1_score, player2_score,
            player1_accuracy, player2_accuracy,
            player1_avg_time_ms, player2_avg_time_ms,
            total_duration_seconds
        ) VALUES (
            NEW.id, winner, NEW.player1_id, NEW.player2_id,
            p1_score, p2_score,
            CASE WHEN p1_total > 0 THEN ROUND((p1_correct::DECIMAL / p1_total * 100), 2) ELSE 0 END,
            CASE WHEN p2_total > 0 THEN ROUND((p2_correct::DECIMAL / p2_total * 100), 2) ELSE 0 END,
            p1_avg_time, p2_avg_time,
            total_duration
        )
        ON CONFLICT (match_id) DO NOTHING
        RETURNING id INTO v_summary_id;

        IF v_summary_id IS NOT NULL THEN
            SELECT COALESCE(topic, 'General Knowledge') INTO v_topic
            FROM public.rooms
            WHERE id = NEW.room_id;

            PERFORM public._record_player_match_stats(
                NEW.player1_id,
                winner = NEW.player1_id,
                winner IS NOT NULL AND winner != NEW.player1_id,
                winner IS NULL,
                p1_score, p1_correct, p1_total, p1_avg_time, p1_best_streak, COALESCE(v_topic, 'General Knowledge')
            );

            PERFORM public._record_player_match_stats(
                NEW.player2_id,
                winner = NEW.player2_id,
                winner IS NOT NULL AND winner != NEW.player2_id,
                winner IS NULL,
                p2_score, p2_correct, p2_total, p2_avg_time, p2_best_streak, COALESCE(v_topic, 'General Knowledge')
            );
        END IF;

        -- Auto-advance bracket if this match belongs to a tournament (O(1) on normal duels)
        PERFORM public._advance_tournament_on_match_finish(
            NEW.id, winner, p1_score, p2_score, p1_correct, p2_correct
        );
    END IF;

    RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.generate_match_summary() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.begin_arena_question(
    p_match_id UUID,
    p_player_id UUID,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_match RECORD;
    v_room RECORD;
    v_answered INTEGER := 0;
    v_next_order INTEGER := 1;
    v_q_started_at TIMESTAMPTZ;
    v_elapsed_ms INTEGER := 0;
BEGIN
    PERFORM public._assert_player_caller(p_player_id, p_player_secret);

    SELECT * INTO v_match FROM public.matches WHERE id = p_match_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match not found');
    END IF;

    IF v_match.player1_id != p_player_id AND (v_match.player2_id IS NULL OR v_match.player2_id != p_player_id) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Unauthorized match access');
    END IF;

    IF v_match.status != 'active' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match is not active');
    END IF;

    SELECT * INTO v_room FROM public.rooms WHERE id = v_match.room_id;

    SELECT COUNT(*)::INTEGER INTO v_answered
    FROM public.player_answers
    WHERE match_id = p_match_id AND player_id = p_player_id;

    v_next_order := LEAST(v_answered + 1, v_room.question_count);

    INSERT INTO public.player_question_starts (match_id, player_id, question_order, started_at)
    VALUES (p_match_id, p_player_id, v_next_order, NOW())
    ON CONFLICT DO NOTHING;

    -- Flip tournament slot from 'ready' to 'active' so bracket spectators see Live Duel immediately
    UPDATE public.tournament_slots
    SET status = 'active', updated_at = NOW()
    WHERE match_id = p_match_id AND status = 'ready';

    SELECT started_at INTO v_q_started_at
    FROM public.player_question_starts
    WHERE match_id = p_match_id AND player_id = p_player_id AND question_order = v_next_order;

    v_elapsed_ms := GREATEST(0, FLOOR(EXTRACT(EPOCH FROM (NOW() - COALESCE(v_q_started_at, NOW()))) * 1000)::INTEGER);

    RETURN jsonb_build_object(
        'success', true,
        'questionOrder', v_next_order,
        'questionElapsedMs', v_elapsed_ms
    );
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_match_results(p_match_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_match RECORD;
    v_room RECORD;
    v_summary RECORD;
    v_p1 RECORD;
    v_p2 RECORD;
    v_p1_score INTEGER := 0;
    v_p2_score INTEGER := 0;
    v_p1_correct INTEGER := 0;
    v_p2_correct INTEGER := 0;
    v_p1_total INTEGER := 0;
    v_p2_total INTEGER := 0;
    v_p1_avg INTEGER := 0;
    v_p2_avg INTEGER := 0;
    v_winner UUID;
    v_duration INTEGER := 1;
    v_tournament_json JSONB;
BEGIN
    SELECT * INTO v_match FROM public.matches WHERE id = p_match_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match not found');
    END IF;

    SELECT * INTO v_room FROM public.rooms WHERE id = v_match.room_id;
    SELECT id, display_name, avatar_id, frame_id, title_id INTO v_p1 FROM public.players WHERE id = v_match.player1_id;
    IF v_match.player2_id IS NOT NULL THEN
        SELECT id, display_name, avatar_id, frame_id, title_id INTO v_p2 FROM public.players WHERE id = v_match.player2_id;
    END IF;

    SELECT jsonb_build_object(
        'tournamentId', t.id,
        'title', t.title,
        'status', t.status,
        'roundNumber', ts.round_number,
        'totalRounds', t.total_rounds,
        'slotIndex', ts.slot_index,
        'slotWinnerId', ts.winner_id,
        'tiebreakApplied', ts.tiebreak_applied,
        'championId', t.champion_id
    )
    INTO v_tournament_json
    FROM public.tournament_slots ts
    JOIN public.tournaments t ON t.id = ts.tournament_id
    WHERE ts.match_id = p_match_id;

    SELECT * INTO v_summary FROM public.match_summaries WHERE match_id = p_match_id;

    IF NOT FOUND THEN
        SELECT
            COALESCE(SUM(ms.total_points), 0),
            COALESCE(SUM(CASE WHEN pa.is_correct THEN 1 ELSE 0 END), 0),
            COALESCE(COUNT(pa.id), 0),
            COALESCE(AVG(pa.time_taken_ms)::INTEGER, 0)
        INTO v_p1_score, v_p1_correct, v_p1_total, v_p1_avg
        FROM public.player_answers pa
        LEFT JOIN public.match_scores ms
            ON ms.match_id = pa.match_id AND ms.player_id = pa.player_id AND ms.question_id = pa.question_id
        WHERE pa.match_id = p_match_id AND pa.player_id = v_match.player1_id;

        IF v_match.player2_id IS NOT NULL THEN
            SELECT
                COALESCE(SUM(ms.total_points), 0),
                COALESCE(SUM(CASE WHEN pa.is_correct THEN 1 ELSE 0 END), 0),
                COALESCE(COUNT(pa.id), 0),
                COALESCE(AVG(pa.time_taken_ms)::INTEGER, 0)
            INTO v_p2_score, v_p2_correct, v_p2_total, v_p2_avg
            FROM public.player_answers pa
            LEFT JOIN public.match_scores ms
                ON ms.match_id = pa.match_id AND ms.player_id = pa.player_id AND ms.question_id = pa.question_id
            WHERE pa.match_id = p_match_id AND pa.player_id = v_match.player2_id;
        END IF;

        IF v_match.forfeited_by IS NOT NULL THEN
            v_winner := CASE WHEN v_match.forfeited_by = v_match.player1_id THEN v_match.player2_id ELSE v_match.player1_id END;
        ELSIF v_p1_score > v_p2_score THEN
            v_winner := v_match.player1_id;
        ELSIF v_p2_score > v_p1_score THEN
            v_winner := v_match.player2_id;
        ELSIF v_p1_total > 0 AND v_p2_total > 0 AND v_p1_avg < v_p2_avg THEN
            v_winner := v_match.player1_id;
        ELSIF v_p1_total > 0 AND v_p2_total > 0 AND v_p2_avg < v_p1_avg THEN
            v_winner := v_match.player2_id;
        ELSE
            v_winner := NULL;
        END IF;

        v_duration := COALESCE(
            GREATEST(1, EXTRACT(EPOCH FROM (COALESCE(v_match.finished_at, NOW()) - COALESCE(v_match.started_at, v_match.created_at)))::INTEGER),
            1
        );

        RETURN jsonb_build_object(
            'success', true,
            'summary', jsonb_build_object(
                'id', ('dynamic-' || p_match_id::TEXT),
                'match_id', p_match_id,
                'winner_id', v_winner,
                'player1_id', v_match.player1_id,
                'player2_id', v_match.player2_id,
                'player1_score', v_p1_score,
                'player2_score', v_p2_score,
                'player1_accuracy', CASE WHEN v_p1_total > 0 THEN ROUND((v_p1_correct::DECIMAL / v_p1_total * 100), 2) ELSE 0 END,
                'player2_accuracy', CASE WHEN v_p2_total > 0 THEN ROUND((v_p2_correct::DECIMAL / v_p2_total * 100), 2) ELSE 0 END,
                'player1_avg_time_ms', v_p1_avg,
                'player2_avg_time_ms', v_p2_avg,
                'total_duration_seconds', v_duration,
                'created_at', NOW()
            ),
            'player1', jsonb_build_object(
                'id', v_p1.id,
                'display_name', COALESCE(v_p1.display_name, 'Host'),
                'avatar_id', COALESCE(v_p1.avatar_id, 'swords'),
                'frame_id', COALESCE(v_p1.frame_id, 'brass'),
                'title_id', COALESCE(v_p1.title_id, 'tavern_guest')
            ),
            'player2', CASE WHEN v_p2.id IS NOT NULL THEN jsonb_build_object(
                'id', v_p2.id,
                'display_name', COALESCE(v_p2.display_name, 'Guest'),
                'avatar_id', COALESCE(v_p2.avatar_id, 'swords'),
                'frame_id', COALESCE(v_p2.frame_id, 'brass'),
                'title_id', COALESCE(v_p2.title_id, 'tavern_guest')
            ) ELSE NULL END,
            'roomSettings', jsonb_build_object(
                'topic', v_room.topic,
                'difficulty', v_room.difficulty,
                'questionCount', v_room.question_count,
                'timePerQuestion', v_room.time_per_question,
                'tableTheme', COALESCE(v_room.table_theme, 'mahogany')
            ),
            'forfeitedBy', v_match.forfeited_by,
            'forfeitReason', v_match.forfeit_reason,
            'matchStatus', v_match.status,
            'tournament', v_tournament_json
        );
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'summary', jsonb_build_object(
            'id', v_summary.id,
            'match_id', v_summary.match_id,
            'winner_id', v_summary.winner_id,
            'player1_id', v_summary.player1_id,
            'player2_id', v_summary.player2_id,
            'player1_score', v_summary.player1_score,
            'player2_score', v_summary.player2_score,
            'player1_accuracy', v_summary.player1_accuracy,
            'player2_accuracy', v_summary.player2_accuracy,
            'player1_avg_time_ms', v_summary.player1_avg_time_ms,
            'player2_avg_time_ms', v_summary.player2_avg_time_ms,
            'total_duration_seconds', v_summary.total_duration_seconds,
            'created_at', v_summary.created_at
        ),
        'player1', jsonb_build_object(
            'id', v_p1.id,
            'display_name', COALESCE(v_p1.display_name, 'Host'),
            'avatar_id', COALESCE(v_p1.avatar_id, 'swords'),
            'frame_id', COALESCE(v_p1.frame_id, 'brass'),
            'title_id', COALESCE(v_p1.title_id, 'tavern_guest')
        ),
        'player2', CASE WHEN v_p2.id IS NOT NULL THEN jsonb_build_object(
            'id', v_p2.id,
            'display_name', COALESCE(v_p2.display_name, 'Guest'),
            'avatar_id', COALESCE(v_p2.avatar_id, 'swords'),
            'frame_id', COALESCE(v_p2.frame_id, 'brass'),
            'title_id', COALESCE(v_p2.title_id, 'tavern_guest')
        ) ELSE NULL END,
        'roomSettings', jsonb_build_object(
            'topic', v_room.topic,
            'difficulty', v_room.difficulty,
            'questionCount', v_room.question_count,
            'timePerQuestion', v_room.time_per_question,
            'tableTheme', COALESCE(v_room.table_theme, 'mahogany')
        ),
        'forfeitedBy', v_match.forfeited_by,
        'forfeitReason', v_match.forfeit_reason,
        'matchStatus', v_match.status,
        'tournament', v_tournament_json
    );
END;
$function$;

-- 6. Public Tournament RPCs
CREATE OR REPLACE FUNCTION public.create_tournament(
    p_display_name TEXT,
    p_title TEXT,
    p_topic TEXT,
    p_difficulty public.difficulty_level,
    p_question_count INTEGER,
    p_time_per_question INTEGER,
    p_max_players INTEGER DEFAULT 4,
    p_seeding_mode TEXT DEFAULT 'random',
    p_player_id UUID DEFAULT NULL,
    p_player_secret UUID DEFAULT NULL,
    p_table_theme TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_clean_title TEXT := btrim(COALESCE(p_title, 'Tavern Cup'));
    v_player_id UUID;
    v_player_secret UUID;
    v_table_theme TEXT;
    v_recent_count INTEGER;
    v_code TEXT;
    v_tournament_id UUID;
    v_total_rounds INTEGER;
    v_attempt INTEGER := 0;
BEGIN
    IF char_length(v_clean_title) < 2 OR char_length(v_clean_title) > 50 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Tournament title must be 2–50 characters');
    END IF;

    IF p_topic NOT IN (
        'General Knowledge', 'Science', 'History', 'Pop Culture', 'Sports',
        'Movies', 'TV Shows', 'Video Games', 'Music', 'Anime & Manga',
        'Mythology', 'Geography', 'Tech & Computing', 'Comics', 'Marvel'
    ) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid trivia topic');
    END IF;

    IF p_question_count NOT IN (5, 10, 15) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Question count must be 5, 10, or 15');
    END IF;

    IF p_time_per_question NOT IN (10, 15, 20, 30) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Time per question must be 10, 15, 20, or 30 seconds');
    END IF;

    IF p_max_players NOT IN (4, 8) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Bracket size must be 4 or 8 players');
    END IF;

    IF p_seeding_mode NOT IN ('random', 'join_order') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid seeding mode');
    END IF;

    v_total_rounds := CASE WHEN p_max_players = 4 THEN 2 ELSE 3 END;

    SELECT r.player_id, r.player_secret
    INTO v_player_id, v_player_secret
    FROM public._resolve_or_upsert_player(p_display_name, p_player_id, p_player_secret) r;

    IF p_table_theme IS NOT NULL AND p_table_theme IN ('mahogany', 'forest_felt', 'midnight_slate', 'royal_burgundy') THEN
        v_table_theme := p_table_theme;
        UPDATE public.players SET table_theme = v_table_theme WHERE id = v_player_id;
    ELSE
        SELECT COALESCE(table_theme, 'mahogany') INTO v_table_theme FROM public.players WHERE id = v_player_id;
    END IF;

    SELECT COUNT(*) INTO v_recent_count
    FROM public.tournaments
    WHERE host_id = v_player_id
      AND created_at >= NOW() - INTERVAL '1 hour';

    IF v_recent_count >= 8 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Rate limit reached: Maximum 8 tournaments hosted per hour');
    END IF;

    WHILE v_attempt < 10 LOOP
        v_attempt := v_attempt + 1;
        v_code := public._generate_room_code();
        BEGIN
            INSERT INTO public.tournaments (
                code, host_id, title, topic, difficulty, question_count,
                time_per_question, table_theme, max_players, total_rounds, seeding_mode, status
            ) VALUES (
                v_code, v_player_id, v_clean_title, p_topic, p_difficulty, p_question_count,
                p_time_per_question, v_table_theme, p_max_players, v_total_rounds, p_seeding_mode, 'lobby'
            )
            RETURNING id INTO v_tournament_id;
            EXIT;
        EXCEPTION
            WHEN unique_violation THEN
                v_tournament_id := NULL;
        END;
    END LOOP;

    IF v_tournament_id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Failed to allocate unique tournament code');
    END IF;

    INSERT INTO public.tournament_participants (tournament_id, player_id)
    VALUES (v_tournament_id, v_player_id);

    RETURN jsonb_build_object(
        'success', true,
        'tournamentId', v_tournament_id,
        'code', v_code,
        'playerId', v_player_id,
        'playerSecret', v_player_secret
    );
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

CREATE OR REPLACE FUNCTION public.join_tournament(
    p_code TEXT,
    p_display_name TEXT,
    p_player_id UUID DEFAULT NULL,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_clean_code TEXT := upper(regexp_replace(COALESCE(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
    v_tournament RECORD;
    v_player_id UUID;
    v_player_secret UUID;
    v_current_count INTEGER;
BEGIN
    IF char_length(v_clean_code) != 6 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Tournament code must be 6 characters');
    END IF;

    SELECT * INTO v_tournament
    FROM public.tournaments
    WHERE code = v_clean_code
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Tournament not found');
    END IF;

    IF v_tournament.status = 'cancelled' THEN
        RETURN jsonb_build_object('success', false, 'error', 'This tournament was cancelled');
    END IF;

    SELECT r.player_id, r.player_secret
    INTO v_player_id, v_player_secret
    FROM public._resolve_or_upsert_player(p_display_name, p_player_id, p_player_secret) r;

    -- Idempotent re-entry for players already seated in this cup
    IF EXISTS (
        SELECT 1 FROM public.tournament_participants
        WHERE tournament_id = v_tournament.id AND player_id = v_player_id
    ) THEN
        RETURN jsonb_build_object(
            'success', true,
            'rejoined', true,
            'tournamentId', v_tournament.id,
            'code', v_tournament.code,
            'playerId', v_player_id,
            'playerSecret', v_player_secret
        );
    END IF;

    IF v_tournament.status != 'lobby' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Tournament has already started');
    END IF;

    SELECT COUNT(*)::INTEGER INTO v_current_count
    FROM public.tournament_participants
    WHERE tournament_id = v_tournament.id;

    IF v_current_count >= v_tournament.max_players THEN
        RETURN jsonb_build_object('success', false, 'error', format('Tournament bracket is full (%s/%s)', v_current_count, v_tournament.max_players));
    END IF;

    INSERT INTO public.tournament_participants (tournament_id, player_id)
    VALUES (v_tournament.id, v_player_id)
    ON CONFLICT DO NOTHING;

    RETURN jsonb_build_object(
        'success', true,
        'rejoined', false,
        'tournamentId', v_tournament.id,
        'code', v_tournament.code,
        'playerId', v_player_id,
        'playerSecret', v_player_secret
    );
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

CREATE OR REPLACE FUNCTION public.leave_tournament(
    p_tournament_id UUID,
    p_player_id UUID,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_tournament RECORD;
BEGIN
    PERFORM public._assert_player_caller(p_player_id, p_player_secret);

    SELECT * INTO v_tournament
    FROM public.tournaments
    WHERE id = p_tournament_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Tournament not found');
    END IF;

    IF v_tournament.status != 'lobby' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Cannot leave once bracket has launched');
    END IF;

    IF v_tournament.host_id = p_player_id THEN
        RETURN jsonb_build_object('success', false, 'error', 'Host cannot leave; disband the tournament instead');
    END IF;

    DELETE FROM public.tournament_participants
    WHERE tournament_id = p_tournament_id AND player_id = p_player_id;

    RETURN jsonb_build_object('success', true);
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

CREATE OR REPLACE FUNCTION public.cancel_tournament(
    p_tournament_id UUID,
    p_player_id UUID,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_tournament RECORD;
BEGIN
    PERFORM public._assert_player_caller(p_player_id, p_player_secret);

    SELECT * INTO v_tournament
    FROM public.tournaments
    WHERE id = p_tournament_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Tournament not found');
    END IF;

    IF v_tournament.host_id != p_player_id THEN
        RETURN jsonb_build_object('success', false, 'error', 'Only the tournament host can disband this cup');
    END IF;

    IF v_tournament.status IN ('finished', 'cancelled') THEN
        RETURN jsonb_build_object('success', true, 'status', v_tournament.status);
    END IF;

    UPDATE public.tournaments
    SET status = 'cancelled', updated_at = NOW()
    WHERE id = p_tournament_id;

    UPDATE public.matches
    SET status = 'abandoned', updated_at = NOW()
    WHERE id IN (
        SELECT match_id FROM public.tournament_slots
        WHERE tournament_id = p_tournament_id AND match_id IS NOT NULL
    )
      AND status IN ('waiting', 'active');

    RETURN jsonb_build_object('success', true, 'status', 'cancelled');
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

CREATE OR REPLACE FUNCTION public.start_tournament_bracket(
    p_tournament_id UUID,
    p_player_id UUID,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_tournament public.tournaments%ROWTYPE;
    v_participant_count INTEGER := 0;
    v_seeds UUID[];
    v_final_id UUID;
    v_sf1_id UUID;
    v_sf2_id UUID;
    v_slot_id UUID;
    v_now TIMESTAMPTZ := NOW();
BEGIN
    PERFORM public._assert_player_caller(p_player_id, p_player_secret);

    SELECT * INTO v_tournament
    FROM public.tournaments
    WHERE id = p_tournament_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Tournament not found');
    END IF;

    IF v_tournament.host_id != p_player_id THEN
        RETURN jsonb_build_object('success', false, 'error', 'Only the host can launch the bracket');
    END IF;

    IF v_tournament.status != 'lobby' THEN
        IF v_tournament.status = 'active' THEN
            RETURN jsonb_build_object('success', true, 'alreadyStarted', true);
        END IF;
        RETURN jsonb_build_object('success', false, 'error', format('Cannot start: tournament is %s', v_tournament.status));
    END IF;

    -- Strict Power-of-2 Start (Choice 1B): Require exact 4 or 8 players (zero byes)
    SELECT COUNT(*)::INTEGER INTO v_participant_count
    FROM public.tournament_participants
    WHERE tournament_id = p_tournament_id;

    IF v_participant_count != v_tournament.max_players THEN
        RETURN jsonb_build_object(
            'success', false,
            'error', format('Waiting for exact bracket size: %s of %s players seated', v_participant_count, v_tournament.max_players)
        );
    END IF;

    IF v_tournament.seeding_mode = 'random' THEN
        WITH numbered AS (
            SELECT player_id, ROW_NUMBER() OVER (ORDER BY RANDOM()) AS rn
            FROM public.tournament_participants
            WHERE tournament_id = p_tournament_id
        )
        UPDATE public.tournament_participants tp
        SET seed = numbered.rn::INTEGER
        FROM numbered
        WHERE tp.tournament_id = p_tournament_id AND tp.player_id = numbered.player_id;
    ELSE
        WITH numbered AS (
            SELECT player_id, ROW_NUMBER() OVER (ORDER BY joined_at ASC, player_id ASC) AS rn
            FROM public.tournament_participants
            WHERE tournament_id = p_tournament_id
        )
        UPDATE public.tournament_participants tp
        SET seed = numbered.rn::INTEGER
        FROM numbered
        WHERE tp.tournament_id = p_tournament_id AND tp.player_id = numbered.player_id;
    END IF;

    SELECT ARRAY_AGG(player_id ORDER BY seed ASC) INTO v_seeds
    FROM public.tournament_participants
    WHERE tournament_id = p_tournament_id;

    IF v_tournament.max_players = 4 THEN
        -- Round 2: Grand Final
        INSERT INTO public.tournament_slots (tournament_id, round_number, slot_index, status)
        VALUES (p_tournament_id, 2, 1, 'pending')
        RETURNING id INTO v_final_id;

        -- Round 1: Semifinal 1 (Seed 1 vs Seed 4) & Semifinal 2 (Seed 2 vs Seed 3)
        INSERT INTO public.tournament_slots (
            tournament_id, round_number, slot_index, player1_id, player2_id, status, next_slot_id, next_slot_position
        ) VALUES (
            p_tournament_id, 1, 1, v_seeds[1], v_seeds[4], 'pending', v_final_id, 1
        ) RETURNING id INTO v_slot_id;
        PERFORM public._allocate_tournament_match(v_tournament, v_slot_id);

        INSERT INTO public.tournament_slots (
            tournament_id, round_number, slot_index, player1_id, player2_id, status, next_slot_id, next_slot_position
        ) VALUES (
            p_tournament_id, 1, 2, v_seeds[2], v_seeds[3], 'pending', v_final_id, 2
        ) RETURNING id INTO v_slot_id;
        PERFORM public._allocate_tournament_match(v_tournament, v_slot_id);
    ELSE
        -- Max Players = 8: Round 3 Grand Final
        INSERT INTO public.tournament_slots (tournament_id, round_number, slot_index, status)
        VALUES (p_tournament_id, 3, 1, 'pending')
        RETURNING id INTO v_final_id;

        -- Round 2: Semifinals
        INSERT INTO public.tournament_slots (
            tournament_id, round_number, slot_index, status, next_slot_id, next_slot_position
        ) VALUES (
            p_tournament_id, 2, 1, 'pending', v_final_id, 1
        ) RETURNING id INTO v_sf1_id;

        INSERT INTO public.tournament_slots (
            tournament_id, round_number, slot_index, status, next_slot_id, next_slot_position
        ) VALUES (
            p_tournament_id, 2, 2, 'pending', v_final_id, 2
        ) RETURNING id INTO v_sf2_id;

        -- Round 1 Quarterfinals with classic bracket separation: (1v8, 4v5) -> SF1; (3v6, 2v7) -> SF2
        INSERT INTO public.tournament_slots (
            tournament_id, round_number, slot_index, player1_id, player2_id, status, next_slot_id, next_slot_position
        ) VALUES (
            p_tournament_id, 1, 1, v_seeds[1], v_seeds[8], 'pending', v_sf1_id, 1
        ) RETURNING id INTO v_slot_id;
        PERFORM public._allocate_tournament_match(v_tournament, v_slot_id);

        INSERT INTO public.tournament_slots (
            tournament_id, round_number, slot_index, player1_id, player2_id, status, next_slot_id, next_slot_position
        ) VALUES (
            p_tournament_id, 1, 2, v_seeds[4], v_seeds[5], 'pending', v_sf1_id, 2
        ) RETURNING id INTO v_slot_id;
        PERFORM public._allocate_tournament_match(v_tournament, v_slot_id);

        INSERT INTO public.tournament_slots (
            tournament_id, round_number, slot_index, player1_id, player2_id, status, next_slot_id, next_slot_position
        ) VALUES (
            p_tournament_id, 1, 3, v_seeds[3], v_seeds[6], 'pending', v_sf2_id, 1
        ) RETURNING id INTO v_slot_id;
        PERFORM public._allocate_tournament_match(v_tournament, v_slot_id);

        INSERT INTO public.tournament_slots (
            tournament_id, round_number, slot_index, player1_id, player2_id, status, next_slot_id, next_slot_position
        ) VALUES (
            p_tournament_id, 1, 4, v_seeds[2], v_seeds[7], 'pending', v_sf2_id, 2
        ) RETURNING id INTO v_slot_id;
        PERFORM public._allocate_tournament_match(v_tournament, v_slot_id);
    END IF;

    UPDATE public.tournaments
    SET status = 'active',
        current_round = 1,
        started_at = v_now,
        updated_at = v_now
    WHERE id = p_tournament_id;

    RETURN jsonb_build_object('success', true, 'status', 'active');
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

CREATE OR REPLACE FUNCTION public.conclude_stalled_tournament_slot(
    p_tournament_id UUID,
    p_slot_id UUID,
    p_winner_id UUID,
    p_player_id UUID,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_host_id UUID;
    v_slot RECORD;
    v_loser_id UUID;
    v_match RECORD;
BEGIN
    PERFORM public._assert_player_caller(p_player_id, p_player_secret);

    SELECT host_id INTO v_host_id
    FROM public.tournaments
    WHERE id = p_tournament_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Tournament not found');
    END IF;

    IF v_host_id != p_player_id THEN
        RETURN jsonb_build_object('success', false, 'error', 'Only the tournament host can award a walkover');
    END IF;

    SELECT * INTO v_slot
    FROM public.tournament_slots
    WHERE id = p_slot_id AND tournament_id = p_tournament_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Bracket slot not found');
    END IF;

    IF v_slot.status = 'finished' THEN
        RETURN jsonb_build_object('success', true, 'alreadyFinished', true);
    END IF;

    IF v_slot.status NOT IN ('ready', 'active') OR v_slot.match_id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Only active or ready matches can be concluded');
    END IF;

    IF p_winner_id IS NULL OR (p_winner_id != v_slot.player1_id AND p_winner_id != v_slot.player2_id) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Chosen winner is not in this match slot');
    END IF;

    v_loser_id := CASE WHEN p_winner_id = v_slot.player1_id THEN v_slot.player2_id ELSE v_slot.player1_id END;

    -- Lock matches BEFORE tournaments (same lock hierarchy as submit_player_answer/forfeit_match)
    SELECT * INTO v_match
    FROM public.matches
    WHERE id = v_slot.match_id
    FOR UPDATE;

    IF FOUND AND v_match.status != 'finished' THEN
        UPDATE public.matches
        SET status = 'finished',
            forfeited_by = v_loser_id,
            forfeit_reason = 'host_walkover',
            finished_at = NOW(),
            updated_at = NOW()
        WHERE id = v_slot.match_id;
    END IF;

    RETURN jsonb_build_object('success', true);
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- 7. Single-Roundtrip Aggregate State RPC (eliminates N+1 bracket polling)
CREATE OR REPLACE FUNCTION public.get_tournament_state(
    p_tournament_id UUID,
    p_player_id UUID DEFAULT NULL,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_tournament RECORD;
    v_verified_caller_id UUID := NULL;
    v_participants_json JSONB;
    v_slots_json JSONB;
    v_my_active_slot_id UUID := NULL;
    v_my_active_match_id UUID := NULL;
    v_is_participant BOOLEAN := FALSE;
    v_my_eliminated_round INTEGER := NULL;
BEGIN
    SELECT * INTO v_tournament
    FROM public.tournaments
    WHERE id = p_tournament_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Tournament not found');
    END IF;

    IF p_player_id IS NOT NULL THEN
        BEGIN
            PERFORM public._assert_player_caller(p_player_id, p_player_secret);
            v_verified_caller_id := p_player_id;
        EXCEPTION
            WHEN OTHERS THEN
                v_verified_caller_id := NULL;
        END;
    END IF;

    IF v_verified_caller_id IS NOT NULL THEN
        SELECT TRUE, tp.eliminated_in_round
        INTO v_is_participant, v_my_eliminated_round
        FROM public.tournament_participants tp
        WHERE tp.tournament_id = p_tournament_id AND tp.player_id = v_verified_caller_id;

        v_is_participant := COALESCE(v_is_participant, FALSE);

        SELECT ts.id, ts.match_id
        INTO v_my_active_slot_id, v_my_active_match_id
        FROM public.tournament_slots ts
        WHERE ts.tournament_id = p_tournament_id
          AND ts.status IN ('ready', 'active')
          AND ts.match_id IS NOT NULL
          AND (ts.player1_id = v_verified_caller_id OR ts.player2_id = v_verified_caller_id)
        ORDER BY ts.round_number ASC
        LIMIT 1;
    END IF;

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'playerId', tp.player_id,
                'displayName', COALESCE(p.display_name, 'Duelist'),
                'avatarId', COALESCE(p.avatar_id, 'swords'),
                'frameId', COALESCE(p.frame_id, 'brass'),
                'titleId', COALESCE(p.title_id, 'tavern_guest'),
                'seed', tp.seed,
                'eliminatedInRound', tp.eliminated_in_round,
                'isHost', (tp.player_id = v_tournament.host_id),
                'joinedAt', tp.joined_at
            )
            ORDER BY COALESCE(tp.seed, 999) ASC, tp.joined_at ASC
        ),
        '[]'::jsonb
    )
    INTO v_participants_json
    FROM public.tournament_participants tp
    JOIN public.players p ON p.id = tp.player_id
    WHERE tp.tournament_id = p_tournament_id;

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', ts.id,
                'roundNumber', ts.round_number,
                'slotIndex', ts.slot_index,
                'matchId', ts.match_id,
                'player1Id', ts.player1_id,
                'player2Id', ts.player2_id,
                'player1Score', CASE
                    WHEN ts.status = 'finished' THEN ts.player1_score
                    ELSE COALESCE(live.p1_live_score, 0)
                END,
                'player2Score', CASE
                    WHEN ts.status = 'finished' THEN ts.player2_score
                    ELSE COALESCE(live.p2_live_score, 0)
                END,
                'winnerId', ts.winner_id,
                'loserId', ts.loser_id,
                'tiebreakApplied', ts.tiebreak_applied,
                'status', ts.status,
                'nextSlotId', ts.next_slot_id,
                'nextSlotPosition', ts.next_slot_position,
                'forfeitedBy', m.forfeited_by,
                'forfeitReason', m.forfeit_reason,
                'startedAt', m.started_at
            )
            ORDER BY ts.round_number ASC, ts.slot_index ASC
        ),
        '[]'::jsonb
    )
    INTO v_slots_json
    FROM public.tournament_slots ts
    LEFT JOIN public.matches m ON m.id = ts.match_id
    LEFT JOIN LATERAL (
        SELECT
            COALESCE(SUM(ms.total_points) FILTER (WHERE ms.player_id = ts.player1_id), 0)::INTEGER AS p1_live_score,
            COALESCE(SUM(ms.total_points) FILTER (WHERE ms.player_id = ts.player2_id), 0)::INTEGER AS p2_live_score
        FROM public.match_scores ms
        WHERE ts.match_id IS NOT NULL
          AND ts.status IN ('ready', 'active')
          AND ms.match_id = ts.match_id
    ) live ON TRUE
    WHERE ts.tournament_id = p_tournament_id;

    RETURN jsonb_build_object(
        'success', true,
        'tournament', jsonb_build_object(
            'id', v_tournament.id,
            'code', v_tournament.code,
            'hostId', v_tournament.host_id,
            'title', v_tournament.title,
            'topic', v_tournament.topic,
            'difficulty', v_tournament.difficulty,
            'questionCount', v_tournament.question_count,
            'timePerQuestion', v_tournament.time_per_question,
            'tableTheme', v_tournament.table_theme,
            'maxPlayers', v_tournament.max_players,
            'totalRounds', v_tournament.total_rounds,
            'currentRound', v_tournament.current_round,
            'seedingMode', v_tournament.seeding_mode,
            'status', v_tournament.status,
            'championId', v_tournament.champion_id,
            'startedAt', v_tournament.started_at,
            'finishedAt', v_tournament.finished_at,
            'createdAt', v_tournament.created_at
        ),
        'participants', v_participants_json,
        'slots', v_slots_json,
        'caller', jsonb_build_object(
            'playerId', v_verified_caller_id,
            'isParticipant', v_is_participant,
            'isHost', (v_verified_caller_id IS NOT NULL AND v_verified_caller_id = v_tournament.host_id),
            'myActiveSlotId', v_my_active_slot_id,
            'myActiveMatchId', v_my_active_match_id,
            'eliminatedInRound', v_my_eliminated_round
        )
    );
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- 8. Explicit RPC Execution Grants
GRANT EXECUTE ON FUNCTION public.create_tournament(TEXT, TEXT, TEXT, public.difficulty_level, INTEGER, INTEGER, INTEGER, TEXT, UUID, UUID, TEXT) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.join_tournament(TEXT, TEXT, UUID, UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.leave_tournament(UUID, UUID, UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.cancel_tournament(UUID, UUID, UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.start_tournament_bracket(UUID, UUID, UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.conclude_stalled_tournament_slot(UUID, UUID, UUID, UUID, UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_tournament_state(UUID, UUID, UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.begin_arena_question(UUID, UUID, UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_match_results(UUID) TO anon, authenticated, service_role;
