-- ============================================================================
-- WATERTIGHT SECURITY, ZERO-TRUST RLS, ATOMIC RPCS & DATABASE OPTIMIZATION
-- ============================================================================

-- 1. Drop redundant / duplicate indexes from earlier migrations
DROP INDEX IF EXISTS idx_questions_topic_diff;
DROP INDEX IF EXISTS idx_match_questions_order;
DROP INDEX IF EXISTS idx_match_questions_match_id_order;
DROP INDEX IF EXISTS idx_rooms_code;
DROP INDEX IF EXISTS idx_player_answers_match_player;
DROP INDEX IF EXISTS idx_match_scores_match_player;
DROP INDEX IF EXISTS idx_matches_room_id;

-- Deduplicate any existing duplicate auth_id player records before adding UNIQUE index
WITH ranked_players AS (
    SELECT
        id,
        ROW_NUMBER() OVER (
            PARTITION BY auth_id
            ORDER BY updated_at DESC, created_at DESC, id DESC
        ) AS rn
    FROM players
    WHERE auth_id IS NOT NULL
)
UPDATE players p
SET auth_id = NULL
FROM ranked_players r
WHERE p.id = r.id
  AND r.rn > 1;

CREATE UNIQUE INDEX IF NOT EXISTS idx_players_auth_id_unique
    ON players (auth_id)
    WHERE auth_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_matches_room_id_unique
    ON matches (room_id);

-- Add high-value indexes for rate-limiting, cleanup, and answer queries
CREATE INDEX IF NOT EXISTS idx_rooms_host_created
    ON rooms (host_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_matches_active_waiting
    ON matches (status, created_at)
    WHERE status IN ('waiting', 'active');

CREATE INDEX IF NOT EXISTS idx_player_answers_match_submitted
    ON player_answers (match_id, submitted_at DESC);

-- 2. Schema enhancements for room retirement, forfeit attribution, secrets, and server timers
ALTER TABLE rooms ALTER COLUMN code DROP NOT NULL;
ALTER TABLE rooms DROP CONSTRAINT IF EXISTS rooms_code_check;
ALTER TABLE rooms
    ADD CONSTRAINT rooms_code_check CHECK (code IS NULL OR char_length(code) = 6);

ALTER TABLE matches
    ADD COLUMN IF NOT EXISTS forfeited_by UUID REFERENCES players(id) ON DELETE SET NULL;

ALTER TABLE matches
    ADD COLUMN IF NOT EXISTS forfeit_reason TEXT;

-- Private per-player secret table (inaccessible via PostgREST) used when auth.uid() is absent
CREATE TABLE IF NOT EXISTS player_secrets (
    player_id UUID PRIMARY KEY REFERENCES players(id) ON DELETE CASCADE,
    secret UUID NOT NULL DEFAULT gen_random_uuid(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE player_secrets ENABLE ROW LEVEL SECURITY;

-- Server-side per-player per-question start timestamps (anti-cheat timing anchor)
CREATE TABLE IF NOT EXISTS player_question_starts (
    match_id UUID NOT NULL REFERENCES matches(id) ON DELETE CASCADE,
    player_id UUID NOT NULL REFERENCES players(id) ON DELETE CASCADE,
    question_order INTEGER NOT NULL CHECK (question_order > 0),
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (match_id, player_id, question_order)
);

ALTER TABLE player_question_starts ENABLE ROW LEVEL SECURITY;

-- Backfill secrets for existing players without one
INSERT INTO player_secrets (player_id)
SELECT id FROM players
ON CONFLICT (player_id) DO NOTHING;

-- 3. Lock down direct table privileges & RLS policies (Zero-Trust Architecture)
-- Questions: NEVER expose correct_answer_index or explanation to anon/authenticated clients
DROP POLICY IF EXISTS "Anyone can read questions" ON questions;
REVOKE ALL ON questions FROM anon, authenticated;

CREATE OR REPLACE VIEW questions_public
WITH (security_invoker = false) AS
SELECT
    id,
    topic,
    difficulty,
    question_text,
    options,
    created_at
FROM questions;

GRANT SELECT ON questions_public TO anon, authenticated, service_role;

-- Players: lock down writes & direct enumeration (managed by SECURITY DEFINER RPCs)
DROP POLICY IF EXISTS "Anyone can read players" ON players;
DROP POLICY IF EXISTS "Anyone can create player" ON players;
DROP POLICY IF EXISTS "Anyone can update player" ON players;
REVOKE ALL ON players FROM anon, authenticated;

-- Rooms: block room code scraping and direct client writes
DROP POLICY IF EXISTS "Anyone can read rooms" ON rooms;
DROP POLICY IF EXISTS "Anyone can create rooms" ON rooms;
REVOKE ALL ON rooms FROM anon, authenticated;

-- Matches: allow Realtime SELECT safely (no secrets), revoke all client writes
DROP POLICY IF EXISTS "Anyone can create matches" ON matches;
DROP POLICY IF EXISTS "Anyone can update matches" ON matches;
DROP POLICY IF EXISTS "Anyone can read matches" ON matches;
CREATE POLICY "Participants or public session can read matches" ON matches
    FOR SELECT USING (
        auth.uid() IS NULL
        OR EXISTS (
            SELECT 1 FROM players p
            WHERE p.auth_id = auth.uid()
              AND (p.id = matches.player1_id OR p.id = matches.player2_id)
        )
    );
REVOKE INSERT, UPDATE, DELETE ON matches FROM anon, authenticated;

-- Match questions, answers, scores: revoke client writes; match_scores remains readable for Realtime
DROP POLICY IF EXISTS "Anyone can read match questions" ON match_questions;
DROP POLICY IF EXISTS "Anyone can insert match questions" ON match_questions;
REVOKE ALL ON match_questions FROM anon, authenticated;

DROP POLICY IF EXISTS "Anyone can read player answers" ON player_answers;
DROP POLICY IF EXISTS "Anyone can insert player answers" ON player_answers;
DROP POLICY IF EXISTS "Match players can insert answers" ON player_answers;
REVOKE ALL ON player_answers FROM anon, authenticated;

DROP POLICY IF EXISTS "Anyone can insert match scores" ON match_scores;
DROP POLICY IF EXISTS "Match players can insert scores" ON match_scores;
DROP POLICY IF EXISTS "Anyone can read match scores" ON match_scores;
CREATE POLICY "Participants or public session can read match scores" ON match_scores
    FOR SELECT USING (
        auth.uid() IS NULL
        OR EXISTS (
            SELECT 1 FROM matches m
            JOIN players p ON (p.id = m.player1_id OR p.id = m.player2_id)
            WHERE m.id = match_scores.match_id
              AND p.auth_id = auth.uid()
        )
    );
REVOKE INSERT, UPDATE, DELETE ON match_scores FROM anon, authenticated;

-- Match summaries: public read-only (populated exclusively by SECURITY DEFINER trigger)
REVOKE INSERT, UPDATE, DELETE ON match_summaries FROM anon, authenticated;

-- 4. Private Helper Functions
CREATE OR REPLACE FUNCTION _generate_room_code()
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_chars CONSTANT TEXT := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    v_bytes BYTEA := decode(replace(gen_random_uuid()::TEXT, '-', ''), 'hex');
    v_code TEXT := '';
    v_i INTEGER;
BEGIN
    FOR v_i IN 0..5 LOOP
        v_code := v_code || substr(v_chars, (get_byte(v_bytes, v_i) & 31) + 1, 1);
    END LOOP;
    RETURN v_code;
END;
$$;

CREATE OR REPLACE FUNCTION _assert_player_caller(
    p_player_id UUID,
    p_player_secret UUID DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_player_auth_id UUID;
    v_secret UUID;
BEGIN
    IF p_player_id IS NULL THEN
        RAISE EXCEPTION 'Player identity is required';
    END IF;

    SELECT auth_id INTO v_player_auth_id
    FROM players
    WHERE id = p_player_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Player not found';
    END IF;

    -- Strong JWT ownership check when player is linked to Supabase Auth
    IF v_player_auth_id IS NOT NULL THEN
        IF v_auth_uid IS NULL OR v_auth_uid != v_player_auth_id THEN
            RAISE EXCEPTION 'Unauthorized player identity';
        END IF;
        RETURN;
    END IF;

    -- Secret verification fallback when Anonymous Auth is disabled
    SELECT secret INTO v_secret
    FROM player_secrets
    WHERE player_id = p_player_id;

    IF v_secret IS NULL OR p_player_secret IS NULL OR p_player_secret != v_secret THEN
        RAISE EXCEPTION 'Unauthorized player credentials';
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION _resolve_or_upsert_player(
    p_display_name TEXT,
    p_player_id UUID DEFAULT NULL,
    p_player_secret UUID DEFAULT NULL
)
RETURNS TABLE (player_id UUID, player_secret UUID)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_clean_name TEXT := btrim(COALESCE(p_display_name, ''));
    v_auth_uid UUID := auth.uid();
    v_player_id UUID;
    v_secret UUID;
    v_existing_auth UUID;
BEGIN
    IF char_length(v_clean_name) < 2 OR char_length(v_clean_name) > 30 THEN
        RAISE EXCEPTION 'Display name must be 2-30 characters';
    END IF;

    IF v_auth_uid IS NOT NULL THEN
        INSERT INTO players (display_name, auth_id)
        VALUES (v_clean_name, v_auth_uid)
        ON CONFLICT (auth_id) WHERE auth_id IS NOT NULL
        DO UPDATE SET
            display_name = EXCLUDED.display_name,
            updated_at = NOW()
        RETURNING id INTO v_player_id;

        INSERT INTO player_secrets (player_id)
        VALUES (v_player_id)
        ON CONFLICT (player_id) DO NOTHING;

        SELECT ps.secret INTO v_secret
        FROM player_secrets ps
        WHERE ps.player_id = v_player_id;

        RETURN QUERY SELECT v_player_id, v_secret;
        RETURN;
    END IF;

    -- Non-JWT fallback: reuse existing player only with valid secret
    IF p_player_id IS NOT NULL AND p_player_secret IS NOT NULL THEN
        SELECT p.auth_id, ps.secret
        INTO v_existing_auth, v_secret
        FROM players p
        JOIN player_secrets ps ON ps.player_id = p.id
        WHERE p.id = p_player_id;

        IF FOUND AND v_existing_auth IS NULL AND v_secret = p_player_secret THEN
            UPDATE players
            SET display_name = v_clean_name,
                updated_at = NOW()
            WHERE id = p_player_id;

            RETURN QUERY SELECT p_player_id, v_secret;
            RETURN;
        END IF;
    END IF;

    INSERT INTO players (display_name)
    VALUES (v_clean_name)
    RETURNING id INTO v_player_id;

    INSERT INTO player_secrets (player_id)
    VALUES (v_player_id)
    RETURNING secret INTO v_secret;

    RETURN QUERY SELECT v_player_id, v_secret;
END;
$$;

REVOKE ALL ON FUNCTION _generate_room_code() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION _assert_player_caller(UUID, UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION _resolve_or_upsert_player(TEXT, UUID, UUID) FROM PUBLIC, anon, authenticated;

-- 5. Hardened Match Summary Trigger Function
CREATE OR REPLACE FUNCTION generate_match_summary()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    p1_score INTEGER;
    p2_score INTEGER;
    p1_correct INTEGER;
    p2_correct INTEGER;
    p1_total INTEGER;
    p2_total INTEGER;
    p1_avg_time INTEGER;
    p2_avg_time INTEGER;
    total_duration INTEGER;
    winner UUID;
BEGIN
    IF NEW.status = 'finished'
       AND OLD.status IS DISTINCT FROM 'finished'
       AND NEW.player2_id IS NOT NULL THEN

        SELECT
            COALESCE(SUM(ms.total_points), 0),
            COALESCE(SUM(CASE WHEN pa.is_correct THEN 1 ELSE 0 END), 0),
            COALESCE(COUNT(pa.id), 0),
            COALESCE(AVG(pa.time_taken_ms)::INTEGER, 0)
        INTO p1_score, p1_correct, p1_total, p1_avg_time
        FROM player_answers pa
        LEFT JOIN match_scores ms
            ON ms.match_id = pa.match_id
           AND ms.player_id = pa.player_id
           AND ms.question_id = pa.question_id
        WHERE pa.match_id = NEW.id AND pa.player_id = NEW.player1_id;

        SELECT
            COALESCE(SUM(ms.total_points), 0),
            COALESCE(SUM(CASE WHEN pa.is_correct THEN 1 ELSE 0 END), 0),
            COALESCE(COUNT(pa.id), 0),
            COALESCE(AVG(pa.time_taken_ms)::INTEGER, 0)
        INTO p2_score, p2_correct, p2_total, p2_avg_time
        FROM player_answers pa
        LEFT JOIN match_scores ms
            ON ms.match_id = pa.match_id
           AND ms.player_id = pa.player_id
           AND ms.question_id = pa.question_id
        WHERE pa.match_id = NEW.id AND pa.player_id = NEW.player2_id;

        -- Explicit forfeit overrides score comparison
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

        INSERT INTO match_summaries (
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
        ON CONFLICT (match_id) DO NOTHING;
    END IF;

    RETURN NEW;
END;
$$;

-- 6. Atomic Room & Match Creation RPC (replaces 6 sequential queries with 1 RTT)
CREATE OR REPLACE FUNCTION create_room_and_match(
    p_display_name TEXT,
    p_topic TEXT,
    p_difficulty difficulty_level,
    p_question_count INTEGER,
    p_time_per_question INTEGER,
    p_player_id UUID DEFAULT NULL,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_player_id UUID;
    v_player_secret UUID;
    v_recent_count INTEGER;
    v_code TEXT;
    v_room_id UUID;
    v_match_id UUID;
    v_attempt INTEGER := 0;
BEGIN
    IF p_topic NOT IN ('General Knowledge', 'Science', 'History', 'Pop Culture', 'Sports') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid trivia topic');
    END IF;

    IF p_question_count NOT IN (5, 10, 15) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Question count must be 5, 10, or 15');
    END IF;

    IF p_time_per_question NOT IN (10, 15, 20, 30) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Time per question must be 10, 15, 20, or 30 seconds');
    END IF;

    SELECT r.player_id, r.player_secret
    INTO v_player_id, v_player_secret
    FROM _resolve_or_upsert_player(p_display_name, p_player_id, p_player_secret) r;

    -- Rate limit: max 10 active/recent rooms hosted per hour per player
    SELECT COUNT(*) INTO v_recent_count
    FROM rooms
    WHERE host_id = v_player_id
      AND created_at >= NOW() - INTERVAL '1 hour';

    IF v_recent_count >= 10 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Rate limit exceeded: Maximum 10 rooms hosted per hour');
    END IF;

    -- Collision-safe CSPRNG room code insertion
    WHILE v_attempt < 10 LOOP
        v_attempt := v_attempt + 1;
        v_code := _generate_room_code();
        BEGIN
            INSERT INTO rooms (code, host_id, topic, difficulty, question_count, time_per_question)
            VALUES (v_code, v_player_id, p_topic, p_difficulty, p_question_count, p_time_per_question)
            RETURNING id INTO v_room_id;
            EXIT;
        EXCEPTION
            WHEN unique_violation THEN
                v_room_id := NULL;
        END;
    END LOOP;

    IF v_room_id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Failed to allocate unique room code');
    END IF;

    INSERT INTO matches (room_id, player1_id, status)
    VALUES (v_room_id, v_player_id, 'waiting')
    RETURNING id INTO v_match_id;

    RETURN jsonb_build_object(
        'success', true,
        'roomCode', v_code,
        'matchId', v_match_id,
        'playerId', v_player_id,
        'playerSecret', v_player_secret,
        'roomSettings', jsonb_build_object(
            'topic', p_topic,
            'difficulty', p_difficulty,
            'questionCount', p_question_count,
            'timePerQuestion', p_time_per_question
        )
    );
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$$;

-- 7. Atomic Join & Match Setup RPC (replaces old unhardened 2-arg signature)
DROP FUNCTION IF EXISTS join_and_setup_match(UUID, UUID);

CREATE OR REPLACE FUNCTION join_and_setup_match(
    p_room_code TEXT,
    p_display_name TEXT,
    p_player_id UUID DEFAULT NULL,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_clean_code TEXT := upper(regexp_replace(COALESCE(p_room_code, ''), '[^A-Za-z0-9]', '', 'g'));
    v_player2_id UUID;
    v_player2_secret UUID;
    v_room RECORD;
    v_match RECORD;
    v_host_name TEXT;
    v_selected_ids UUID[] := ARRAY[]::UUID[];
    v_extra_ids UUID[];
    v_needed INTEGER;
    v_now TIMESTAMPTZ := NOW();
    v_questions_json JSONB;
BEGIN
    IF char_length(v_clean_code) != 6 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Room code must be 6 characters');
    END IF;

    SELECT * INTO v_room
    FROM rooms
    WHERE code = v_clean_code;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Room not found');
    END IF;

    IF v_room.expires_at < v_now THEN
        RETURN jsonb_build_object('success', false, 'error', 'Room has expired');
    END IF;

    SELECT r.player_id, r.player_secret
    INTO v_player2_id, v_player2_secret
    FROM _resolve_or_upsert_player(p_display_name, p_player_id, p_player_secret) r;

    -- Lock match row to prevent simultaneous joins
    SELECT * INTO v_match
    FROM matches
    WHERE room_id = v_room.id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match not found');
    END IF;

    IF v_match.player1_id = v_player2_id THEN
        RETURN jsonb_build_object('success', false, 'error', 'You are already hosting this table');
    END IF;

    IF v_match.status != 'waiting' THEN
        RETURN jsonb_build_object('success', false, 'error', format('Cannot join: match is %s', v_match.status));
    END IF;

    IF v_match.player2_id IS NOT NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Room is full');
    END IF;

    -- Tiered question selection preserving higher-relevance tiers before topping up
    SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::UUID[]) INTO v_selected_ids
    FROM (
        SELECT id FROM questions
        WHERE topic = v_room.topic AND difficulty = v_room.difficulty
        ORDER BY RANDOM()
        LIMIT v_room.question_count
    ) t1;

    v_needed := v_room.question_count - COALESCE(CARDINALITY(v_selected_ids), 0);
    IF v_needed > 0 THEN
        SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::UUID[]) INTO v_extra_ids
        FROM (
            SELECT id FROM questions
            WHERE topic = v_room.topic
              AND NOT (id = ANY(v_selected_ids))
            ORDER BY RANDOM()
            LIMIT v_needed
        ) t2;
        v_selected_ids := v_selected_ids || v_extra_ids;
    END IF;

    v_needed := v_room.question_count - COALESCE(CARDINALITY(v_selected_ids), 0);
    IF v_needed > 0 THEN
        SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::UUID[]) INTO v_extra_ids
        FROM (
            SELECT id FROM questions
            WHERE NOT (id = ANY(v_selected_ids))
            ORDER BY RANDOM()
            LIMIT v_needed
        ) t3;
        v_selected_ids := v_selected_ids || v_extra_ids;
    END IF;

    IF COALESCE(CARDINALITY(v_selected_ids), 0) < v_room.question_count THEN
        RETURN jsonb_build_object('success', false, 'error', 'Insufficient questions in database', 'code', 'INSUFFICIENT_QUESTIONS', 'topic', v_room.topic, 'difficulty', v_room.difficulty);
    END IF;

    UPDATE matches
    SET player2_id = v_player2_id,
        status = 'active',
        started_at = v_now,
        updated_at = v_now
    WHERE id = v_match.id;

    -- Single set-based insert instead of row-by-row loop
    INSERT INTO match_questions (match_id, question_id, question_order, started_at)
    SELECT
        v_match.id,
        u.q_id,
        u.ord::INTEGER,
        CASE WHEN u.ord = 1 THEN v_now ELSE NULL END
    FROM UNNEST(v_selected_ids) WITH ORDINALITY AS u(q_id, ord);

    -- Seed server-side question 1 timers for both players
    INSERT INTO player_question_starts (match_id, player_id, question_order, started_at)
    VALUES
        (v_match.id, v_match.player1_id, 1, v_now),
        (v_match.id, v_player2_id, 1, v_now)
    ON CONFLICT DO NOTHING;

    SELECT display_name INTO v_host_name
    FROM players
    WHERE id = v_match.player1_id;

    -- Return sanitized public questions to save an entire roundtrip for Guest
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'question_order', mq.question_order,
                'id', q.id,
                'topic', q.topic,
                'difficulty', q.difficulty,
                'question_text', q.question_text,
                'options', q.options
            )
            ORDER BY mq.question_order ASC
        ),
        '[]'::JSONB
    )
    INTO v_questions_json
    FROM match_questions mq
    JOIN questions q ON q.id = mq.question_id
    WHERE mq.match_id = v_match.id;

    RETURN jsonb_build_object(
        'success', true,
        'matchId', v_match.id,
        'playerId', v_player2_id,
        'playerSecret', v_player2_secret,
        'opponent', jsonb_build_object(
            'id', v_match.player1_id,
            'displayName', COALESCE(v_host_name, 'Host')
        ),
        'roomSettings', jsonb_build_object(
            'topic', v_room.topic,
            'difficulty', v_room.difficulty,
            'questionCount', v_room.question_count,
            'timePerQuestion', v_room.time_per_question
        ),
        'questions', v_questions_json
    );
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$$;

-- 8. Cancel Waiting Room RPC (Host lobby abort)
CREATE OR REPLACE FUNCTION cancel_waiting_room(
    p_match_id UUID,
    p_player_id UUID,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_match RECORD;
BEGIN
    PERFORM _assert_player_caller(p_player_id, p_player_secret);

    SELECT * INTO v_match
    FROM matches
    WHERE id = p_match_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match not found');
    END IF;

    IF v_match.player1_id != p_player_id OR v_match.status != 'waiting' OR v_match.player2_id IS NOT NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Cannot cancel match once active');
    END IF;

    UPDATE matches
    SET status = 'abandoned', updated_at = NOW()
    WHERE id = p_match_id;

    UPDATE rooms
    SET code = NULL, expires_at = NOW()
    WHERE id = v_match.room_id;

    RETURN jsonb_build_object('success', true);
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$$;

-- 9. Single-Roundtrip Arena Bootstrap & Resync RPC
CREATE OR REPLACE FUNCTION get_match_arena_state(
    p_match_id UUID,
    p_player_id UUID,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_match RECORD;
    v_room RECORD;
    v_opp_id UUID;
    v_my_name TEXT;
    v_opp_name TEXT;
    v_my_score INTEGER := 0;
    v_opp_score INTEGER := 0;
    v_my_streak INTEGER := 0;
    v_opp_streak INTEGER := 0;
    v_my_answered INTEGER := 0;
    v_opp_answered INTEGER := 0;
    v_next_order INTEGER := 1;
    v_q_started_at TIMESTAMPTZ;
    v_q_elapsed_ms INTEGER := 0;
    v_questions_json JSONB;
BEGIN
    PERFORM _assert_player_caller(p_player_id, p_player_secret);

    SELECT * INTO v_match
    FROM matches
    WHERE id = p_match_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match not found');
    END IF;

    IF v_match.player1_id != p_player_id AND (v_match.player2_id IS NULL OR v_match.player2_id != p_player_id) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Unauthorized match access');
    END IF;

    SELECT * INTO v_room
    FROM rooms
    WHERE id = v_match.room_id;

    v_opp_id := CASE WHEN v_match.player1_id = p_player_id THEN v_match.player2_id ELSE v_match.player1_id END;

    SELECT display_name INTO v_my_name FROM players WHERE id = p_player_id;
    IF v_opp_id IS NOT NULL THEN
        SELECT display_name INTO v_opp_name FROM players WHERE id = v_opp_id;
    END IF;

    -- Aggregate scores and latest deterministic streaks
    SELECT
        COALESCE(SUM(total_points) FILTER (WHERE player_id = p_player_id), 0),
        COALESCE(SUM(total_points) FILTER (WHERE player_id = v_opp_id), 0)
    INTO v_my_score, v_opp_score
    FROM match_scores
    WHERE match_id = p_match_id;

    SELECT ms.current_streak INTO v_my_streak
    FROM match_scores ms
    JOIN match_questions mq ON mq.match_id = ms.match_id AND mq.question_id = ms.question_id
    WHERE ms.match_id = p_match_id AND ms.player_id = p_player_id
    ORDER BY mq.question_order DESC
    LIMIT 1;

    IF v_opp_id IS NOT NULL THEN
        SELECT ms.current_streak INTO v_opp_streak
        FROM match_scores ms
        JOIN match_questions mq ON mq.match_id = ms.match_id AND mq.question_id = ms.question_id
        WHERE ms.match_id = p_match_id AND ms.player_id = v_opp_id
        ORDER BY mq.question_order DESC
        LIMIT 1;
    END IF;

    SELECT
        COUNT(*) FILTER (WHERE player_id = p_player_id),
        COUNT(*) FILTER (WHERE player_id = v_opp_id)
    INTO v_my_answered, v_opp_answered
    FROM player_answers
    WHERE match_id = p_match_id;

    v_next_order := v_my_answered + 1;

    -- Ensure active question has a server-anchored start time for this player
    IF v_match.status = 'active' AND v_next_order <= v_room.question_count THEN
        INSERT INTO player_question_starts (match_id, player_id, question_order, started_at)
        VALUES (p_match_id, p_player_id, v_next_order, NOW())
        ON CONFLICT DO NOTHING;

        SELECT started_at INTO v_q_started_at
        FROM player_question_starts
        WHERE match_id = p_match_id
          AND player_id = p_player_id
          AND question_order = v_next_order;

        v_q_elapsed_ms := GREATEST(0, FLOOR(EXTRACT(EPOCH FROM (NOW() - COALESCE(v_q_started_at, NOW()))) * 1000)::INTEGER);
    END IF;

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'question_order', mq.question_order,
                'id', q.id,
                'topic', q.topic,
                'difficulty', q.difficulty,
                'question_text', q.question_text,
                'options', q.options
            )
            ORDER BY mq.question_order ASC
        ),
        '[]'::JSONB
    )
    INTO v_questions_json
    FROM match_questions mq
    JOIN questions q ON q.id = mq.question_id
    WHERE mq.match_id = p_match_id;

    RETURN jsonb_build_object(
        'success', true,
        'match', jsonb_build_object(
            'id', v_match.id,
            'status', v_match.status,
            'player1Id', v_match.player1_id,
            'player2Id', v_match.player2_id,
            'forfeitedBy', v_match.forfeited_by
        ),
        'roomSettings', jsonb_build_object(
            'topic', v_room.topic,
            'difficulty', v_room.difficulty,
            'questionCount', v_room.question_count,
            'timePerQuestion', v_room.time_per_question
        ),
        'players', jsonb_build_object(
            'myName', COALESCE(v_my_name, 'You'),
            'opponentId', v_opp_id,
            'opponentName', COALESCE(v_opp_name, 'Opponent')
        ),
        'scores', jsonb_build_object(
            'myScore', v_my_score,
            'opponentScore', v_opp_score,
            'myStreak', COALESCE(v_my_streak, 0),
            'opponentStreak', COALESCE(v_opp_streak, 0)
        ),
        'progress', jsonb_build_object(
            'myAnsweredCount', v_my_answered,
            'nextOrder', v_next_order,
            'opponentAnsweredCount', v_opp_answered,
            'opponentQuestionOrder', LEAST(v_opp_answered + 1, v_room.question_count),
            'questionElapsedMs', v_q_elapsed_ms
        ),
        'questions', v_questions_json
    );
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$$;

-- 10. Hardened Server-Authoritative Answer Submission RPC (Idempotent & Race-Safe)
DROP FUNCTION IF EXISTS submit_player_answer(UUID, UUID, UUID, INTEGER, INTEGER);

CREATE OR REPLACE FUNCTION submit_player_answer(
    p_match_id UUID,
    p_player_id UUID,
    p_question_id UUID,
    p_selected_answer_index INTEGER,
    p_time_taken_ms INTEGER,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_match RECORD;
    v_room RECORD;
    v_question_order INTEGER;
    v_q_started_at TIMESTAMPTZ;
    v_existing_ans RECORD;
    v_existing_score RECORD;
    v_correct_answer_index INTEGER;
    v_explanation TEXT;
    v_effective_index INTEGER;
    v_is_correct BOOLEAN;
    v_base_points INTEGER := 0;
    v_time_bonus INTEGER := 0;
    v_streak_multiplier DECIMAL(3,2) := 1.0;
    v_total_points INTEGER := 0;
    v_current_streak INTEGER := 0;
    v_prev_streak INTEGER := 0;
    v_time_limit_ms INTEGER;
    v_server_elapsed_ms INTEGER;
    v_clamped_client_ms INTEGER;
    v_effective_time_ms INTEGER;
    v_p1_answers INTEGER := 0;
    v_p2_answers INTEGER := 0;
    v_match_complete BOOLEAN := false;
BEGIN
    PERFORM _assert_player_caller(p_player_id, p_player_secret);

    IF p_selected_answer_index IS NULL OR p_selected_answer_index < -1 OR p_selected_answer_index > 3 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid answer index');
    END IF;

    -- Lock match row to serialize concurrent end-of-match completions
    SELECT * INTO v_match
    FROM matches
    WHERE id = p_match_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match not found');
    END IF;

    IF v_match.player1_id != p_player_id AND (v_match.player2_id IS NULL OR v_match.player2_id != p_player_id) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Player is not in this match');
    END IF;

    -- Verify question belongs to this match
    SELECT question_order INTO v_question_order
    FROM match_questions
    WHERE match_id = p_match_id AND question_id = p_question_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Question does not belong to this match');
    END IF;

    SELECT * INTO v_room
    FROM rooms
    WHERE id = v_match.room_id;

    SELECT correct_answer_index, explanation
    INTO v_correct_answer_index, v_explanation
    FROM questions
    WHERE id = p_question_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Question not found');
    END IF;

    -- Idempotency: return prior stored score if retry hits an already-submitted question
    SELECT * INTO v_existing_ans
    FROM player_answers
    WHERE match_id = p_match_id AND player_id = p_player_id AND question_id = p_question_id;

    IF FOUND THEN
        SELECT * INTO v_existing_score
        FROM match_scores
        WHERE match_id = p_match_id AND player_id = p_player_id AND question_id = p_question_id;

        RETURN jsonb_build_object(
            'success', true,
            'alreadySubmitted', true,
            'isCorrect', v_existing_ans.is_correct,
            'correctAnswerIndex', v_correct_answer_index,
            'explanation', v_explanation,
            'score', jsonb_build_object(
                'basePoints', COALESCE(v_existing_score.base_points, 0),
                'timeBonus', COALESCE(v_existing_score.time_bonus, 0),
                'streakMultiplier', COALESCE(v_existing_score.streak_multiplier, 1.0),
                'totalPoints', COALESCE(v_existing_score.total_points, 0),
                'currentStreak', COALESCE(v_existing_score.current_streak, 0)
            ),
            'matchComplete', (v_match.status = 'finished')
        );
    END IF;

    IF v_match.status != 'active' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match is not active');
    END IF;

    -- Server-anchored elapsed time validation (prevents forged 0ms bonuses & post-expiry submits)
    SELECT started_at INTO v_q_started_at
    FROM player_question_starts
    WHERE match_id = p_match_id
      AND player_id = p_player_id
      AND question_order = v_question_order;

    IF v_q_started_at IS NULL THEN
        v_q_started_at := COALESCE(v_match.started_at, NOW());
    END IF;

    v_time_limit_ms := v_room.time_per_question * 1000;
    v_server_elapsed_ms := GREATEST(0, FLOOR(EXTRACT(EPOCH FROM (NOW() - v_q_started_at)) * 1000)::INTEGER);

    -- Allow 2000ms network/rendering grace buffer on deadline
    IF p_selected_answer_index = -1 OR v_server_elapsed_ms > (v_time_limit_ms + 2000) THEN
        v_effective_index := -1;
        v_is_correct := false;
        v_effective_time_ms := v_time_limit_ms;
    ELSE
        v_effective_index := p_selected_answer_index;
        v_is_correct := (v_effective_index = v_correct_answer_index);
        v_clamped_client_ms := GREATEST(0, LEAST(COALESCE(p_time_taken_ms, v_server_elapsed_ms), v_time_limit_ms));
        v_effective_time_ms := LEAST(
            v_time_limit_ms,
            GREATEST(v_clamped_client_ms, GREATEST(0, v_server_elapsed_ms - 500))
        );
    END IF;

    IF v_is_correct THEN
        v_base_points := 100;
        v_time_bonus := ROUND(((v_time_limit_ms - v_effective_time_ms)::NUMERIC / v_time_limit_ms::NUMERIC) * 50);

        SELECT ms.current_streak INTO v_prev_streak
        FROM match_scores ms
        JOIN match_questions mq ON mq.match_id = ms.match_id AND mq.question_id = ms.question_id
        WHERE ms.match_id = p_match_id AND ms.player_id = p_player_id
        ORDER BY mq.question_order DESC
        LIMIT 1;

        v_current_streak := COALESCE(v_prev_streak, 0) + 1;

        IF v_current_streak = 1 THEN
            v_streak_multiplier := 1.0;
        ELSIF v_current_streak = 2 THEN
            v_streak_multiplier := 1.1;
        ELSE
            v_streak_multiplier := 1.3;
        END IF;

        v_total_points := ROUND((v_base_points + v_time_bonus) * v_streak_multiplier);
    END IF;

    INSERT INTO player_answers (
        match_id, player_id, question_id,
        selected_answer_index, is_correct, time_taken_ms, submitted_at
    ) VALUES (
        p_match_id, p_player_id, p_question_id,
        v_effective_index, v_is_correct, v_effective_time_ms, NOW()
    );

    INSERT INTO match_scores (
        match_id, player_id, question_id,
        base_points, time_bonus, streak_multiplier,
        total_points, current_streak
    ) VALUES (
        p_match_id, p_player_id, p_question_id,
        v_base_points, v_time_bonus, v_streak_multiplier,
        v_total_points, v_current_streak
    );

    -- Start server clock for the player's next question
    IF v_question_order < v_room.question_count THEN
        INSERT INTO player_question_starts (match_id, player_id, question_order, started_at)
        VALUES (p_match_id, p_player_id, v_question_order + 1, NOW())
        ON CONFLICT DO NOTHING;
    END IF;

    -- Check per-player completion (safe under match FOR UPDATE lock)
    SELECT
        COUNT(*) FILTER (WHERE player_id = v_match.player1_id),
        COUNT(*) FILTER (WHERE player_id = v_match.player2_id)
    INTO v_p1_answers, v_p2_answers
    FROM player_answers
    WHERE match_id = p_match_id;

    IF v_p1_answers >= v_room.question_count AND v_p2_answers >= v_room.question_count THEN
        UPDATE matches
        SET status = 'finished',
            finished_at = NOW(),
            updated_at = NOW()
        WHERE id = p_match_id;
        v_match_complete := true;
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'isCorrect', v_is_correct,
        'timedOut', (v_effective_index = -1),
        'correctAnswerIndex', v_correct_answer_index,
        'explanation', v_explanation,
        'score', jsonb_build_object(
            'basePoints', v_base_points,
            'timeBonus', v_time_bonus,
            'streakMultiplier', v_streak_multiplier,
            'totalPoints', v_total_points,
            'currentStreak', v_current_streak
        ),
        'matchComplete', v_match_complete
    );
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$$;

-- 11. Hardened Forfeit Match RPC (Server Grace Period + Voluntary Concede)
DROP FUNCTION IF EXISTS forfeit_match(UUID, UUID);

CREATE OR REPLACE FUNCTION forfeit_match(
    p_match_id UUID,
    p_player_id UUID,
    p_player_secret UUID DEFAULT NULL,
    p_voluntary BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_match RECORD;
    v_question_count INTEGER;
    v_caller_answers INTEGER := 0;
    v_last_caller_submit TIMESTAMPTZ;
    v_opponent_id UUID;
BEGIN
    PERFORM _assert_player_caller(p_player_id, p_player_secret);

    SELECT * INTO v_match
    FROM matches
    WHERE id = p_match_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match not found');
    END IF;

    IF v_match.player1_id != p_player_id AND (v_match.player2_id IS NULL OR v_match.player2_id != p_player_id) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Player not in this match');
    END IF;

    IF v_match.status = 'finished' THEN
        RETURN jsonb_build_object('success', true, 'matchComplete', true, 'alreadyFinished', true);
    END IF;

    IF v_match.status != 'active' OR v_match.player2_id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Only active matches can be concluded');
    END IF;

    SELECT question_count INTO v_question_count
    FROM rooms
    WHERE id = v_match.room_id;

    v_opponent_id := CASE WHEN v_match.player1_id = p_player_id THEN v_match.player2_id ELSE v_match.player1_id END;

    IF p_voluntary THEN
        UPDATE matches
        SET status = 'finished',
            forfeited_by = p_player_id,
            forfeit_reason = 'player_forfeit',
            finished_at = NOW(),
            updated_at = NOW()
        WHERE id = p_match_id;

        RETURN jsonb_build_object('success', true, 'matchComplete', true);
    END IF;

    SELECT COUNT(*), MAX(submitted_at)
    INTO v_caller_answers, v_last_caller_submit
    FROM player_answers
    WHERE match_id = p_match_id AND player_id = p_player_id;

    IF v_caller_answers < v_question_count THEN
        RETURN jsonb_build_object('success', false, 'error', 'Finish all questions before claiming opponent forfeit');
    END IF;

    IF v_last_caller_submit IS NOT NULL AND v_last_caller_submit > NOW() - INTERVAL '28 seconds' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Opponent grace period is still active');
    END IF;

    UPDATE matches
    SET status = 'finished',
        forfeited_by = v_opponent_id,
        forfeit_reason = 'opponent_timeout',
        finished_at = NOW(),
        updated_at = NOW()
    WHERE id = p_match_id;

    RETURN jsonb_build_object('success', true, 'matchComplete', true);
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$$;

-- 12. Single-Roundtrip Results Fetch RPC
CREATE OR REPLACE FUNCTION get_match_results(p_match_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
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
BEGIN
    SELECT * INTO v_match FROM matches WHERE id = p_match_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match not found');
    END IF;

    SELECT * INTO v_room FROM rooms WHERE id = v_match.room_id;
    SELECT id, display_name INTO v_p1 FROM players WHERE id = v_match.player1_id;
    IF v_match.player2_id IS NOT NULL THEN
        SELECT id, display_name INTO v_p2 FROM players WHERE id = v_match.player2_id;
    END IF;

    SELECT * INTO v_summary FROM match_summaries WHERE match_id = p_match_id;

    IF NOT FOUND THEN
        SELECT
            COALESCE(SUM(ms.total_points), 0),
            COALESCE(SUM(CASE WHEN pa.is_correct THEN 1 ELSE 0 END), 0),
            COALESCE(COUNT(pa.id), 0),
            COALESCE(AVG(pa.time_taken_ms)::INTEGER, 0)
        INTO v_p1_score, v_p1_correct, v_p1_total, v_p1_avg
        FROM player_answers pa
        LEFT JOIN match_scores ms
            ON ms.match_id = pa.match_id AND ms.player_id = pa.player_id AND ms.question_id = pa.question_id
        WHERE pa.match_id = p_match_id AND pa.player_id = v_match.player1_id;

        IF v_match.player2_id IS NOT NULL THEN
            SELECT
                COALESCE(SUM(ms.total_points), 0),
                COALESCE(SUM(CASE WHEN pa.is_correct THEN 1 ELSE 0 END), 0),
                COALESCE(COUNT(pa.id), 0),
                COALESCE(AVG(pa.time_taken_ms)::INTEGER, 0)
            INTO v_p2_score, v_p2_correct, v_p2_total, v_p2_avg
            FROM player_answers pa
            LEFT JOIN match_scores ms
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
            'player1', jsonb_build_object('id', v_p1.id, 'display_name', COALESCE(v_p1.display_name, 'Host')),
            'player2', CASE WHEN v_p2.id IS NOT NULL THEN jsonb_build_object('id', v_p2.id, 'display_name', COALESCE(v_p2.display_name, 'Guest')) ELSE NULL END,
            'roomSettings', jsonb_build_object(
                'topic', v_room.topic,
                'difficulty', v_room.difficulty,
                'questionCount', v_room.question_count,
                'timePerQuestion', v_room.time_per_question
            ),
            'forfeitedBy', v_match.forfeited_by,
            'forfeitReason', v_match.forfeit_reason,
            'matchStatus', v_match.status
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
        'player1', jsonb_build_object('id', v_p1.id, 'display_name', COALESCE(v_p1.display_name, 'Host')),
        'player2', CASE WHEN v_p2.id IS NOT NULL THEN jsonb_build_object('id', v_p2.id, 'display_name', COALESCE(v_p2.display_name, 'Guest')) ELSE NULL END,
        'roomSettings', jsonb_build_object(
            'topic', v_room.topic,
            'difficulty', v_room.difficulty,
            'questionCount', v_room.question_count,
            'timePerQuestion', v_room.time_per_question
        ),
        'forfeitedBy', v_match.forfeited_by,
        'forfeitReason', v_match.forfeit_reason,
        'matchStatus', v_match.status
    );
END;
$$;

-- 13. Hardened Cleanup Function (service_role ONLY; preserves finished match summaries!)
CREATE OR REPLACE FUNCTION cleanup_stale_rooms_and_matches()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_retired_codes INTEGER := 0;
    v_deleted_rooms INTEGER := 0;
    v_abandoned_waiting INTEGER := 0;
    v_abandoned_active INTEGER := 0;
BEGIN
    -- 1. Retire room codes on expired finished rooms WITHOUT deleting finished matches/summaries
    WITH retired AS (
        UPDATE rooms r
        SET code = NULL
        WHERE r.expires_at < NOW()
          AND r.code IS NOT NULL
          AND EXISTS (
              SELECT 1 FROM matches m
              WHERE m.room_id = r.id AND m.status = 'finished'
          )
        RETURNING r.id
    )
    SELECT COUNT(*) INTO v_retired_codes FROM retired;

    -- 2. Mark waiting matches older than 30 mins as abandoned
    WITH abandoned AS (
        UPDATE matches
        SET status = 'abandoned', updated_at = NOW()
        WHERE status = 'waiting'
          AND created_at < NOW() - INTERVAL '30 minutes'
          AND player2_id IS NULL
        RETURNING id
    )
    SELECT COUNT(*) INTO v_abandoned_waiting FROM abandoned;

    -- 3. Mark active matches with no answer activity for 2 hours as abandoned
    WITH abandoned_act AS (
        UPDATE matches m
        SET status = 'abandoned', updated_at = NOW()
        WHERE m.status = 'active'
          AND m.started_at < NOW() - INTERVAL '2 hours'
          AND NOT EXISTS (
              SELECT 1 FROM player_answers pa
              WHERE pa.match_id = m.id
                AND pa.submitted_at > NOW() - INTERVAL '2 hours'
          )
        RETURNING m.id
    )
    SELECT COUNT(*) INTO v_abandoned_active FROM abandoned_act;

    -- 4. Delete ONLY expired non-finished rooms (safe cascade cleanup of dead lobbies)
    WITH deleted AS (
        DELETE FROM rooms r
        WHERE r.expires_at < NOW()
          AND NOT EXISTS (
              SELECT 1 FROM matches m
              WHERE m.room_id = r.id AND m.status = 'finished'
          )
        RETURNING r.id
    )
    SELECT COUNT(*) INTO v_deleted_rooms FROM deleted;

    RETURN jsonb_build_object(
        'success', true,
        'retired_codes', v_retired_codes,
        'deleted_rooms', v_deleted_rooms,
        'abandoned_waiting', v_abandoned_waiting,
        'abandoned_active', v_abandoned_active,
        'timestamp', NOW()
    );
END;
$$;

-- 14. Explicit Function Privileges
GRANT EXECUTE ON FUNCTION create_room_and_match(TEXT, TEXT, difficulty_level, INTEGER, INTEGER, UUID, UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION join_and_setup_match(TEXT, TEXT, UUID, UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION cancel_waiting_room(UUID, UUID, UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION get_match_arena_state(UUID, UUID, UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION submit_player_answer(UUID, UUID, UUID, INTEGER, INTEGER, UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION forfeit_match(UUID, UUID, UUID, BOOLEAN) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION get_match_results(UUID) TO anon, authenticated, service_role;

REVOKE ALL ON FUNCTION cleanup_stale_rooms_and_matches() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION cleanup_stale_rooms_and_matches() TO service_role;
